extends StaticBody3D

const FLOOR_THICKNESS: float = 0.2
const WALL_THICKNESS: float = 0.2
const DOORWAY_WIDTH: float = 3.0
const INTERIOR_WALL_CLEARANCE: float = 0.8
const CellularAutomaton = preload("res://scripts/room_cellular_automaton.gd")

enum Opening { WEST = 1, EAST = 2, NORTH = 4, SOUTH = 8 }
enum Form { PARTITION, COLUMN, VOLUME }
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
	extra_clear_areas: Array[Rect2],
	form_weights: Vector3,
	height_range: Vector2,
	footprint_range: Vector2,
	retention: float
) -> void:
	if form_weights == Vector3.ZERO or retention <= 0.0:
		return

	var weights := PackedFloat32Array([form_weights.x, form_weights.y, form_weights.z])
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

	# Carve the whole grid before merging occupied cells into larger forms.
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

	var min_height := clampf(minf(height_range.x, height_range.y), 0.1, wall_height)
	var max_height := clampf(maxf(height_range.x, height_range.y), min_height, wall_height)
	var min_scale := clampf(minf(footprint_range.x, footprint_range.y), 0.1, 1.0)
	var max_scale := clampf(maxf(footprint_range.x, footprint_range.y), min_scale, 1.0)
	for y in range(dimensions.y):
		for x in range(dimensions.x):
			if cells[y * dimensions.x + x] == 0:
				continue
			var coordinate := Vector2i(x, y)
			var form := rng.rand_weighted(weights)
			var span := Vector2i.ONE
			var scale := Vector2(
				rng.randf_range(min_scale, max_scale), rng.randf_range(min_scale, max_scale)
			)
			var height_fraction := rng.randf()
			match form:
				Form.PARTITION:
					var length := rng.randi_range(2, 3)
					var along_x := _occupied_span(cells, dimensions, coordinate, Vector2i.RIGHT, length)
					var along_z := _occupied_span(cells, dimensions, coordinate, Vector2i.DOWN, length)
					if along_x > along_z or (along_x == along_z and rng.randf() < 0.5):
						span.x = along_x
						scale.y *= 0.32
					else:
						span.y = along_z
						scale.x *= 0.32
					height_fraction = lerpf(0.4, 1.0, height_fraction)
				Form.COLUMN:
					scale = Vector2.ONE * scale.x * 0.65
					height_fraction = lerpf(0.6, 1.0, height_fraction)
				Form.VOLUME:
					span.x = _occupied_span(cells, dimensions, coordinate, Vector2i.RIGHT, 2)
					span.y = _occupied_span(cells, dimensions, coordinate, Vector2i.DOWN, 2)
					if span == Vector2i(2, 2) and cells[(y + 1) * dimensions.x + x + 1] == 0:
						if rng.randf() < 0.5:
							span.x = 1
						else:
							span.y = 1
					height_fraction *= 0.75

			for row in range(y, y + span.y):
				for column in range(x, x + span.x):
					cells[row * dimensions.x + column] = 0
			if retention < 1.0 and rng.randf() >= retention:
				continue

			var center := grid_origin + (Vector2(coordinate) + Vector2(span) * 0.5) * cell_extents
			var footprint_size := Vector2(span) * cell_extents * scale
			var height := lerpf(min_height, max_height, height_fraction)
			add_box(
				self, Vector3(center.x, height * 0.5, center.y),
				Vector3(footprint_size.x, height, footprint_size.y)
			)


func _occupied_span(
	cells: PackedByteArray, dimensions: Vector2i, start: Vector2i, direction: Vector2i, limit: int
) -> int:
	for step in range(1, limit):
		var cell := start + direction * step
		if cell.x >= dimensions.x or cell.y >= dimensions.y or cells[cell.y * dimensions.x + cell.x] == 0:
			return step
	return limit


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
