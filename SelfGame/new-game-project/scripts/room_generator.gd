extends Node3D

const Room = preload("res://scripts/room.gd")
const Player = preload("res://scripts/player.gd")
const ROOM_SCENE := preload("res://scenes/room.tscn")
const BARRIER_SCENE := preload("res://scenes/barrier.tscn")
const SPHERE_SCENE := preload("res://scenes/sphere_agent.tscn")
const PLATE_SCENE := preload("res://scenes/pressure_plate.tscn")
const CUBE_SCENE := preload("res://scenes/cube.tscn")
const ENCOUNTER_PROFILES: Array[String] = ["KEY", "WEAPON", "WEIGHT"]
const BAY_WIDTH: float = 5.5
const BAY_DEPTH: float = 5.0
const SPHERE_SPAWN_POINTS: Array[Vector2] = [
	Vector2(0, 4.15),
	Vector2(-1.65, 4.15),
	Vector2(1.65, 4.15),
	Vector2(0.8, 2.65),
	Vector2(-0.8, 2.65),
]
const ENTRY_CELL := Vector2i.ZERO
const PROTOTYPE_LAYOUT: Array[Vector2i] = [
	ENTRY_CELL,
	Vector2i(1, 0),
	Vector2i(2, 0),
]

@export_range(5.0, 40.0, 0.5) var room_width: float = 12.0
@export_range(5.0, 40.0, 0.5) var room_depth: float = 12.0
@export_range(2.5, 8.0, 0.5) var wall_height: float = 4.0
@export_range(0.0, 12.0, 0.5) var room_spacing: float = 2.0
## Distance from the current room's exit at which the next room is generated.
@export_range(2.0, 6.0, 0.25) var generation_distance: float = 3.0

@export_group("Cellular Automata")
@export_range(4, 24) var grid_width: int = 8
@export_range(4, 24) var grid_depth: int = 8
## Maximum square cell size. Smaller rooms shrink cells to fit the grid.
@export_range(0.5, 4.0, 0.1) var cell_size: float = 1.2
@export_range(0.0, 1.0, 0.01) var initial_fill_probability: float = 0.60
@export_range(0, 10) var automaton_iterations: int = 3
@export var random_seed: int = 353

@export_group("Interior Architecture")
## Maximum seeded change to the initial fill probability in either direction per room.
@export_range(0.0, 0.25, 0.01) var density_variation: float = 0.06
## Relative likelihood of each form. Zero disables that form.
@export_range(0.0, 5.0, 0.1) var partition_weight: float = 1.0
@export_range(0.0, 5.0, 0.1) var column_weight: float = 1.0
@export_range(0.0, 5.0, 0.1) var volume_weight: float = 1.0
## Minimum and maximum heights in meters before profile scaling and the room height limit.
@export var structure_height_range := Vector2(0.7, 3.8)
## Minimum and maximum footprint scale relative to the cells a form occupies.
@export var footprint_scale_range := Vector2(0.55, 0.95)

@export_group("Classification Profiles")
@export_range(0.0, 1.0, 0.01) var key_barrier_chance: float = 0.85
@export_range(0.0, 1.0, 0.01) var weapon_sphere_chance: float = 0.85
@export_range(0.0, 1.0, 0.01) var weight_plate_chance: float = 0.85
@export_range(0.0, 1.0, 0.01) var neutral_encounter_chance: float = 0.0
## Fraction of the automaton's eligible structures retained in WEAPON rooms.
@export_range(0.0, 1.0, 0.01) var weapon_fill_multiplier: float = 0.5

@export_group("Sphere Flocking")
@export_range(1, 5) var sphere_count: int = 4
@export_range(1.0, 10.0, 0.1) var sphere_neighbor_radius: float = SphereAgent.DEFAULT_NEIGHBOR_RADIUS
@export_range(1.1, 4.0, 0.1) var sphere_separation_radius: float = SphereAgent.DEFAULT_SEPARATION_RADIUS
@export_range(0.0, 4.0, 0.05) var sphere_separation_weight: float = SphereAgent.DEFAULT_SEPARATION_WEIGHT
@export_range(0.0, 2.0, 0.05) var sphere_cohesion_weight: float = SphereAgent.DEFAULT_COHESION_WEIGHT
@export_range(0.0, 2.0, 0.05) var sphere_alignment_weight: float = SphereAgent.DEFAULT_ALIGNMENT_WEIGHT

var _player: Player
var _next_room_index: int = 1
var _frontier: StaticBody3D


func _ready() -> void:
	_player = get_tree().get_first_node_in_group("player") as Player
	_generate_room(0)
	set_physics_process(_player != null)


func _physics_process(_delta: float) -> void:
	if not is_instance_valid(_player):
		set_physics_process(false)
		return
	var offset := to_local(_player.global_position) - _frontier.position
	if Vector2(offset.x, offset.z).length_squared() > generation_distance ** 2:
		return

	var room_index := _next_room_index
	_next_room_index += 1
	_generate_room(room_index)
	if _next_room_index >= PROTOTYPE_LAYOUT.size():
		set_physics_process(false)


func _room_center(cell: Vector2i) -> Vector3:
	# The generator origin is the floor-level center of the starter room doorway.
	return Vector3(
		room_width * 0.5 + room_spacing + cell.x * (room_width + room_spacing),
		0,
		cell.y * (room_depth + room_spacing)
	)


func _generate_room(room_index: int) -> void:
	var classification := _active_classification()
	var cell := PROTOTYPE_LAYOUT[room_index]
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([random_seed, cell])

	var room := ROOM_SCENE.instantiate() as Room
	room.name = "Room_%d_%d" % [cell.x, cell.y]
	room.position = _room_center(cell)
	room.room_width = room_width
	room.room_depth = room_depth
	room.wall_height = wall_height
	room.openings = Room.Opening.WEST if cell == ENTRY_CELL else 0
	for direction in Room.OPENING_BY_DIRECTION:
		if PROTOTYPE_LAYOUT.has(cell + direction):
			room.openings |= Room.OPENING_BY_DIRECTION[direction]
	add_child(room)

	var encounter := _roll_encounter(classification, rng)
	var side := _encounter_side(room, encounter, rng)
	var clear_areas: Array[Rect2] = []
	if side != 0:
		var width := BAY_WIDTH
		if encounter == "WEAPON":
			width = maxf(width, room_width * 0.65)
		clear_areas.append(Rect2(-width * 0.5, minf(0.0, side * BAY_DEPTH), width, BAY_DEPTH))

	var fill := initial_fill_probability + rng.randf_range(-density_variation, density_variation)
	var form_weights := Vector3(partition_weight, column_weight, volume_weight)
	var heights := structure_height_range
	var retention := 1.0
	match classification:
		"KEY":
			fill += 0.08
			form_weights *= Vector3(4.0, 1.0, 1.0)
			heights *= 1.25
		"WEAPON":
			form_weights *= Vector3(0.35, 2.0, 0.75)
			retention = weapon_fill_multiplier
		"WEIGHT":
			fill += 0.1
			form_weights *= Vector3(0.5, 0.75, 4.0)
			heights *= 0.55
	room.generate_interior(
		Vector2i(grid_width, grid_depth), cell_size, clampf(fill, 0.0, 1.0), automaton_iterations,
		rng, clear_areas, form_weights, heights, footprint_scale_range, retention
	)

	var encounter_summary := "none" if encounter.is_empty() else "none (no suitable placement)"
	if side != 0:
		encounter_summary = _spawn_encounter(room, encounter, side, room_index)
	if room_spacing > 0.0:
		if room_index == 0:
			_add_corridor(Vector3(room_spacing * 0.5, 0, 0))
		else:
			var previous := PROTOTYPE_LAYOUT[room_index - 1]
			_add_corridor(
				room.position.lerp(_room_center(previous), 0.5),
				PI * 0.5 if cell.y != previous.y else 0.0
			)
	_update_frontier(room_index)
	print("Room %d | profile: %s | encounters: %s" % [room_index + 1, classification, encounter_summary])


func _active_classification() -> String:
	var cube: IdentityCube = _player.get_selected_cube() if is_instance_valid(_player) else null
	var classification := cube.get_classification(true) if cube != null else "UNDEFINED"
	return "NEUTRAL" if classification == "UNDEFINED" else classification


func _roll_encounter(classification: String, rng: RandomNumberGenerator) -> String:
	var chance := neutral_encounter_chance
	match classification:
		"KEY":
			chance = key_barrier_chance
		"WEAPON":
			chance = weapon_sphere_chance
		"WEIGHT":
			chance = weight_plate_chance
	if chance <= 0.0 or (chance < 1.0 and rng.randf() >= chance):
		return ""
	if classification == "NEUTRAL":
		return ENCOUNTER_PROFILES[rng.randi_range(0, ENCOUNTER_PROFILES.size() - 1)]
	return classification


func _encounter_side(room: Room, encounter: String, rng: RandomNumberGenerator) -> int:
	# Leave room for the existing scene geometry and its approach from the center aisle.
	if encounter.is_empty() or not is_instance_valid(_player):
		return 0
	if room_width < BAY_WIDTH + 2.0 * Room.WALL_THICKNESS:
		return 0
	if room_depth * 0.5 < BAY_DEPTH + Room.WALL_THICKNESS:
		return 0
	if encounter == "KEY" and wall_height < 3.0:
		return 0
	var sides: Array[int] = []
	if (room.openings & Room.Opening.NORTH) == 0:
		sides.append(-1)
	if (room.openings & Room.Opening.SOUTH) == 0:
		sides.append(1)
	return 0 if sides.is_empty() else sides[rng.randi_range(0, sides.size() - 1)]


func _spawn_encounter(room: Room, encounter: String, side: int, room_index: int) -> String:
	var object: Node3D
	var encounter_name: String
	match encounter:
		"KEY":
			object = BARRIER_SCENE.instantiate()
			object.position = Vector3(0, 1.5, side * 4.25)
			encounter_name = "Barrier"
		"WEAPON":
			encounter_name = "%d sphere agent(s)" % _spawn_flock(room, side)
		"WEIGHT":
			object = PLATE_SCENE.instantiate()
			object.position = Vector3(0, 0, side * 3.8)
			encounter_name = "PressurePlate"
	if object != null:
		room.add_child(object)

	var cube := CUBE_SCENE.instantiate() as IdentityCube
	cube.name = "EncounterCube"
	cube.cube_id = 4 + room_index
	cube.position = Vector3(-1.65, 0.4, side * 2.15)
	room.add_child(cube)
	return "%s, spare cube" % encounter_name


func _spawn_flock(room: Room, side: int) -> int:
	var count := clampi(sphere_count, 1, SPHERE_SPAWN_POINTS.size())
	var inset := Room.WALL_THICKNESS + SphereAgent.BODY_RADIUS
	var half_bounds := Vector2(room.room_width, room.room_depth) * 0.5 - Vector2.ONE * inset
	for index in range(count):
		var sphere := SPHERE_SCENE.instantiate() as SphereAgent
		var point := SPHERE_SPAWN_POINTS[index]
		sphere.position = Vector3(point.x, 1.5, side * point.y)
		sphere.room_bounds = Rect2(-half_bounds, half_bounds * 2.0)
		sphere.neighbor_radius = sphere_neighbor_radius
		sphere.separation_radius = sphere_separation_radius
		sphere.separation_weight = sphere_separation_weight
		sphere.cohesion_weight = sphere_cohesion_weight
		sphere.alignment_weight = sphere_alignment_weight
		room.add_child(sphere, true)
	return count


func _update_frontier(room_index: int) -> void:
	if _frontier != null:
		remove_child(_frontier)
		_frontier.queue_free()
		_frontier = null
	if room_index + 1 >= PROTOTYPE_LAYOUT.size():
		return

	# Close the unbuilt end until its floor and connector are ready, including for thrown cubes.
	var cell := PROTOTYPE_LAYOUT[room_index]
	var direction := PROTOTYPE_LAYOUT[room_index + 1] - cell
	var normal := Vector3(direction.x, 0, direction.y)
	var tangent := Vector3(absf(normal.z), 0, absf(normal.x))
	_frontier = StaticBody3D.new()
	_frontier.name = "UnbuiltConnection"
	_frontier.position = _room_center(cell) + normal * Vector3(room_width, 0, room_depth) * 0.5
	Room.add_box(
		_frontier,
		Vector3.UP * wall_height * 0.5 - normal * Room.WALL_THICKNESS * 0.5,
		tangent * Room.DOORWAY_WIDTH + normal.abs() * Room.WALL_THICKNESS + Vector3.UP * wall_height
	)
	add_child(_frontier)


func _add_corridor(center: Vector3, yaw: float = 0.0) -> void:
	var corridor := StaticBody3D.new()
	corridor.name = "Corridor"
	corridor.position = center
	corridor.rotation.y = yaw
	var outer_width := Room.DOORWAY_WIDTH + 2.0 * Room.WALL_THICKNESS
	Room.add_box(
		corridor,
		Vector3(0, -Room.FLOOR_THICKNESS * 0.5, 0),
		Vector3(room_spacing, Room.FLOOR_THICKNESS, outer_width)
	)
	var side_offset := (Room.DOORWAY_WIDTH + Room.WALL_THICKNESS) * 0.5
	var wall_size := Vector3(room_spacing, wall_height, Room.WALL_THICKNESS)
	Room.add_box(corridor, Vector3(0, wall_height * 0.5, -side_offset), wall_size)
	Room.add_box(corridor, Vector3(0, wall_height * 0.5, side_offset), wall_size)
	add_child(corridor, true)
