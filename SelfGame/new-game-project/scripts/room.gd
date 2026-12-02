extends StaticBody3D

const FLOOR_THICKNESS: float = 0.2
const CEILING_THICKNESS: float = 0.2
const WALL_THICKNESS: float = 0.2
const DOORWAY_WIDTH: float = 3.0
const DOORWAY_HEIGHT: float = 4.0
const DEFAULT_WALL_HEIGHT: float = 40.0
const CEILING_HAZE_FRACTION: float = 0.46
const INTERIOR_WALL_CLEARANCE: float = 0.8
const CellularAutomaton = preload("res://scripts/room_cellular_automaton.gd")
const WALL_MATERIAL = preload("res://materials/wall_white.tres")
const FLOOR_MATERIAL = preload("res://materials/floor_white.tres")
const STRUCTURE_MATERIAL = preload("res://materials/structure_white.tres")

enum Opening { WEST = 1, EAST = 2, NORTH = 4, SOUTH = 8 }
enum Form { PARTITION, MONOLITH, COLUMN, SLAB, MASS }
const FORM_HEIGHT_FRACTIONS: Array[Vector2] = [
	Vector2(0.25, 0.78), Vector2(0.68, 1.0), Vector2(0.38, 0.78),
	Vector2(0.0, 0.24), Vector2(0.38, 0.87),
]
const MERGE_DIRECTIONS: Array[Vector2i] = [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]
const OPENING_BY_DIRECTION: Dictionary[Vector2i, int] = {
	Vector2i.LEFT: Opening.WEST,
	Vector2i.RIGHT: Opening.EAST,
	Vector2i.UP: Opening.NORTH,
	Vector2i.DOWN: Opening.SOUTH,
}

@export_range(5.0, 64.0, 0.5) var room_width: float = 16.0
@export_range(5.0, 64.0, 0.5) var room_depth: float = 16.0
@export_range(DOORWAY_HEIGHT, 80.0, 0.5) var wall_height: float = DEFAULT_WALL_HEIGHT
@export_flags("West", "East", "North", "South") var openings: int = 0

@export_group("Lighting")
@export var ceiling_material: StandardMaterial3D
@export_range(0.0, 2.0, 0.01) var ceiling_brightness: float = 1.12
@export_range(0.0, 2.0, 0.01) var overhead_light_energy: float = 0.43

var max_merge_span: int = 4
var layout_density_range := Vector2(0.52, 0.94)
var clustering_strength: float = 0.65
var structure_position_variation: float = 0.35


func _ready() -> void:
	add_box(
		self,
		Vector3(0, -FLOOR_THICKNESS * 0.5, 0),
		Vector3(room_width, FLOOR_THICKNESS, room_depth),
		FLOOR_MATERIAL
	)

	for direction in OPENING_BY_DIRECTION:
		_add_wall(direction, (openings & OPENING_BY_DIRECTION[direction]) != 0)

	if ceiling_material != null:
		ceiling_material.albedo_color = Color(ceiling_brightness, ceiling_brightness, ceiling_brightness)
	add_ceiling(self, Vector3.UP * wall_height, Vector2(room_width, room_depth), ceiling_material)
	var light: OmniLight3D = $RoomLight
	light.light_energy = overhead_light_energy
	light.position = Vector3(-room_width * 0.18, wall_height * 0.60, -room_depth * 0.14)
	var far_corner := Vector3(room_width * 0.5, 0.0, room_depth * 0.5)
	light.omni_range = light.position.distance_to(far_corner) * 1.15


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
	retention: float,
	structure_limit: int = -1,
	ensure_structure: bool = false
) -> void:
	if form_weights == Vector3.ZERO or retention <= 0.0 or structure_limit == 0:
		return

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
	var anchors := _carve_interior(cells, dimensions, grid_origin, cell_extents, passages, ensure_structure, rng)
	if anchors.is_empty():
		return
	var density_bounds := layout_density_range.clamp(Vector2.ZERO, Vector2.ONE)
	var density := rng.randf_range(minf(density_bounds.x, density_bounds.y), maxf(density_bounds.x, density_bounds.y))
	var span_limit := clampi(roundi(float(max_merge_span) * lerpf(1.18, 0.72, density)), 1, max_merge_span)
	var cluster_centers: Array[Vector2] = [Vector2(_cell_coordinate(anchors[0], dimensions.x))]
	if density >= 0.72 and anchors.size() > 1:
		cluster_centers.append(Vector2(_cell_coordinate(anchors[1], dimensions.x)))
	var cluster_radius := float(maxi(dimensions.x, dimensions.y)) * lerpf(0.22, 0.40, density)

	# Split the existing classification-weighted families into distinct proportions.
	var base_weights := PackedFloat32Array([
		form_weights.x, form_weights.y * 0.7, form_weights.y * 0.3,
		form_weights.z * 0.55, form_weights.z * 0.45,
	])
	var weights := base_weights.duplicate()
	var uses := PackedInt32Array([0, 0, 0, 0, 0])
	var height_limit := wall_height - 0.25
	var min_height := clampf(minf(height_range.x, height_range.y), 0.1, height_limit)
	var max_height := clampf(maxf(height_range.x, height_range.y), min_height, height_limit)
	var min_scale := clampf(minf(footprint_range.x, footprint_range.y), 0.1, 1.0)
	var max_scale := clampf(maxf(footprint_range.x, footprint_range.y), min_scale, 1.0)
	var structures := 0
	var min_span := mini(2, span_limit)
	for index in anchors:
		if cells[index] == 0:
			continue
		var anchor := _cell_coordinate(index, dimensions.x)
		var form := rng.rand_weighted(weights)
		var span := Vector2i.ONE
		var scale := Vector2(rng.randf_range(min_scale, max_scale), rng.randf_range(min_scale, max_scale))
		match form:
			Form.PARTITION:
				span.x = rng.randi_range(min_span, span_limit)
				scale.y *= rng.randf_range(0.20, 0.38)
			Form.MONOLITH:
				span.x = rng.randi_range(1, min_span)
				scale *= Vector2(rng.randf_range(0.65, 0.85), rng.randf_range(0.34, 0.56))
			Form.COLUMN:
				scale = Vector2.ONE * scale.x * rng.randf_range(0.40, 0.67)
			Form.SLAB:
				span = Vector2i(rng.randi_range(min_span, span_limit), rng.randi_range(min_span, mini(3, span_limit)))
			Form.MASS:
				var mass_min := maxi(min_span, span_limit - 1)
				span = Vector2i(rng.randi_range(mass_min, span_limit), rng.randi_range(mass_min, span_limit))
		if rng.randf() < 0.5:
			span = Vector2i(span.y, span.x)
			scale = Vector2(scale.y, scale.x)
		var region := _merge_occupied_cells(cells, dimensions, anchor, span, rng)
		# Omit or reserve the whole region so later forms cannot fill the same pocket.
		for y in range(region.position.y, region.end.y):
			for x in range(region.position.x, region.end.x):
				cells[y * dimensions.x + x] = 0
		var cell_center := Vector2(region.position) + Vector2(region.size) * 0.5
		var distance := cell_center.distance_to(cluster_centers[0] + Vector2.ONE * 0.5)
		if cluster_centers.size() > 1:
			distance = minf(distance, cell_center.distance_to(cluster_centers[1] + Vector2.ONE * 0.5))
		var cluster := 1.0 - smoothstep(0.0, cluster_radius, distance)
		var keep_chance := retention * density * lerpf(1.0, cluster, clustering_strength)
		if rng.randf() >= keep_chance and (not ensure_structure or structures > 0):
			continue

		var reserved_size := Vector2(region.size) * cell_extents
		var footprint_size := reserved_size * scale
		# Keep offsets inside reserved cells, even at maximum jitter.
		var offset_limit := ((reserved_size - footprint_size) * 0.5).min(cell_extents * structure_position_variation)
		var center := grid_origin + cell_center * cell_extents + Vector2(
			rng.randf_range(-offset_limit.x, offset_limit.x), rng.randf_range(-offset_limit.y, offset_limit.y)
		)
		var fractions := FORM_HEIGHT_FRACTIONS[form]
		var height := lerpf(min_height, max_height, rng.randf_range(fractions.x, fractions.y))
		add_box(
			self, Vector3(center.x, height * 0.5, center.y),
			Vector3(footprint_size.x, height, footprint_size.y), STRUCTURE_MATERIAL
		)
		uses[form] += 1
		weights[form] = base_weights[form] / (1.0 + 0.18 * uses[form])
		structures += 1
		if structures == structure_limit:
			return


func _carve_interior(
	cells: PackedByteArray, dimensions: Vector2i, origin: Vector2, cell_extents: Vector2,
	passages: Array[Rect2], ensure_structure: bool, rng: RandomNumberGenerator
) -> Array[int]:
	var anchors: Array[int] = []
	var empty_cells: Array[int] = []
	for index in range(cells.size()):
		if cells[index] == 0 and not ensure_structure:
			continue
		var coordinate := _cell_coordinate(index, dimensions.x)
		var footprint := Rect2(origin + Vector2(coordinate) * cell_extents, cell_extents)
		var blocked := false
		for passage in passages:
			if passage.intersects(footprint):
				blocked = true
				break
		if blocked:
			cells[index] = 0
		elif cells[index] != 0:
			anchors.append(index)
		else:
			empty_cells.append(index)
	# Disruption keeps one seeded trace when passage carving or smoothing empties the grid.
	if anchors.is_empty() and not empty_cells.is_empty():
		var index := empty_cells[rng.randi_range(0, empty_cells.size() - 1)]
		cells[index] = 1
		anchors.append(index)
	# A seeded shuffle lets later rows start structures, including when there is a placement cap.
	for index in range(anchors.size() - 1, 0, -1):
		var other := rng.randi_range(0, index)
		var cell := anchors[index]
		anchors[index] = anchors[other]
		anchors[other] = cell
	return anchors


func _cell_coordinate(index: int, width: int) -> Vector2i:
	@warning_ignore("integer_division")
	return Vector2i(index % width, index / width)


func _merge_occupied_cells(
	cells: PackedByteArray, dimensions: Vector2i, anchor: Vector2i, span: Vector2i, rng: RandomNumberGenerator
) -> Rect2i:
	var region := Rect2i(anchor, Vector2i.ONE)
	for step in range(span.x + span.y - 2):
		var start := rng.randi_range(0, MERGE_DIRECTIONS.size() - 1)
		var expanded := false
		for offset in range(MERGE_DIRECTIONS.size()):
			var direction := MERGE_DIRECTIONS[(start + offset) % MERGE_DIRECTIONS.size()]
			var grown := Rect2i(region.position + direction.min(Vector2i.ZERO), region.size + direction.abs())
			if grown.size.x > span.x or grown.size.y > span.y or not Rect2i(Vector2i.ZERO, dimensions).encloses(grown):
				continue
			if _region_is_occupied(cells, dimensions.x, grown):
				region = grown
				expanded = true
				break
		if not expanded:
			break
	return region


func _region_is_occupied(cells: PackedByteArray, width: int, region: Rect2i) -> bool:
	for y in range(region.position.y, region.end.y):
		for x in range(region.position.x, region.end.x):
			if cells[y * width + x] == 0:
				return false
	return true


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
		add_box(self, center - offset, size, WALL_MATERIAL)
		add_box(self, center + offset, size, WALL_MATERIAL)
		var lintel_height := wall_height - DOORWAY_HEIGHT
		if lintel_height > 0.0:
			var lintel_size := normal.abs() * WALL_THICKNESS + tangent * DOORWAY_WIDTH + Vector3.UP * lintel_height
			add_box(self, center + Vector3.UP * DOORWAY_HEIGHT * 0.5, lintel_size, WALL_MATERIAL)
	else:
		add_box(self, center, cross_section + tangent * span, WALL_MATERIAL)


static func add_ceiling(body: StaticBody3D, underside: Vector3, footprint: Vector2, material: Material) -> void:
	var ceiling := add_box(
		body, underside + Vector3.UP * CEILING_THICKNESS * 0.5,
		Vector3(footprint.x, CEILING_THICKNESS, footprint.y), material
	)
	ceiling.name = "Ceiling"
	ceiling.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


static func add_ceiling_haze(body: Node3D, height: float, footprint: Vector2, material: ShaderMaterial) -> void:
	if material == null:
		return
	var depth := height * CEILING_HAZE_FRACTION
	var haze := FogVolume.new()
	haze.name = "CeilingHaze"
	haze.shape = RenderingServer.FOG_VOLUME_SHAPE_BOX
	haze.size = Vector3(footprint.x, depth, footprint.y)
	haze.position.y = height - depth * 0.5
	haze.material = material
	body.add_child(haze)


func add_entry_seam_colliders() -> void:
	# Cover the shared slab edge for Jolt queries. Both strips sit inside the existing solids.
	var entry := Vector3.LEFT * room_width * 0.5
	var seam_width := 0.05
	add_box_collision(self, entry - Vector3.UP * FLOOR_THICKNESS * 0.5,
		Vector3(seam_width, FLOOR_THICKNESS, DOORWAY_WIDTH))
	add_box_collision(self, entry + Vector3.UP * (wall_height + CEILING_THICKNESS * 0.5),
		Vector3(seam_width, CEILING_THICKNESS, DOORWAY_WIDTH))


static func add_box(body: StaticBody3D, center: Vector3, size: Vector3, material: Material) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.mesh = mesh
	mesh_instance.material_override = material
	mesh_instance.position = center
	body.add_child(mesh_instance)
	add_box_collision(body, center, size)
	return mesh_instance


static func add_box_collision(body: StaticBody3D, center: Vector3, size: Vector3) -> void:
	var shape := BoxShape3D.new()
	shape.size = size
	var collision := CollisionShape3D.new()
	collision.shape = shape
	collision.position = center
	body.add_child(collision)
