extends Area3D

const SETTLE_TIME: float = 0.12
const MAX_REST_SPEED: float = 0.2
const SUPPORT_DISTANCE: float = 0.025
const PRESS_DEPTH: float = 0.065
const TRAVEL_SPEED: float = 0.4

var _settle_times: Dictionary[int, float] = {}
var _support_contact := KinematicCollision3D.new()

@onready var _top: AnimatableBody3D = $Top
@onready var _raised_height: float = _top.position.y


func _physics_process(delta: float) -> void:
	var supported_cubes: Dictionary[int, float] = {}
	var pressed := false
	var up := global_basis.y.normalized()

	for body in get_overlapping_bodies():
		var cube := body as IdentityCube
		if cube == null or cube.freeze or not _is_supported(cube, up):
			continue

		var id := cube.get_instance_id()
		var elapsed: float = _settle_times.get(id, 0.0)
		if elapsed < SETTLE_TIME:
			if (
				cube.linear_velocity.length_squared() > MAX_REST_SPEED ** 2
				or cube.angular_velocity.length_squared() > MAX_REST_SPEED ** 2
			):
				elapsed = 0.0
			else:
				elapsed += delta
				if elapsed >= SETTLE_TIME:
					cube.register_use("WEIGHT")

		supported_cubes[id] = elapsed
		pressed = pressed or elapsed >= SETTLE_TIME

	_settle_times = supported_cubes
	var target_height := _raised_height - PRESS_DEPTH if pressed else _raised_height
	_top.position.y = move_toward(_top.position.y, target_height, TRAVEL_SPEED * delta)


func _is_supported(cube: IdentityCube, up: Vector3) -> bool:
	# Probe beneath the cube without moving it. Side contact and overlap alone cannot press the plate.
	return (
		cube.test_move(cube.global_transform, -up * SUPPORT_DISTANCE, _support_contact, 0.001, true)
		and _support_contact.get_collider() == _top
		and _support_contact.get_normal().dot(up) > 0.9
	)
