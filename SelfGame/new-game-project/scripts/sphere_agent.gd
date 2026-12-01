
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
const AVOIDANCE_LOOKAHEAD: float = 0.65
const DETOUR_ANGLES: Array[float] = [PI * 0.25, PI * 0.5, PI * 0.75, PI]

@export var move_speed: float = 2.0
@export var preferred_distance: float = 4.0
@export var distance_tolerance: float = 0.5

@export_group("Flocking")
@export_range(1.0, 10.0, 0.1) var neighbor_radius: float = DEFAULT_NEIGHBOR_RADIUS
@export_range(1.1, 4.0, 0.1) var separation_radius: float = DEFAULT_SEPARATION_RADIUS
@export_range(0.0, 4.0, 0.05) var separation_weight: float = DEFAULT_SEPARATION_WEIGHT
@export_range(0.0, 2.0, 0.05) var cohesion_weight: float = DEFAULT_COHESION_WEIGHT
@export_range(0.0, 2.0, 0.05) var alignment_weight: float = DEFAULT_ALIGNMENT_WEIGHT

## Allowed positions of the sphere's center on its parent's XZ plane.
var room_bounds: Rect2
var player: CharacterBody3D
var _weapon_retreat_remaining: float = 0.0
var _detour_side: float = 1.0


func _ready() -> void:
	player = get_tree().get_first_node_in_group("player") as CharacterBody3D
	add_to_group("sphere_agents")
	if player == null:
		push_warning("SphereAgent could not find a player.")


func retreat_from_weapon_hit() -> void:
	_weapon_retreat_remaining = WEAPON_HIT_RETREAT_TIME


func _physics_process(delta: float) -> void:
	if not is_instance_valid(player):
		return

	var target_distance := _target_distance(delta)
	var to_player := player.global_position - global_position
	to_player.y = 0.0
	var distance := to_player.length()
	var steering := Vector3.ZERO
	if distance > target_distance + distance_tolerance:
		steering = to_player.normalized()
	elif distance > 0.01 and distance < target_distance - distance_tolerance:
		steering = -to_player.normalized()

	steering += _flock_steering()
	velocity = _avoid_obstacles(steering.limit_length() * move_speed)
	move_and_slide()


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


func _flock_steering() -> Vector3:
	var separation := Vector3.ZERO
	var cohesion := Vector3.ZERO
	var alignment := Vector3.ZERO
	var count := 0
	for node in get_tree().get_nodes_in_group("sphere_agents"):
		var neighbor := node as SphereAgent
		if neighbor == null or neighbor == self or neighbor.get_parent() != get_parent():
			continue
		var offset := neighbor.global_position - global_position
		offset.y = 0.0
		var distance := offset.length()
		if distance < 0.001 or distance > maxf(neighbor_radius, separation_radius):
			continue
		if distance < separation_radius:
			var strength := clampf(
				(separation_radius - distance) / (separation_radius - 2.0 * BODY_RADIUS), 0.0, 1.0
			)
			separation -= offset / distance * strength
		if distance <= neighbor_radius:
			cohesion += offset / neighbor_radius
			alignment += neighbor.velocity / maxf(move_speed, 0.001)
			count += 1

	if count > 0:
		cohesion /= count
		alignment /= count
	alignment.y = 0.0
	return (
		separation.limit_length() * separation_weight
		+ cohesion * cohesion_weight
		+ alignment.limit_length() * alignment_weight
	)


func _avoid_obstacles(desired: Vector3) -> Vector3:
	if desired.length_squared() < 0.0001:
		return Vector3.ZERO
	var direction := desired.normalized()
	var speed := desired.length()
	for lookahead in [AVOIDANCE_LOOKAHEAD, AVOIDANCE_LOOKAHEAD / 3.0]:
		if _can_move(direction * lookahead):
			return desired

		# Keep the same turning side while skirting a solid obstacle.
		for side in [_detour_side, -_detour_side]:
			for angle in DETOUR_ANGLES:
				var detour := direction.rotated(Vector3.UP, angle * side)
				if _can_move(detour * lookahead):
					_detour_side = side
					return detour * speed
	return Vector3.ZERO


func _can_move(motion: Vector3) -> bool:
	if room_bounds.has_area():
		var point := get_parent_node_3d().to_local(global_position + motion)
		if not room_bounds.has_point(Vector2(point.x, point.z)):
			return false
	return not test_move(global_transform, motion)

	move_and_slide()
