
extends CharacterBody3D
class_name SphereAgent

const WEAPON_DISTANCE: float = 7.0
const WEAPON_HIT_RETREAT_TIME: float = 3.0

@export var move_speed: float = 2.0
@export var preferred_distance: float = 4.0
@export var distance_tolerance: float = 0.5

var player: CharacterBody3D
var _weapon_retreat_remaining: float = 0.0


func _ready() -> void:
	player = get_tree().get_first_node_in_group("player") as CharacterBody3D

	if player == null:
		print("ERROR: Player not found!")
	else:
		print("SUCCESS: Player found!")


func retreat_from_weapon_hit() -> void:
	_weapon_retreat_remaining = WEAPON_HIT_RETREAT_TIME


func _physics_process(delta: float) -> void:

	if player == null:
		return

	# Read the current selection and classification every tick so changes apply immediately.
	var target_distance: float = preferred_distance
	var cube: IdentityCube = player.get_selected_cube()
	if cube != null:
		match cube.get_classification():
			"KEY":
				target_distance = 2.0
			"WEAPON":
				target_distance = WEAPON_DISTANCE

	if _weapon_retreat_remaining > 0.0:
		target_distance = WEAPON_DISTANCE
		_weapon_retreat_remaining -= delta

	# Calculate the direction toward the player
	var to_player: Vector3 = player.global_position - global_position
	to_player.y = 0.0

	var distance: float = to_player.length()

	if distance < 0.01:
		return

	var direction: Vector3 = to_player.normalized()

	# Too close: move away
	if distance < target_distance - distance_tolerance:
		velocity = -direction * move_speed

	# Too far: move closer
	elif distance > target_distance + distance_tolerance:
		velocity = direction * move_speed

	# Within preferred range: remain still
	else:
		velocity = Vector3.ZERO

	move_and_slide()
