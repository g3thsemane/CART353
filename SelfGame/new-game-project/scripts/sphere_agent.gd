
extends CharacterBody3D
class_name SphereAgent

const WEAPON_DISTANCE: float = 7.0
const WEAPON_HIT_RETREAT_TIME: float = 3.0
const DEFAULT_NEIGHBOR_RADIUS: float = 4.0
const DEFAULT_SEPARATION_RADIUS: float = 1.8
const DEFAULT_SEPARATION_WEIGHT: float = 2.0
const DEFAULT_COHESION_WEIGHT: float = 0.3
const DEFAULT_ALIGNMENT_WEIGHT: float = 0.25
const BODY_RADIUS: float = 0.5
const SHORT_PROBE: float = 0.18
const MIN_STEERING_SPEED: float = 0.04
const STUCK_PROGRESS: float = 0.12
const RECOVERY_DURATION: float = 0.65
const DETOUR_ANGLES: Array[float] = [PI / 6.0, PI / 3.0, PI / 2.0, PI * 0.75]

@export var move_speed: float = 2.0
@export var preferred_distance: float = 4.0
@export var distance_tolerance: float = 0.5

@export_group("Steering")
## Distance outside the tolerance band over which the player response builds to full strength.
@export_range(0.1, 5.0, 0.05) var distance_slowdown: float = 1.5
@export_range(0.1, 30.0, 0.1) var max_acceleration: float = 8.0
## How quickly velocity approaches the steering target, including braking toward rest.
@export_range(0.1, 30.0, 0.1) var steering_response: float = 9.0
@export_range(0.1, 1.0, 0.05) var avoidance_lookahead_time: float = 0.4
@export_range(0.0, 1.0, 0.05) var detour_hold_time: float = 0.3
## Seconds of attempted motion with little progress before a brief escape maneuver. Zero disables it.
@export_range(0.0, 3.0, 0.05) var stuck_timeout: float = 0.8

@export_group("Flocking")
@export_range(1.0, 10.0, 0.1) var neighbor_radius: float = DEFAULT_NEIGHBOR_RADIUS
@export_range(1.1, 4.0, 0.1) var separation_radius: float = DEFAULT_SEPARATION_RADIUS
@export_range(0.0, 4.0, 0.05) var separation_weight: float = DEFAULT_SEPARATION_WEIGHT
@export_range(0.0, 2.0, 0.05) var cohesion_weight: float = DEFAULT_COHESION_WEIGHT
@export_range(0.0, 2.0, 0.05) var alignment_weight: float = DEFAULT_ALIGNMENT_WEIGHT

@export_group("Impact Feedback")
## Peak fractional growth of the visible mesh. Also scales the initial squash.
@export_range(0.0, 0.5, 0.005) var impact_scale_increase: float = 0.30
@export_range(0.05, 1.0, 0.01, "suffix:s") var impact_pulse_duration: float = 0.35

## Allowed positions of the sphere's center on the flock room's XZ plane.
var room_bounds: Rect2
var flock_room: Node3D
var player: CharacterBody3D
var _weapon_retreat_remaining: float = 0.0
var _steering_velocity := Vector3.ZERO
var _travel_velocity := Vector3.ZERO
var _detour_side: float = 1.0
var _detour_heading := Vector3.ZERO
var _detour_remaining: float = 0.0
var _recovering := false
var _progress_origin := Vector3.ZERO
var _stuck_elapsed: float = 0.0
var _impact_tween: Tween

@onready var _mesh: MeshInstance3D = $MeshInstance3D
@onready var _rest_mesh_scale: Vector3 = _mesh.scale


func _ready() -> void:
	player = get_tree().get_first_node_in_group("player") as CharacterBody3D
	if flock_room == null:
		flock_room = get_parent_node_3d()
	_progress_origin = global_position
	add_to_group("sphere_agents")
	if player == null:
		push_warning("SphereAgent could not find a player.")


func retreat_from_weapon_hit() -> void:
	_weapon_retreat_remaining = WEAPON_HIT_RETREAT_TIME
	_detour_remaining = 0.0


func play_impact_feedback() -> void:
	if impact_scale_increase <= 0.0:
		return
	if _impact_tween:
		_impact_tween.kill()
	var squash := impact_scale_increase * 0.5
	var squashed_scale := _rest_mesh_scale * Vector3(1.0 + squash * 0.5, 1.0 - squash, 1.0 + squash * 0.5)
	var peak_scale := _rest_mesh_scale * (1.0 + impact_scale_increase)
	_impact_tween = create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_impact_tween.tween_property(_mesh, "scale", squashed_scale, impact_pulse_duration * 0.16)
	_impact_tween.tween_property(_mesh, "scale", peak_scale, impact_pulse_duration * 0.24)
	_impact_tween.tween_property(_mesh, "scale", _rest_mesh_scale, impact_pulse_duration * 0.60)


func _physics_process(delta: float) -> void:
	if not is_instance_valid(player):
		return

	var target_distance := _target_distance(delta)
	var to_player := player.global_position - global_position
	to_player.y = 0.0
	var distance := to_player.length()
	var distance_error := distance - target_distance
	var strength := smoothstep(0.0, distance_slowdown, absf(distance_error) - distance_tolerance)
	var heading := to_player / distance if distance > 0.001 else Vector3.RIGHT
	var steering := _flock_steering(heading * strength * signf(distance_error))
	var desired := steering.limit_length() * move_speed
	var recover := _needs_recovery(desired.length(), delta)
	var target := _avoid_obstacles(desired, delta, recover)

	var blend := 1.0 - exp(-steering_response * delta)
	var change := (target - _steering_velocity) * blend
	_steering_velocity += change.limit_length(max_acceleration * delta)
	if target == Vector3.ZERO and _steering_velocity.length_squared() < MIN_STEERING_SPEED ** 2:
		_steering_velocity = Vector3.ZERO
	velocity = _limit_room_motion(_steering_velocity * delta) / delta
	move_and_slide()
	var travel := get_real_velocity()
	travel.y = 0.0
	_travel_velocity = _travel_velocity.lerp(travel.limit_length(move_speed), blend)


func _target_distance(delta: float) -> float:
	# Read the current selection and classification every tick so changes apply immediately.
	if _weapon_retreat_remaining > 0.0:
		_weapon_retreat_remaining -= delta
		return WEAPON_DISTANCE

	var cube: IdentityCube = player.get_selected_cube()
	if cube != null:
		match cube.get_classification():
			"KEY":
				return 2.0
			"WEAPON":
				return WEAPON_DISTANCE
	return preferred_distance


func _flock_steering(player_steering: Vector3) -> Vector3:
	var separation := Vector3.ZERO
	var cohesion := Vector3.ZERO
	var alignment := Vector3.ZERO
	var count := 0
	var crowding := 0.0
	for node in get_tree().get_nodes_in_group("sphere_agents"):
		var neighbor := node as SphereAgent
		if neighbor == null or neighbor == self or neighbor.flock_room != flock_room:
			continue
		var offset := neighbor.global_position - global_position
		offset.y = 0.0
		var distance := offset.length()
		if distance < 0.001:
			# Exact overlaps still need opposite directions to separate.
			separation += Vector3.RIGHT if get_instance_id() < neighbor.get_instance_id() else Vector3.LEFT
			crowding = 1.0
			continue
		if distance < separation_radius:
			var strength := clampf(
				(separation_radius - distance) / maxf(separation_radius - 2.0 * BODY_RADIUS, 0.001),
				0.0, 1.0
			)
			separation -= offset / distance * strength
			crowding = maxf(crowding, strength)
		if distance <= neighbor_radius and neighbor.get_parent() == get_parent():
			cohesion += offset / neighbor_radius
			alignment += neighbor._travel_velocity / maxf(move_speed, 0.001)
			count += 1

	if count > 0:
		cohesion /= count
		alignment /= count
	# Yield to close neighbors before pulling toward a flock or the player.
	crowding *= minf(separation_weight, 1.0)
	var flock_pull := cohesion * cohesion_weight + alignment.limit_length() * alignment_weight
	return (separation.limit_length() * separation_weight + flock_pull * (1.0 - crowding)
		+ player_steering * (1.0 - 0.7 * crowding))


func _needs_recovery(desired_speed: float, delta: float) -> bool:
	if stuck_timeout <= 0.0:
		return false
	if (desired_speed < maxf(MIN_STEERING_SPEED, move_speed * 0.18) or _recovering
			or global_position.distance_squared_to(_progress_origin) >= STUCK_PROGRESS ** 2):
		_progress_origin = global_position
		_stuck_elapsed = 0.0
		return false
	_stuck_elapsed += delta
	if _stuck_elapsed < stuck_timeout:
		return false
	_stuck_elapsed = 0.0
	_progress_origin = global_position
	return true


func _avoid_obstacles(desired: Vector3, delta: float, recover: bool) -> Vector3:
	var speed := desired.length()
	_detour_remaining = maxf(0.0, _detour_remaining - delta)
	if not recover and _detour_remaining > 0.0:
		var detour_speed := maxf(speed, move_speed * 0.65) if _recovering else speed
		if detour_speed >= MIN_STEERING_SPEED and _can_move(_detour_heading * SHORT_PROBE):
			return _detour_heading * detour_speed
	_detour_remaining = 0.0
	_recovering = false
	if speed < MIN_STEERING_SPEED:
		return Vector3.ZERO

	var direction := desired / speed
	if recover:
		# Back away or try the other flank to get clear of a corner or a crowded approach.
		_detour_side *= -1.0
		direction = -direction
		speed = maxf(speed, move_speed * 0.65)
	var lookahead := maxf(SHORT_PROBE, speed * avoidance_lookahead_time)
	var heading := _clear_heading(direction, lookahead)
	if heading == Vector3.ZERO and lookahead > SHORT_PROBE:
		heading = _clear_heading(direction, SHORT_PROBE)
	if heading != Vector3.ZERO and (recover or heading != direction):
		_detour_heading = heading
		_detour_remaining = RECOVERY_DURATION if recover else detour_hold_time
		_recovering = recover
	return heading * speed


func _clear_heading(direction: Vector3, lookahead: float) -> Vector3:
	if _can_move(direction * lookahead):
		return direction
	for angle in DETOUR_ANGLES:
		for side in [_detour_side, -_detour_side]:
			var detour := direction.rotated(Vector3.UP, angle * side)
			if _can_move(detour * lookahead):
				_detour_side = side
				return detour
	return -direction if _can_move(-direction * lookahead) else Vector3.ZERO


func _can_move(motion: Vector3) -> bool:
	return _limit_room_motion(motion).is_equal_approx(motion) and not test_move(global_transform, motion)


func _limit_room_motion(motion: Vector3) -> Vector3:
	if not room_bounds.has_area():
		return motion
	var point := flock_room.to_local(global_position)
	var current := Vector2(point.x, point.z)
	var offset := flock_room.global_basis.inverse() * motion
	# A collision recovery may end just outside the bounds. Allow motion back inside.
	var target := (current + Vector2(offset.x, offset.z)).clamp(
		room_bounds.position.min(current), room_bounds.end.max(current)
	)
	var allowed := target - current
	return flock_room.global_basis * Vector3(allowed.x, 0.0, allowed.y)
