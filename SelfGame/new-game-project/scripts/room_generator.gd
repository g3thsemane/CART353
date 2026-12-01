extends Node3D

const Room = preload("res://scripts/room.gd")
const Player = preload("res://scripts/player.gd")
const ROOM_SCENE := preload("res://scenes/room.tscn")
const BARRIER_SCENE := preload("res://scenes/barrier.tscn")
const SPHERE_SCENE := preload("res://scenes/sphere_agent.tscn")
const PLATE_SCENE := preload("res://scenes/pressure_plate.tscn")
const CUBE_SCENE := preload("res://scenes/cube.tscn")
enum Encounter { KEY, WEAPON, WEIGHT }
const ENCOUNTER_TYPES: Array[String] = ["KEY", "WEAPON", "WEIGHT"]
# Phase endpoints use encounter density, classification bias, and environmental complexity in order.
const INTRO_PROGRESSION := Vector3(0.0, 0.0, 0.5)
const BAY_WIDTH: float = 2.35
const BAY_DEPTH: float = 3.1
const BAY_SPACING: float = 3.65
const BARRIER_SCALE: float = 0.55
const SPHERE_SPAWN_POINTS: Array[Vector2] = [
	Vector2(0, 0),
	Vector2(-0.59, 0.86),
	Vector2(0.59, -0.86),
	Vector2(0.59, 0.86),
	Vector2(-0.59, -0.86),
]

@export_range(5.0, 40.0, 0.5) var room_width: float = 12.0
@export_range(5.0, 40.0, 0.5) var room_depth: float = 12.0
@export_range(2.5, 8.0, 0.5) var wall_height: float = 4.0
@export_range(0.0, 12.0, 0.5) var room_spacing: float = 2.0
## Distance from the current room's exit at which the next room is generated.
@export_range(2.0, 6.0, 0.25) var generation_distance: float = 3.0

@export_group("Progression")
## Number of generated rooms after the starter area. The last room has only its shell and light.
@export_range(3, 24, 1, "or_greater") var room_count: int = 12
## Last room of Emergence. Boundaries are clamped to leave at least one room per phase.
@export_range(1, 22, 1, "or_greater") var emergence_end_room: int = 4
## Last room of Reinforcement. Dissolution starts in the following room.
@export_range(2, 23, 1, "or_greater") var reinforcement_end_room: int = 9

@export_subgroup("Encounter Density")
## Target number of encounters at each phase endpoint, subject to available bays.
@export_range(0.0, 6.0, 0.1) var emergence_encounter_density: float = 3.0
@export_range(0.0, 6.0, 0.1) var peak_encounter_density: float = 6.0

@export_subgroup("Classification Bias")
## Strength of the matching encounter's probability boost. Other types retain positive weights.
@export_range(0.0, 1.0, 0.01) var emergence_classification_bias: float = 0.24
@export_range(0.0, 1.0, 0.01) var peak_classification_bias: float = 1.0
@export_range(1.0, 10.0, 0.1) var dominant_encounter_weight: float = 6.0

@export_subgroup("Environmental Complexity")
## Scales automaton fill, structure size variation, and the strength of architectural profiles.
@export_range(0.0, 1.0, 0.01) var emergence_environmental_complexity: float = 0.6
@export_range(0.0, 1.0, 0.01) var peak_environmental_complexity: float = 1.0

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

## Fraction of the automaton's eligible structures retained in WEAPON rooms.
@export_range(0.0, 1.0, 0.01) var weapon_fill_multiplier: float = 0.5

@export_group("Sphere Flocking")
## Total sphere budget per room, divided among its weapon encounters.
@export_range(1, 5) var sphere_count: int = 4
@export_range(1.0, 10.0, 0.1) var sphere_neighbor_radius: float = SphereAgent.DEFAULT_NEIGHBOR_RADIUS
@export_range(1.1, 4.0, 0.1) var sphere_separation_radius: float = SphereAgent.DEFAULT_SEPARATION_RADIUS
@export_range(0.0, 4.0, 0.05) var sphere_separation_weight: float = SphereAgent.DEFAULT_SEPARATION_WEIGHT
@export_range(0.0, 2.0, 0.05) var sphere_cohesion_weight: float = SphereAgent.DEFAULT_COHESION_WEIGHT
@export_range(0.0, 2.0, 0.05) var sphere_alignment_weight: float = SphereAgent.DEFAULT_ALIGNMENT_WEIGHT

var _player: Player
var _next_room_index: int = 1
var _frontier: StaticBody3D
var _emergence_encounters := Vector3i.ZERO


func _ready() -> void:
	_player = get_tree().get_first_node_in_group("player") as Player
	room_count = maxi(room_count, 3)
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
	if _next_room_index >= room_count:
		set_physics_process(false)


func _room_center(room_index: int) -> Vector3:
	# The generator origin is the floor-level center of the starter room doorway.
	return Vector3(room_width * 0.5 + room_spacing + room_index * (room_width + room_spacing), 0, 0)


func _generate_room(room_index: int) -> void:
	var room_number := room_index + 1
	var is_final := room_number == room_count
	var emergence_end := clampi(emergence_end_room, 1, room_count - 2)
	var reinforcement_end := clampi(reinforcement_end_room, emergence_end + 1, room_count - 1)
	var emergence := INTRO_PROGRESSION
	if emergence_end > 1:
		emergence = Vector3(
			emergence_encounter_density, emergence_classification_bias, emergence_environmental_complexity
		)
	var peak := Vector3(peak_encounter_density, peak_classification_bias, peak_environmental_complexity)
	var phase: String
	var progression: Vector3
	if room_number <= emergence_end:
		phase = "Emergence"
		progression = INTRO_PROGRESSION.lerp(emergence, float(room_index) / maxi(1, emergence_end - 1))
	elif room_number <= reinforcement_end:
		phase = "Reinforcement"
		progression = emergence.lerp(peak, inverse_lerp(emergence_end, reinforcement_end, room_number))
	else:
		phase = "Dissolution"
		progression = peak.lerp(Vector3.ZERO, inverse_lerp(reinforcement_end, room_count, room_number))

	var classification := _active_classification()
	var room := ROOM_SCENE.instantiate() as Room
	room.name = "Room_%d_0" % room_index
	room.position = _room_center(room_index)
	room.room_width = room_width
	room.room_depth = room_depth
	room.wall_height = wall_height
	room.openings = Room.Opening.WEST
	if not is_final:
		room.openings |= Room.Opening.EAST
	add_child(room)

	var counts := Vector3i.ZERO
	if not is_final:
		counts = _populate_room(room, room_index, classification, progression, emergence_end)
	if room_spacing > 0.0:
		var corridor_center := room.position - Vector3.RIGHT * (room_width + room_spacing) * 0.5
		_add_corridor(corridor_center)
	_update_frontier(room_index)
	print(("Room %d/%d | %s | classification: %s | density: %.2f | bias: %.2f | complexity: %.2f"
		+ " | KEY: %d | WEAPON: %d | WEIGHT: %d") % [
		room_number, room_count, phase, classification, progression.x, progression.y, progression.z,
		counts.x, counts.y, counts.z
	])


func _populate_room(
	room: Room, room_index: int, classification: String, progression: Vector3, emergence_end: int
) -> Vector3i:
	var encounter_rng := RandomNumberGenerator.new()
	encounter_rng.seed = hash([random_seed, Vector2i(room_index, 1)])
	var available := _encounter_bays(room)
	var target := clampi(roundi(progression.x), 0, available.size())
	var bays: Array[Rect2] = []
	var encounters: Array[int] = []
	var counts := Vector3i.ZERO
	var dominant := ENCOUNTER_TYPES.find(classification)
	var sphere_budget := clampi(sphere_count, 1, SPHERE_SPAWN_POINTS.size())
	for index in range(target):
		var weights := _encounter_weights(dominant, progression.y, counts, sphere_budget)
		if room_index + 1 == emergence_end:
			_reserve_missing_emergence_types(weights, target - index)
		var encounter := encounter_rng.rand_weighted(weights)
		encounters.append(encounter)
		bays.append(available.pop_at(encounter_rng.randi_range(0, available.size() - 1)))
		counts[encounter] += 1
		if room_index + 1 <= emergence_end:
			_emergence_encounters[encounter] += 1

	var architecture_profile := "NEUTRAL" if room_index == 0 else classification
	_generate_interior(room, room_index, architecture_profile, progression.z, bays)
	var remaining_flocks := counts[Encounter.WEAPON]
	for index in range(encounters.size()):
		var bay := bays[index]
		match encounters[index]:
			Encounter.KEY:
				var barrier := BARRIER_SCENE.instantiate() as Node3D
				var center := bay.get_center()
				var z := center.y + signf(center.y) * (BAY_DEPTH * 0.5 - 0.3)
				barrier.scale = Vector3.ONE * BARRIER_SCALE
				barrier.position = Vector3(center.x, 1.5 * BARRIER_SCALE, z)
				room.add_child(barrier, true)
			Encounter.WEAPON:
				var flock_size := ceili(float(sphere_budget) / remaining_flocks)
				_spawn_flock(room, bay, flock_size)
				sphere_budget -= flock_size
				remaining_flocks -= 1
			Encounter.WEIGHT:
				var plate := PLATE_SCENE.instantiate() as Node3D
				var center := bay.get_center()
				plate.position = Vector3(center.x, 0, center.y)
				room.add_child(plate, true)
	if not bays.is_empty():
		var cube := CUBE_SCENE.instantiate() as IdentityCube
		var center := bays[0].get_center()
		cube.name = "EncounterCube"
		cube.cube_id = 4 + room_index
		var aisle_edge := Room.DOORWAY_WIDTH * 0.5 - 0.35
		cube.position = Vector3(center.x, 0.4, signf(center.y) * aisle_edge)
		room.add_child(cube)
	return counts


func _generate_interior(
	room: Room, room_index: int, classification: String, complexity: float, clear_areas: Array[Rect2]
) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([random_seed, Vector2i(room_index, 0)])
	var variation := density_variation * complexity * 2.0
	var fill := initial_fill_probability * lerpf(0.4, 1.6, complexity)
	fill += rng.randf_range(-variation, variation)
	var fill_bonus := 0.0
	var weight_multipliers := Vector3.ONE
	var height_multiplier := 1.0
	var retention_multiplier := 1.0
	match classification:
		"KEY":
			fill_bonus = 0.08
			weight_multipliers = Vector3(4.0, 1.0, 1.0)
			height_multiplier = 1.25
		"WEAPON":
			weight_multipliers = Vector3(0.35, 2.0, 0.75)
			retention_multiplier = weapon_fill_multiplier
		"WEIGHT":
			fill_bonus = 0.1
			weight_multipliers = Vector3(0.5, 0.75, 4.0)
			height_multiplier = 0.55
	fill = clampf(fill + fill_bonus * complexity, 0.0, 1.0)
	var form_weights := Vector3(partition_weight, column_weight, volume_weight)
	form_weights *= Vector3.ONE.lerp(weight_multipliers, complexity)
	var height_center := Vector2.ONE * (structure_height_range.x + structure_height_range.y) * 0.5
	var heights := height_center.lerp(structure_height_range, 0.5 + complexity)
	heights *= lerpf(1.0, height_multiplier, complexity)
	var retention := lerpf(1.0, retention_multiplier, complexity)
	room.generate_interior(
		Vector2i(grid_width, grid_depth), cell_size, fill, automaton_iterations,
		rng, clear_areas, form_weights, heights, footprint_scale_range, retention
	)


func _active_classification() -> String:
	var cube: IdentityCube = _player.get_selected_cube() if is_instance_valid(_player) else null
	var classification := cube.get_classification(true) if cube != null else "UNDEFINED"
	return "NEUTRAL" if classification == "UNDEFINED" else classification


func _encounter_weights(
	dominant: int, bias: float, counts: Vector3i, sphere_budget: int
) -> PackedFloat32Array:
	var weights := PackedFloat32Array([1.0, 1.0, 1.0])
	if dominant >= 0:
		weights[dominant] = lerpf(1.0, dominant_encounter_weight, bias)
	# Repeats remain possible while rooms with several bays tend to offer a mix.
	for encounter in range(weights.size()):
		weights[encounter] /= 1.0 + counts[encounter]
	if counts[Encounter.WEAPON] >= sphere_budget:
		weights[Encounter.WEAPON] = 0.0
	return weights


func _reserve_missing_emergence_types(weights: PackedFloat32Array, slots_left: int) -> void:
	# Use the last available Emergence bays to cover types the player hasn't encountered yet.
	var missing := 0
	for encounter in range(weights.size()):
		if _emergence_encounters[encounter] == 0 and weights[encounter] > 0.0:
			missing += 1
	if missing == 0 or slots_left > missing:
		return
	for encounter in range(weights.size()):
		if _emergence_encounters[encounter] > 0:
			weights[encounter] = 0.0


func _encounter_bays(room: Room) -> Array[Rect2]:
	var bays: Array[Rect2] = []
	var aisle_edge := Room.DOORWAY_WIDTH * 0.5
	var usable_width := room.room_width - 2.0 * Room.WALL_THICKNESS
	var usable_half_depth := room.room_depth * 0.5 - Room.WALL_THICKNESS
	if usable_width < BAY_WIDTH or usable_half_depth < aisle_edge + BAY_DEPTH:
		return bays
	var columns := mini(3, floori((usable_width - BAY_WIDTH) / BAY_SPACING) + 1)
	for side in [-1, 1]:
		var opening := Room.Opening.NORTH if side == -1 else Room.Opening.SOUTH
		if (room.openings & opening) != 0:
			continue
		var z := -aisle_edge - BAY_DEPTH if side == -1 else aisle_edge
		for column in range(columns):
			var x := (column - (columns - 1) * 0.5) * BAY_SPACING
			bays.append(Rect2(x - BAY_WIDTH * 0.5, z, BAY_WIDTH, BAY_DEPTH))
	return bays


func _spawn_flock(room: Room, bay: Rect2, count: int) -> void:
	var flock := Node3D.new()
	flock.name = "SphereEncounter"
	var center := bay.get_center()
	flock.position = Vector3(center.x, 0, center.y)
	room.add_child(flock, true)
	var half_bounds := bay.size * 0.5 - Vector2.ONE * (SphereAgent.BODY_RADIUS + 0.05)
	for index in range(count):
		var sphere := SPHERE_SCENE.instantiate() as SphereAgent
		var point := SPHERE_SPAWN_POINTS[index]
		sphere.position = Vector3(point.x, 1.5, point.y)
		sphere.room_bounds = Rect2(-half_bounds, half_bounds * 2.0)
		sphere.neighbor_radius = sphere_neighbor_radius
		sphere.separation_radius = sphere_separation_radius
		sphere.separation_weight = sphere_separation_weight
		sphere.cohesion_weight = sphere_cohesion_weight
		sphere.alignment_weight = sphere_alignment_weight
		flock.add_child(sphere, true)


func _update_frontier(room_index: int) -> void:
	if _frontier != null:
		remove_child(_frontier)
		_frontier.queue_free()
		_frontier = null
	if room_index + 1 >= room_count:
		return

	# Close the unbuilt end until its floor and connector are ready, including for thrown cubes.
	_frontier = StaticBody3D.new()
	_frontier.name = "UnbuiltConnection"
	_frontier.position = _room_center(room_index) + Vector3.RIGHT * room_width * 0.5
	Room.add_box(
		_frontier,
		Vector3(-Room.WALL_THICKNESS * 0.5, wall_height * 0.5, 0),
		Vector3(Room.WALL_THICKNESS, wall_height, Room.DOORWAY_WIDTH)
	)
	add_child(_frontier)


func _add_corridor(center: Vector3) -> void:
	var corridor := StaticBody3D.new()
	corridor.name = "Corridor"
	corridor.position = center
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
