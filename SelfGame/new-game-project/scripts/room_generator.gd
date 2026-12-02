extends Node3D

const Room = preload("res://scripts/room.gd")
const Player = preload("res://scripts/player.gd")
const ROOM_SCENE := preload("res://scenes/room.tscn")
const BARRIER_SCENE := preload("res://scenes/barrier.tscn")
const SPHERE_SCENE := preload("res://scenes/sphere_agent.tscn")
const PLATE_SCENE := preload("res://scenes/pressure_plate.tscn")
const CUBE_SCENE := preload("res://scenes/cube.tscn")
const CEILING_HAZE_SHADER := preload("res://scenes/ceiling_haze.gdshader")
enum Encounter { KEY, WEAPON, WEIGHT }
enum RoomSize { SMALL, MEDIUM, MONUMENTAL }
const ENCOUNTER_TYPES: Array[String] = ["KEY", "WEAPON", "WEIGHT"]
const ROOM_SIZE_NAMES: Array[String] = ["Small", "Medium", "Monumental"]
const STARTER_ROOM_SIZE := Vector2(20.0, 20.0)
const ARCHITECTURE_REFERENCE_SIZE := Vector2(16.0, 16.0)
const ENCOUNTER_REFERENCE_SIZE := Vector2(20.0, 20.0)
# Phase endpoints use encounter density, classification bias, and environmental complexity in order.
const INTRO_PROGRESSION := Vector3(0.0, 0.0, 0.5)
const BAY_WIDTH: float = 2.35
const BAY_DEPTH: float = 3.1
const BAY_SPACING: float = 3.65
const MIN_ROOM_WIDTH: float = 6.5
const MIN_ROOM_DEPTH: float = 10.0
const BARRIER_SCALE: float = 0.55
const MAX_ENCOUNTERS_PER_ROOM: int = 6
const MAX_DISSOLUTION_STRUCTURES: int = 6
const SPHERE_SPAWN_POINTS: Array[Vector2] = [
	Vector2(0, 0),
	Vector2(-0.59, 0.86),
	Vector2(0.59, -0.86),
	Vector2(0.59, 0.86),
	Vector2(-0.59, -0.86),
]

@export_group("Room Dimensions")
## Footprints in meters. X is width along the progression and Y is depth.
@export var small_room_size := Vector2(12.0, 12.0)
@export var medium_room_size := ENCOUNTER_REFERENCE_SIZE
@export var monumental_room_size := Vector2(36.0, 36.0)
## Footprint of the empty final room in meters, with no random size variation.
@export var final_room_size := Vector2(60.0, 60.0)
## Maximum variation on each floor axis of rooms before the finale, in half-meter steps.
@export_range(0.0, 3.0, 0.5) var room_size_variation: float = 1.0
## Shared floor-to-ceiling height of the starter room, generated rooms, and connectors.
@export_range(Room.DOORWAY_HEIGHT, 80.0, 0.5) var wall_height: float = Room.DEFAULT_WALL_HEIGHT
@export_range(0.0, 12.0, 0.5) var room_spacing: float = 2.0
## Distance from the current room's exit at which the next room is generated.
@export_range(2.0, 6.0, 0.25) var generation_distance: float = 3.0

@export_subgroup("Size Weights")
## Relative Small (x), Medium (y), and Monumental (z) weights throughout Emergence.
@export var emergence_size_weights := Vector3(45.0, 40.0, 15.0)
## Relative Small, Medium, and Monumental weights throughout Reinforcement.
@export var reinforcement_size_weights := Vector3(35.0, 40.0, 25.0)
## Relative Small, Medium, and Monumental weights during Dissolution before the final room.
@export var dissolution_size_weights := Vector3(15.0, 35.0, 50.0)

@export_group("Lighting")
## Brightness of the unshaded white room and corridor ceilings.
@export_range(0.0, 2.0, 0.01) var ceiling_brightness: float = 1.12
## Strength of the atmospheric band below the ceiling. Zero disables haze.
@export_range(0.0, 1.0, 0.01) var ceiling_haze_intensity: float = 0.58
## Neutral ambient fill for walls, floors, and interaction objects.
@export_range(0.0, 1.0, 0.01) var ambient_light_energy: float = 0.68
## Strength of the overhead fill light in each room.
@export_range(0.0, 2.0, 0.01) var overhead_light_energy: float = 0.43

@export_group("Randomization")
## Generate a new run seed at startup and print it in the Godot output.
@export var randomize_seed: bool = true
## Seed used when Randomize Seed is off.
@export var random_seed: int = 353
## Maximum change in encounter count around the progression target, before phase and bay limits.
@export_range(0, 3, 1) var encounter_count_variation: int = 1
## Maximum shift in meters for each row of bays along the aisle, subject to wall clearance.
@export_range(0.0, 1.5, 0.05) var bay_position_variation: float = 0.45

@export_group("Progression")
## Number of generated rooms after the starter area. The last room has only its shell and light.
@export_range(3, 24, 1, "or_greater") var room_count: int = 16
## Last room of Emergence. Boundaries are clamped to leave at least one room per phase.
@export_range(1, 22, 1, "or_greater") var emergence_end_room: int = 5
## Last room of Reinforcement. Dissolution starts in the following room.
@export_range(2, 23, 1, "or_greater") var reinforcement_end_room: int = 12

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

@export_group("Dissolution")
@export_subgroup("Disruption", "disruption_")
## Minimum (x) and maximum (y) encounters, capped by available bays.
@export var disruption_encounters := Vector2i(2, 3)
## Fraction of peak classification influence applied to encounters and architecture.
@export_range(0.0, 1.0, 0.01) var disruption_classification_influence: float = 0.34
## Fraction of peak geometry complexity. Limits how many structures are placed and their size.
@export_range(0.0, 1.0, 0.01) var disruption_complexity: float = 0.65

@export_subgroup("Withdrawal", "withdrawal_")
## Minimum (x) and maximum (y) encounters, capped by available bays.
@export var withdrawal_encounters := Vector2i(1, 2)
@export_range(0.0, 1.0, 0.01) var withdrawal_classification_influence: float = 0.10
@export_range(0.0, 1.0, 0.01) var withdrawal_complexity: float = 0.30

@export_subgroup("Absence", "absence_")
## Minimum (x) and maximum (y) encounters, capped by available bays.
@export var absence_encounters := Vector2i(0, 1)
@export_range(0.0, 1.0, 0.01) var absence_classification_influence: float = 0.0
@export_range(0.0, 1.0, 0.01) var absence_complexity: float = 0.12

@export_group("Cellular Automata")
## Reference grid resolution at 16 x 16 m. It scales to the usable footprint, up to 24 cells per axis.
@export_range(4, 24) var grid_width: int = 8
@export_range(4, 24) var grid_depth: int = 8
## Maximum square cell size. Smaller rooms shrink cells to fit the grid.
@export_range(0.5, 4.0, 0.05) var cell_size: float = 1.75
@export_range(0.0, 1.0, 0.01) var initial_fill_probability: float = 0.60
@export_range(0, 10) var automaton_iterations: int = 3

@export_group("Interior Architecture")
## Seeded variation in initial fill probability, scaled by twice the room's complexity.
@export_range(0.0, 0.25, 0.01) var density_variation: float = 0.06
## Relative likelihood of each form family. Zero disables its forms.
@export_range(0.0, 5.0, 0.1) var partition_weight: float = 1.0
@export_range(0.0, 5.0, 0.1) var column_weight: float = 1.0
@export_range(0.0, 5.0, 0.1) var volume_weight: float = 1.0
## Minimum and maximum heights in meters before profile scaling and the room height limit.
@export var structure_height_range := Vector2(0.65, 8.2)
## Minimum and maximum footprint scale relative to the cells a form occupies.
@export var footprint_scale_range := Vector2(0.55, 0.95)

## Fraction of the automaton's eligible structures retained in WEAPON rooms.
@export_range(0.0, 1.0, 0.01) var weapon_fill_multiplier: float = 0.5

@export_subgroup("Composition")
## Maximum cells along either axis at 16 x 16 m. Larger rooms scale this up to eight.
@export_range(1, 8) var max_merge_span: int = 4
## Range for seeded room density. Lower values omit more regions and favour bigger merges.
@export var layout_density_range := Vector2(0.52, 0.94)
## Higher values concentrate surviving structures near one or two occupied areas.
@export_range(0.0, 1.0, 0.01) var clustering_strength: float = 0.65
## Maximum sideways offset as a fraction of a grid cell, capped by the reserved area.
@export_range(0.0, 0.5, 0.01) var structure_position_variation: float = 0.35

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
# The generator origin is the floor-level center of the starter room doorway.
var _exit_x: float = 0.0
var _frontier: StaticBody3D
var _emergence_encounters := Vector3i.ZERO
var _run_seed: int
var _ceiling_haze_material: ShaderMaterial


func _ready() -> void:
	_player = get_tree().get_first_node_in_group("player") as Player
	room_count = maxi(room_count, 3)
	room_spacing = maxf(0.0, room_spacing)
	room_size_variation = maxf(0.0, room_size_variation)
	wall_height = maxf(Room.DOORWAY_HEIGHT, wall_height)
	_configure_lighting()
	_add_room_shell("StarterRoom", Vector3.LEFT * STARTER_ROOM_SIZE.x * 0.5, STARTER_ROOM_SIZE, Room.Opening.EAST)
	_run_seed = random_seed
	if randomize_seed:
		var rng := RandomNumberGenerator.new()
		rng.randomize()
		_run_seed = rng.randi()
	print("Room generation seed: ", _run_seed)
	_generate_room(0)
	set_physics_process(_player != null)


func _configure_lighting() -> void:
	var environment := get_world_3d().environment
	if environment == null:
		return
	environment.ambient_light_energy = ambient_light_energy
	var forward_plus := RenderingServer.get_current_rendering_method() == "forward_plus"
	forward_plus = forward_plus and RenderingServer.get_rendering_device() != null
	var hazy := ceiling_haze_intensity > 0.0
	environment.volumetric_fog_enabled = forward_plus and hazy
	environment.fog_enabled = not forward_plus and hazy
	environment.glow_enabled = forward_plus and ceiling_brightness > 1.0
	if forward_plus:
		environment.glow_intensity = 0.16
		environment.glow_hdr_threshold = 1.05
		if not hazy:
			return
		var largest_preset := small_room_size.max(medium_room_size).max(monumental_room_size)
		var largest := STARTER_ROOM_SIZE.max(largest_preset + Vector2.ONE * room_size_variation).max(final_room_size)
		environment.volumetric_fog_length = Vector3(largest.x, wall_height, largest.y).length() + 2.0
		environment.volumetric_fog_density = 0.0
		environment.volumetric_fog_sky_affect = 0.0
		environment.volumetric_fog_temporal_reprojection_amount = 0.75
		_ceiling_haze_material = ShaderMaterial.new()
		_ceiling_haze_material.shader = CEILING_HAZE_SHADER
		_ceiling_haze_material.set_shader_parameter("haze_density", ceiling_haze_intensity)
		var white := Color(ceiling_brightness, ceiling_brightness, ceiling_brightness).srgb_to_linear()
		_ceiling_haze_material.set_shader_parameter("ceiling_radiance", white.r)
	elif hazy:
		var depth := wall_height * Room.CEILING_HAZE_FRACTION
		var white := minf(ceiling_brightness, 1.0)
		# Height fog starts above the playable area. Distance fog stays at zero.
		environment.fog_density = 0.0
		environment.fog_height = to_global(Vector3.UP * (wall_height - depth)).y
		environment.fog_height_density = -6.0 * ceiling_haze_intensity / depth
		environment.fog_light_color = Color(white, white, white)
		environment.fog_sky_affect = 0.0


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
	var size_weights: Vector3
	if room_number <= emergence_end:
		phase = "Emergence"
		progression = INTRO_PROGRESSION.lerp(emergence, float(room_index) / maxi(1, emergence_end - 1))
		size_weights = emergence_size_weights
	elif room_number <= reinforcement_end:
		phase = "Reinforcement"
		var progress := inverse_lerp(emergence_end, reinforcement_end, room_number)
		progression = emergence.lerp(peak, progress)
		size_weights = reinforcement_size_weights
	else:
		phase = "Dissolution"
		progression = Vector3.ZERO if is_final else _dissolution_progression(room_number - reinforcement_end - 1, peak)
		size_weights = dissolution_size_weights

	var size_rng := _room_rng(room_index, 4)
	var weights := _normalized_size_weights(size_weights)
	var size_index: int = RoomSize.MONUMENTAL if is_final else size_rng.rand_weighted(
		PackedFloat32Array([weights.x, weights.y, weights.z])
	)
	var sizes: Array[Vector2] = [small_room_size, medium_room_size, monumental_room_size]
	var footprint := final_room_size if is_final else sizes[size_index]
	var steps := floori(room_size_variation * 2.0)
	if not is_final and steps > 0:
		footprint += Vector2(size_rng.randi_range(-steps, steps), size_rng.randi_range(-steps, steps)) * 0.5
	footprint = footprint.max(Vector2(MIN_ROOM_WIDTH, MIN_ROOM_DEPTH))
	var classification := "NEUTRAL" if is_final else _active_classification()
	var entrance_x := _exit_x + room_spacing
	var center := Vector3.RIGHT * (entrance_x + footprint.x * 0.5)
	var openings := Room.Opening.WEST
	if not is_final:
		openings |= Room.Opening.EAST
	var room := _add_room_shell("Room_%d_0" % room_index, center, footprint, openings)

	var counts := Vector3i.ZERO
	if not is_final:
		counts = _populate_room(room, room_index, classification, progression, emergence_end, reinforcement_end)
	if room_spacing > 0.0:
		var corridor_center := Vector3.RIGHT * (_exit_x + room_spacing * 0.5)
		_add_corridor(corridor_center, room.ceiling_material)
	else:
		room.add_entry_seam_colliders()
	_exit_x = entrance_x + footprint.x
	_update_frontier(is_final)
	print(("Room %d/%d | %s | %s %.1f x %.1f m, height %.1f m"
		+ " | classification: %s | density: %.2f | bias: %.2f | complexity: %.2f"
		+ " | KEY: %d | WEAPON: %d | WEIGHT: %d") % [
		room_number, room_count, phase, ROOM_SIZE_NAMES[size_index], footprint.x, footprint.y, room.wall_height,
		classification, progression.x, progression.y, progression.z,
		counts.x, counts.y, counts.z
	])


func _add_room_shell(room_name: String, center: Vector3, footprint: Vector2, openings: int) -> Room:
	var room := ROOM_SCENE.instantiate() as Room
	room.name = room_name
	room.position = center
	room.room_width = footprint.x
	room.room_depth = footprint.y
	room.wall_height = wall_height
	room.ceiling_brightness = ceiling_brightness
	room.overhead_light_energy = overhead_light_energy
	room.openings = openings
	Room.add_ceiling_haze(room, wall_height, footprint, _ceiling_haze_material)
	add_child(room)
	return room


func _normalized_size_weights(weights: Vector3) -> Vector3:
	var positive := weights.max(Vector3.ZERO)
	var total := positive.dot(Vector3.ONE)
	return positive / total if total > 0.0 else Vector3.RIGHT


func _dissolution_progression(step: int, peak: Vector3) -> Vector3:
	var stage := mini(step, 2)
	var limits := _dissolution_encounter_range(stage)
	var influence := Vector3(
		disruption_classification_influence, withdrawal_classification_influence, absence_classification_influence
	)
	var complexity := Vector3(disruption_complexity, withdrawal_complexity, absence_complexity)
	return Vector3((limits.x + limits.y) * 0.5, peak.y * influence[stage], peak.z * complexity[stage])


func _dissolution_encounter_range(step: int) -> Vector2i:
	var ranges: Array[Vector2i] = [disruption_encounters, withdrawal_encounters, absence_encounters]
	var limits := ranges[mini(step, ranges.size() - 1)]
	return Vector2i(maxi(0, mini(limits.x, limits.y)), maxi(0, maxi(limits.x, limits.y)))


func _populate_room(
	room: Room, room_index: int, classification: String, progression: Vector3,
	emergence_end: int, reinforcement_end: int
) -> Vector3i:
	var encounter_rng := _room_rng(room_index, 1)
	var available := _encounter_bays(room, _room_rng(room_index, 2))
	var room_number := room_index + 1
	var target := _encounter_target(
		room_number, emergence_end, reinforcement_end, progression.x,
		_encounter_capacity(room, available.size()), _room_rng(room_index, 3)
	)
	var bays: Array[Rect2] = []
	var encounters: Array[int] = []
	var counts := Vector3i.ZERO
	var dominant := ENCOUNTER_TYPES.find(classification)
	var dissolution_step := room_number - reinforcement_end - 1
	var sphere_budget := clampi(sphere_count, 1, SPHERE_SPAWN_POINTS.size())
	if dissolution_step >= 0:
		sphere_budget = mini(sphere_budget, target)
	for index in range(target):
		var weights := _encounter_weights(dominant, progression.y, counts, sphere_budget)
		if room_number == emergence_end:
			_reserve_missing_emergence_types(weights, target - index)
		var encounter := encounter_rng.rand_weighted(weights)
		encounters.append(encounter)
		bays.append(available.pop_at(encounter_rng.randi_range(0, available.size() - 1)))
		counts[encounter] += 1
		if room_number <= emergence_end:
			_emergence_encounters[encounter] += 1

	var architecture_profile := "NEUTRAL" if room_index == 0 else classification
	var clear_areas: Array[Rect2] = []
	# Reserve a clear route from the central aisle to each selected bay.
	for bay in bays:
		var start := minf(0.0, bay.position.y)
		clear_areas.append(Rect2(bay.position.x, start, bay.size.x, maxf(0.0, bay.end.y) - start))
	_generate_interior(room, room_index, architecture_profile, progression, clear_areas, dissolution_step)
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


func _room_rng(room_index: int, stream: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([_run_seed, Vector2i(room_index, stream)])
	return rng


func _encounter_capacity(room: Room, bay_count: int) -> int:
	var clearance := Vector2(2.0 * Room.WALL_THICKNESS, 2.0 * Room.WALL_THICKNESS + Room.DOORWAY_WIDTH)
	var usable := Vector2(room.room_width, room.room_depth) - clearance
	var reference_usable := ENCOUNTER_REFERENCE_SIZE - clearance
	var area_ratio := (usable.x * usable.y) / (reference_usable.x * reference_usable.y)
	# Keep enough capacity for Emergence to introduce all three interactions.
	var capacity := clampi(roundi(MAX_ENCOUNTERS_PER_ROOM * sqrt(area_ratio)), ENCOUNTER_TYPES.size(), MAX_ENCOUNTERS_PER_ROOM)
	return mini(bay_count, capacity)


func _encounter_target(
	room_number: int, emergence_end: int, reinforcement_end: int, density: float,
	capacity: int, rng: RandomNumberGenerator
) -> int:
	if room_number == 1 and emergence_end > 1:
		return 0
	if room_number > reinforcement_end:
		var limits := _dissolution_encounter_range(room_number - reinforcement_end - 1)
		limits = limits.min(Vector2i.ONE * capacity)
		return rng.randi_range(limits.x, limits.y) if limits.x < limits.y else limits.x

	var minimum := 0
	if room_number <= emergence_end:
		minimum = 1
		if room_number == emergence_end:
			var missing := 0
			for encounter in range(ENCOUNTER_TYPES.size()):
				missing += int(_emergence_encounters[encounter] == 0)
			minimum = maxi(minimum, missing)
	else:
		minimum = maxi(1, roundi(emergence_encounter_density))
	minimum = mini(minimum, capacity)

	var nominal := roundi(density)
	var lower := clampi(nominal - encounter_count_variation, minimum, capacity)
	var upper := clampi(nominal + encounter_count_variation, minimum, capacity)
	return rng.randi_range(lower, upper) if lower < upper else lower


func _generate_interior(
	room: Room, room_index: int, classification: String, progression: Vector3,
	clear_areas: Array[Rect2], dissolution_step: int
) -> void:
	var complexity := progression.z
	var dissolving := dissolution_step >= 0
	var influence := progression.y if dissolving else complexity
	var rng := _room_rng(room_index, 0)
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
	fill = clampf(fill + fill_bonus * influence, 0.0, 1.0)
	var form_weights := Vector3(partition_weight, column_weight, volume_weight)
	form_weights *= Vector3.ONE.lerp(weight_multipliers, influence)
	var height_center := Vector2.ONE * (structure_height_range.x + structure_height_range.y) * 0.5
	var heights := height_center.lerp(structure_height_range, lerpf(0.7, 1.0, complexity))
	heights *= lerpf(1.0, height_multiplier, influence)
	var footprint := Vector2(room.room_width, room.room_depth)
	var footprint_scale := footprint / ARCHITECTURE_REFERENCE_SIZE
	var structure_scale := sqrt(minf(footprint_scale.x, footprint_scale.y))
	heights *= structure_scale
	var retention := lerpf(1.0, retention_multiplier, influence)
	var footprints := footprint_scale_range
	var structure_limit := -1
	if dissolving:
		structure_limit = ceili(complexity * MAX_DISSOLUTION_STRUCTURES)
		heights *= lerpf(0.45, 1.0, complexity)
		footprints *= lerpf(0.6, 1.0, complexity)
	var padding := Vector2.ONE * 2.0 * (Room.WALL_THICKNESS + Room.INTERIOR_WALL_CLEARANCE)
	var reference_usable := ARCHITECTURE_REFERENCE_SIZE - padding
	var usable := footprint - padding
	var dimensions := Vector2i((Vector2(grid_width, grid_depth) * usable / reference_usable).round())
	dimensions = dimensions.clamp(Vector2i(4, 4), Vector2i(24, 24))
	room.max_merge_span = clampi(1 + roundi(float(max_merge_span - 1) * structure_scale), 1, 8)
	if dissolving:
		room.max_merge_span = maxi(1, ceili(room.max_merge_span * complexity))
	room.layout_density_range = layout_density_range
	room.clustering_strength = clustering_strength
	room.structure_position_variation = structure_position_variation
	room.generate_interior(
		dimensions, cell_size, fill, automaton_iterations,
		rng, clear_areas, form_weights, heights, footprints, retention, structure_limit, dissolution_step == 0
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


func _encounter_bays(room: Room, rng: RandomNumberGenerator) -> Array[Rect2]:
	var bays: Array[Rect2] = []
	var aisle_edge := Room.DOORWAY_WIDTH * 0.5
	var usable_width := room.room_width - 2.0 * Room.WALL_THICKNESS
	var usable_half_depth := room.room_depth * 0.5 - Room.WALL_THICKNESS
	var depth_slack := usable_half_depth - aisle_edge - BAY_DEPTH
	if usable_width < BAY_WIDTH or depth_slack < 0.0:
		return bays
	var columns := floori((usable_width - BAY_WIDTH) / BAY_SPACING) + 1
	var row_width := BAY_WIDTH + (columns - 1) * BAY_SPACING
	var shift_limit := minf(bay_position_variation, (usable_width - row_width) * 0.5)
	for side in [-1, 1]:
		var opening := Room.Opening.NORTH if side == -1 else Room.Opening.SOUTH
		if (room.openings & opening) != 0:
			continue
		var shift := rng.randf_range(-shift_limit, shift_limit) if shift_limit > 0.0 else 0.0
		for column in range(columns):
			var x := shift + (column - (columns - 1) * 0.5) * BAY_SPACING
			var distance := aisle_edge + rng.randf_range(0.0, depth_slack * 0.8)
			var z := -distance - BAY_DEPTH if side == -1 else distance
			bays.append(Rect2(x - BAY_WIDTH * 0.5, z, BAY_WIDTH, BAY_DEPTH))
	return bays


func _spawn_flock(room: Room, bay: Rect2, count: int) -> void:
	var flock := Node3D.new()
	flock.name = "SphereEncounter"
	var center := bay.get_center()
	flock.position = Vector3(center.x, 0, center.y)
	room.add_child(flock, true)
	var half_bounds := Vector2(room.room_width, room.room_depth) * 0.5 - Vector2.ONE * (
		Room.WALL_THICKNESS + SphereAgent.BODY_RADIUS + 0.05
	)
	for index in range(count):
		var sphere := SPHERE_SCENE.instantiate() as SphereAgent
		var point := SPHERE_SPAWN_POINTS[index]
		sphere.position = Vector3(point.x, 1.5, point.y)
		sphere.flock_room = room
		sphere.room_bounds = Rect2(-half_bounds, half_bounds * 2.0)
		sphere.neighbor_radius = sphere_neighbor_radius
		sphere.separation_radius = sphere_separation_radius
		sphere.separation_weight = sphere_separation_weight
		sphere.cohesion_weight = sphere_cohesion_weight
		sphere.alignment_weight = sphere_alignment_weight
		flock.add_child(sphere, true)


func _update_frontier(is_final: bool) -> void:
	if _frontier != null:
		remove_child(_frontier)
		_frontier.queue_free()
		_frontier = null
	if is_final:
		return

	# Close the unbuilt end until its floor and connector are ready, including for thrown cubes.
	_frontier = StaticBody3D.new()
	_frontier.name = "UnbuiltConnection"
	_frontier.position.x = _exit_x
	Room.add_box(
		_frontier,
		Vector3(-Room.WALL_THICKNESS * 0.5, Room.DOORWAY_HEIGHT * 0.5, 0),
		Vector3(Room.WALL_THICKNESS, Room.DOORWAY_HEIGHT, Room.DOORWAY_WIDTH),
		Room.WALL_MATERIAL
	)
	add_child(_frontier)


func _add_corridor(center: Vector3, ceiling_material: Material) -> void:
	var corridor := StaticBody3D.new()
	corridor.name = "Corridor"
	corridor.position = center
	var outer_width := Room.DOORWAY_WIDTH + 2.0 * Room.WALL_THICKNESS
	Room.add_box(
		corridor,
		Vector3(0, -Room.FLOOR_THICKNESS * 0.5, 0),
		Vector3(room_spacing, Room.FLOOR_THICKNESS, outer_width),
		Room.FLOOR_MATERIAL
	)
	var side_offset := (Room.DOORWAY_WIDTH + Room.WALL_THICKNESS) * 0.5
	var wall_size := Vector3(room_spacing, wall_height, Room.WALL_THICKNESS)
	Room.add_box(corridor, Vector3(0, wall_height * 0.5, -side_offset), wall_size, Room.WALL_MATERIAL)
	Room.add_box(corridor, Vector3(0, wall_height * 0.5, side_offset), wall_size, Room.WALL_MATERIAL)
	var footprint := Vector2(room_spacing, outer_width)
	Room.add_ceiling(corridor, Vector3.UP * wall_height, footprint, ceiling_material)
	Room.add_ceiling_haze(corridor, wall_height, footprint, _ceiling_haze_material)
	add_child(corridor, true)
