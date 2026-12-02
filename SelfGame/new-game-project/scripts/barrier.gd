
extends StaticBody3D

const Player = preload("res://scripts/player.gd")

@export_group("Interaction Feedback")
## Maximum distance from the player's camera to the stationary barrier surface.
@export_range(0.1, 6.0, 0.1, "or_greater", "suffix:m") var proximity_range: float = 3.0
## Downward travel of the visible mesh in world meters.
@export_range(0.0, 0.5, 0.01, "suffix:m") var proximity_move_distance: float = 0.2
@export_range(0.05, 1.0, 0.01, "suffix:s") var proximity_duration: float = 0.25
## Log proximity transitions to Godot's Output in debug builds.
@export var debug_proximity: bool = true
## Opacity of the grey tint at full strength.
@export_range(0.0, 0.5, 0.01) var proximity_tint_strength: float = 0.28
@export var proximity_overlay: StandardMaterial3D

var is_removed: bool = false
var _player: Player
var _proximity_active := false
var _proximity_tween: Tween
var _color_progress := 0.0

@onready var collision_shape: CollisionShape3D = $CollisionShape3D
@onready var _mesh: MeshInstance3D = $MeshInstance3D
@onready var _rest_mesh_position: Vector3 = _mesh.position
@onready var _rest_overlay: Material = _mesh.material_overlay
@onready var _half_size := (collision_shape.shape as BoxShape3D).size * 0.5


func _physics_process(delta: float) -> void:
	var near := _player_is_near()
	_update_proximity_color(near, delta)
	_set_proximity_active(near and can_use_cube(_player.get_selected_cube()))


func _update_proximity_color(near: bool, delta: float) -> void:
	if proximity_overlay == null:
		if _mesh.material_overlay != _rest_overlay:
			_mesh.material_overlay = _rest_overlay
		return
	var target := 1.0 if near else 0.0
	_color_progress = move_toward(_color_progress, target, delta / proximity_duration)
	var color := proximity_overlay.albedo_color
	color.a = proximity_tint_strength * smoothstep(0.0, 1.0, _color_progress)
	if proximity_overlay.albedo_color != color:
		proximity_overlay.albedo_color = color
	var overlay := proximity_overlay if color.a > 0.0 else _rest_overlay
	if _mesh.material_overlay != overlay:
		_mesh.material_overlay = overlay


func _player_is_near() -> bool:
	if not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group("player") as Player
	if _player == null:
		return false
	var eye := _player.camera.global_position
	var closest := collision_shape.to_local(eye).clamp(-_half_size, _half_size)
	return eye.distance_squared_to(collision_shape.to_global(closest)) <= proximity_range ** 2


func _set_proximity_active(active: bool) -> void:
	if active != _proximity_active:
		_proximity_active = active
		if debug_proximity and OS.is_debug_build():
			print("Barrier proximity ", "entered" if active else "exited", " | ", get_path())
	elif not is_removed:
		return

	if _proximity_tween:
		_proximity_tween.kill()
	if is_removed:
		_mesh.position = _rest_mesh_position
		return
	var target := _rest_mesh_position
	if active:
		target += global_basis.inverse() * (Vector3.DOWN * proximity_move_distance)
	_proximity_tween = create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_proximity_tween.tween_property(_mesh, "position", target, proximity_duration)


func can_use_cube(cube: IdentityCube) -> bool:
	return not is_removed and is_instance_valid(cube)


func use_cube(cube: IdentityCube) -> bool:
	if not can_use_cube(cube):
		return false

	# Record the interaction internally
	cube.register_use("KEY")

	# Remove the obstruction
	is_removed = true
	_set_proximity_active(false)
	_mesh.material_overlay = _rest_overlay
	set_physics_process(false)
	visible = false
	collision_shape.set_deferred("disabled", true)

	print("Barrier removed by Cube ", cube.cube_id)

	return true
