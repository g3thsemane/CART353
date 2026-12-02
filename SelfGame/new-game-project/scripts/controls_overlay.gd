extends Control

const TOGGLE_ACTION := &"toggle_controls"
const CANCEL_ACTION := &"ui_cancel"

@export var open_hint: Label

var _previous_mouse_mode: Input.MouseMode
var _was_paused: bool

@onready var _bindings: GridContainer = %Bindings
@onready var _close_hint: Label = %CloseHint


func _ready() -> void:
	_show_open_hint()


func _input(event: InputEvent) -> void:
	if event.is_action_pressed(TOGGLE_ACTION) or (visible and event.is_action_pressed(CANCEL_ACTION)):
		get_viewport().set_input_as_handled()
		if visible:
			_close()
		else:
			_open()


func _open() -> void:
	_previous_mouse_mode = Input.mouse_mode
	_was_paused = get_tree().paused
	_refresh_bindings()
	get_tree().paused = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if open_hint != null:
		open_hint.hide()
	show()


func _close() -> void:
	hide()
	Input.mouse_mode = _previous_mouse_mode
	get_tree().paused = _was_paused
	_show_open_hint()


func _show_open_hint() -> void:
	if open_hint != null:
		open_hint.text = "Controls: %s" % _binding_for(TOGGLE_ACTION)
		open_hint.show()


func _refresh_bindings() -> void:
	for child in _bindings.get_children():
		_bindings.remove_child(child)
		child.queue_free()

	var movement: PackedStringArray = []
	for action in [&"move_forward", &"move_left", &"move_backward", &"move_right"]:
		movement.append(_binding_for(action))
	_add_row("Move", " / ".join(movement))
	_add_row("Look", "Mouse movement")
	_add_row("Jump", _binding_for(&"jump"))
	_add_row("Pick up cube", _binding_for(&"pickup"))
	_add_row("Cycle cubes", _binding_for(&"cycle_inventory"))
	_add_row("Interact / place cube", _binding_for(&"use_cube"))
	_add_row("Throw cube", _binding_for(&"throw_cube"))
	_add_row("Release cursor", _binding_for(CANCEL_ACTION))
	_add_row("Capture cursor", "Mouse click")
	_close_hint.text = "%s or %s to close" % [_binding_for(TOGGLE_ACTION), _binding_for(CANCEL_ACTION)]


func _add_row(action: String, binding: String) -> void:
	var action_label := Label.new()
	action_label.text = action
	_bindings.add_child(action_label)
	var binding_label := Label.new()
	binding_label.text = binding
	binding_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	binding_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_bindings.add_child(binding_label)


func _binding_for(action: StringName) -> String:
	var labels: PackedStringArray = []
	for event in InputMap.action_get_events(action):
		var label := ""
		if event is InputEventKey and event.physical_keycode != KEY_NONE:
			var key := DisplayServer.keyboard_get_keycode_from_physical(event.physical_keycode)
			if key == KEY_NONE:
				key = event.physical_keycode
			label = OS.get_keycode_string(key | event.get_modifiers_mask())
		elif event is InputEventKey or event is InputEventMouseButton:
			label = event.as_text()
		if not label.is_empty() and not labels.has(label):
			labels.append(label)
	return " or ".join(labels) if not labels.is_empty() else "Unbound"
