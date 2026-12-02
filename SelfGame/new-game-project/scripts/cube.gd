extends RigidBody3D
class_name IdentityCube

const MIN_WEAPON_IMPACT_SPEED: float = 4.0

@export var cube_id: int = 1

var _incoming_throw_velocity: Vector3 = Vector3.ZERO

# History of all interactions
var use_history: Array[String] = []

# Counts of different uses
var use_counts: Dictionary = {
	"KEY": 0,
	"WEAPON": 0,
	"WEIGHT": 0
}


func launch(throw_velocity: Vector3) -> void:
	_incoming_throw_velocity = throw_velocity
	linear_velocity = throw_velocity


func cancel_throw() -> void:
	_incoming_throw_velocity = Vector3.ZERO


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if _incoming_throw_velocity.length_squared() < MIN_WEAPON_IMPACT_SPEED ** 2:
		cancel_throw()
		return

	if state.get_contact_count() == 0:
		_incoming_throw_velocity = state.linear_velocity
		return

	# The solver may already have slowed the cube. Check its incoming velocity.
	var incoming_velocity: Vector3 = _incoming_throw_velocity
	cancel_throw()
	for i in range(state.get_contact_count()):
		var sphere := state.get_contact_collider_object(i) as SphereAgent
		if sphere == null:
			continue

		var normal: Vector3 = state.get_contact_local_normal(i)
		if -incoming_velocity.dot(normal) >= MIN_WEAPON_IMPACT_SPEED:
			register_use("WEAPON")
			sphere.play_impact_feedback.call_deferred()
			if get_classification() == "WEAPON":
				sphere.retreat_from_weapon_hit()
			return


func register_use(action: String) -> void:
	# Only accept recognized interactions
	if not use_counts.has(action):
		return

	# Record the interaction
	use_history.append(action)

	# Increase the corresponding counter
	use_counts[action] += 1

	print("Cube ", cube_id, " used as: ", action)
	print("Current classification: ", get_classification())
	
	
func get_classification(require_unique: bool = false) -> String:
	var highest_count: int = 0
	var classification: String = "UNDEFINED"
	var tied := false

	for action in use_counts:
		var count: int = use_counts[action]
		if count > highest_count:
			highest_count = count
			classification = action
			tied = false
		elif count == highest_count and highest_count > 0:
			tied = true

	return "UNDEFINED" if require_unique and tied else classification


func get_use_history() -> Array[String]:
	return use_history
