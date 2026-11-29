extends StaticBody3D

const FLOOR_THICKNESS: float = 0.2
const WALL_THICKNESS: float = 0.2
const DOORWAY_WIDTH: float = 3.0
const INTERIOR_BLOCK_HEIGHT: float = 1.8
const INTERIOR_WALL_CLEARANCE: float = 0.8
const CellularAutomaton = preload("res://scripts/room_cellular_automaton.gd")

enum Opening { WEST = 1, EAST = 2, NORTH = 4, SOUTH = 8 }
const OPENING_BY_DIRECTION: Dictionary[Vector2i, int] = {
	Vector2i.LEFT: Opening.WEST,
	Vector2i.RIGHT: Opening.EAST,
	Vector2i.UP: Opening.NORTH,
	Vector2i.DOWN: Opening.SOUTH,
}

@export_range(5.0, 40.0, 0.5) var room_width: float = 12.0
@export_range(5.0, 40.0, 0.5) var room_depth: float = 12.0
@export_range(2.5, 8.0, 0.5) var wall_height: float = 4.0
@export_flags("West", "East", "North", "South") var openings: int = 0


func _ready() -> void:
	add_box(
		self,
		Vector3(0, -FLOOR_THICKNESS * 0.5, 0),
		Vector3(room_width, FLOOR_THICKNESS, room_depth)
	)

	for direction in OPENING_BY_DIRECTION:
		_add_wall(direction, (openings & OPENING_BY_DIRECTION[direction]) != 0)

	$RoomLight.position.y = wall_height * 0.75
	$RoomLight.omni_range = maxf(room_width, room_depth)


func generate_interior(
	dimensions: Vector2i,
	cell_size: float,
	fill_probability: float,
	iterations: int,
	rng: RandomNumberGenerator,
	extra_clear_areas: Array[Rect2] = []
) -> void:
	var cells := CellularAutomaton.generate(dimensions, fill_probability, iterations, rng)
	var usable_size := Vector2(room_width, room_depth) - Vector2.ONE * 2.0 * (
		WALL_THICKNESS + INTERIOR_WALL_CLEARANCE
	)
	var fitted_cell_size := minf(
		cell_size, minf(usable_size.x / dimensions.x, usable_size.y / dimensions.y)
	)
	var cell_extents := Vector2.ONE * fitted_cell_size
	var grid_origin := Vector2(dimensions) * cell_extents * -0.5
	var passages := _doorway_passages()
	passages.append_array(extra_clear_areas)
	var block_size := Vector3(fitted_cell_size, INTERIOR_BLOCK_HEIGHT, fitted_cell_size)

	for index in range(cells.size()):
		if cells[index] == 0:
			continue
		@warning_ignore("integer_division")
		var coordinate := Vector2i(index % dimensions.x, index / dimensions.x)
		var footprint := Rect2(grid_origin + Vector2(coordinate) * cell_extents, cell_extents)
		for passage in passages:
			if passage.intersects(footprint):
				cells[index] = 0
				break
		if cells[index] == 1:
			var center := footprint.get_center()
			add_box(self, Vector3(center.x, INTERIOR_BLOCK_HEIGHT * 0.5, center.y), block_size)


func _doorway_passages() -> Array[Rect2]:
	var passages: Array[Rect2] = []
	var half_doorway := Vector2.ONE * DOORWAY_WIDTH * 0.5
	# Every doorway leads to the same clear turning area at the room center.
	for direction in OPENING_BY_DIRECTION:
		if (openings & OPENING_BY_DIRECTION[direction]) != 0:
			var doorway := Vector2(direction) * Vector2(room_width, room_depth) * 0.5
			var start := doorway.min(Vector2.ZERO) - half_doorway
			var end := doorway.max(Vector2.ZERO) + half_doorway
			passages.append(Rect2(start, end - start))
	return passages


func _add_wall(direction: Vector2i, has_opening: bool) -> void:
	var normal := Vector3(direction.x, 0, direction.y)
	var tangent := Vector3(absf(normal.z), 0, absf(normal.x))
	var runs_along_z := direction.x != 0
	# Shorten the east and west walls so they meet the north and south walls at the corners.
	var span := room_depth - 2.0 * WALL_THICKNESS if runs_along_z else room_width
	var half_extent := (room_width if runs_along_z else room_depth) * 0.5
	var center := normal * (half_extent - WALL_THICKNESS * 0.5) + Vector3.UP * wall_height * 0.5
	var cross_section := normal.abs() * WALL_THICKNESS + Vector3.UP * wall_height

	if has_opening:
		var segment_span := (span - DOORWAY_WIDTH) * 0.5
		var offset := tangent * (DOORWAY_WIDTH + segment_span) * 0.5
		var size := cross_section + tangent * segment_span
		add_box(self, center - offset, size)
		add_box(self, center + offset, size)
	else:
		add_box(self, center, cross_section + tangent * span)


static func add_box(body: StaticBody3D, center: Vector3, size: Vector3) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.mesh = mesh
	mesh_instance.position = center
	body.add_child(mesh_instance)

	var shape := BoxShape3D.new()
	shape.size = size
	var collision := CollisionShape3D.new()
	collision.shape = shape
	collision.position = center
	body.add_child(collision)
