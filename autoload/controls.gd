extends Node
## Controls (autoload)
## Registers every input action for keyboard/mouse AND gamepad (DualSense / Xbox
## on Windows and macOS) when the game starts, and tracks which device was
## used last so on-screen prompts can show the right buttons.
##
## Godot names gamepad buttons by position (Xbox letters), so on a PS5 pad:
##   JOY_BUTTON_A = Cross (✕)    JOY_BUTTON_B = Circle (○)
##   JOY_BUTTON_X = Square (□)   JOY_BUTTON_Y = Triangle (△)

signal device_changed(is_gamepad: bool)

const STICK_DEADZONE := 0.18
const TRIGGER_DEADZONE := 0.25

## Mouse look, radians per pixel.
var mouse_sensitivity := 0.0024
## Controller look, max turn speed in radians per second at full stick.
var stick_yaw_speed := 2.7
var stick_pitch_speed := 1.9
var stick_deadzone := STICK_DEADZONE
var trigger_deadzone := TRIGGER_DEADZONE
var invert_y := false

var using_gamepad := false

# action -> [keyboard/mouse prompt, PlayStation prompt, Xbox prompt]
const PROMPTS := {
	"move": ["WASD", "L-stick", "L-stick"],
	"look": ["Mouse", "R-stick", "R-stick"],
	"aim": ["RMB", "L2", "LT"],
	"fire": ["LMB", "R2", "RT"],
	"sprint": ["Shift", "L3", "LS"],
	"crouch": ["C", "○", "B"],
	"reload": ["R", "□", "X"],
	"interact": ["E", "△", "Y"],
	"swap_shoulder": ["Q", "R3", "RS"],
	"switch_weapon": ["1 / 2 / Wheel", "D-pad ↑", "D-pad ↑"],
	"slot_1": ["1", "D-pad ↑", "D-pad ↑"],
	"slot_2": ["2", "D-pad ↑", "D-pad ↑"],
	"slot_3": ["3", "R1", "RB"],
	"heal": ["F (hold)", "D-pad ↓ (hold)", "D-pad ↓ (hold)"],
	"tactical": ["G", "R1", "RB"],
	"ping": ["Z / MMB", "L1", "LB"],
	"melee": ["V", "✕", "A"],
	"scoreboard": ["Tab", "Touchpad", "View"],
	"switch_team": ["T", "D-pad ←", "D-pad ←"],
	"start_match": ["Enter (hold)", "D-pad → (hold)", "D-pad → (hold)"],
	"pause": ["Esc", "Options", "Menu"],
	"ui_tab_prev": ["[", "L1", "LB"],
	"ui_tab_next": ["]", "R1", "RB"],
}

const STICK_ACTIONS := [
	"move_forward", "move_back", "move_left", "move_right",
	"look_up", "look_down", "look_left", "look_right",
]
const TRIGGER_ACTIONS := ["aim", "fire"]


func _enter_tree() -> void:
	_register_actions()


func _ready() -> void:
	var s := get_node_or_null("/root/Settings")
	if s != null:
		mouse_sensitivity = s.mouse_sensitivity
		stick_yaw_speed = s.stick_yaw_speed
		stick_pitch_speed = s.stick_pitch_speed
		invert_y = s.invert_y
		apply_deadzones(s.stick_deadzone, s.trigger_deadzone)


func _register_actions() -> void:
	_action("move_forward", stick_deadzone, [_key(KEY_W), _axis(JOY_AXIS_LEFT_Y, -1.0)])
	_action("move_back", stick_deadzone, [_key(KEY_S), _axis(JOY_AXIS_LEFT_Y, 1.0)])
	_action("move_left", stick_deadzone, [_key(KEY_A), _axis(JOY_AXIS_LEFT_X, -1.0)])
	_action("move_right", stick_deadzone, [_key(KEY_D), _axis(JOY_AXIS_LEFT_X, 1.0)])

	_action("look_up", stick_deadzone, [_axis(JOY_AXIS_RIGHT_Y, -1.0)])
	_action("look_down", stick_deadzone, [_axis(JOY_AXIS_RIGHT_Y, 1.0)])
	_action("look_left", stick_deadzone, [_axis(JOY_AXIS_RIGHT_X, -1.0)])
	_action("look_right", stick_deadzone, [_axis(JOY_AXIS_RIGHT_X, 1.0)])

	_action("aim", trigger_deadzone, [_mouse(MOUSE_BUTTON_RIGHT), _axis(JOY_AXIS_TRIGGER_LEFT, 1.0)])
	_action("fire", trigger_deadzone, [_mouse(MOUSE_BUTTON_LEFT), _axis(JOY_AXIS_TRIGGER_RIGHT, 1.0)])
	_action("sprint", 0.5, [_key(KEY_SHIFT), _joy(JOY_BUTTON_LEFT_STICK)])
	_action("crouch", 0.5, [_key(KEY_C), _key(KEY_CTRL), _joy(JOY_BUTTON_B)])
	_action("reload", 0.5, [_key(KEY_R), _joy(JOY_BUTTON_X)])
	_action("interact", 0.5, [_key(KEY_E), _joy(JOY_BUTTON_Y)])
	_action("swap_shoulder", 0.5, [_key(KEY_Q), _joy(JOY_BUTTON_RIGHT_STICK)])
	_action("switch_weapon", 0.5, [_mouse(MOUSE_BUTTON_WHEEL_UP), _mouse(MOUSE_BUTTON_WHEEL_DOWN), _joy(JOY_BUTTON_DPAD_UP)])
	_action("slot_1", 0.5, [_key(KEY_1)])
	_action("slot_2", 0.5, [_key(KEY_2)])
	_action("slot_3", 0.5, [_key(KEY_3)])
	_action("heal", 0.5, [_key(KEY_F), _joy(JOY_BUTTON_DPAD_DOWN)])
	_action("tactical", 0.5, [_key(KEY_G), _joy(JOY_BUTTON_RIGHT_SHOULDER)])
	_action("ping", 0.5, [_key(KEY_Z), _mouse(MOUSE_BUTTON_MIDDLE), _joy(JOY_BUTTON_LEFT_SHOULDER)])
	_action("melee", 0.5, [_key(KEY_V), _joy(JOY_BUTTON_A)])
	_action("scoreboard", 0.5, [_key(KEY_TAB), _joy(JOY_BUTTON_TOUCHPAD), _joy(JOY_BUTTON_BACK)])
	_action("switch_team", 0.5, [_key(KEY_T), _joy(JOY_BUTTON_DPAD_LEFT)])
	_action("start_match", 0.5, [_key(KEY_ENTER), _key(KEY_KP_ENTER), _joy(JOY_BUTTON_DPAD_RIGHT)])
	_action("pause", 0.5, [_key(KEY_ESCAPE), _joy(JOY_BUTTON_START)])
	_action("ui_tab_prev", 0.5, [_key(KEY_BRACKETLEFT), _joy(JOY_BUTTON_LEFT_SHOULDER)])
	_action("ui_tab_next", 0.5, [_key(KEY_BRACKETRIGHT), _joy(JOY_BUTTON_RIGHT_SHOULDER)])


## Update analog stick and trigger deadzones on already-registered InputMap actions.
func apply_deadzones(stick_dz: float, trig_dz: float) -> void:
	stick_deadzone = clampf(stick_dz, 0.05, 0.5)
	trigger_deadzone = clampf(trig_dz, 0.05, 0.8)
	for action_name in STICK_ACTIONS:
		if InputMap.has_action(action_name):
			InputMap.action_set_deadzone(action_name, stick_deadzone)
	for action_name in TRIGGER_ACTIONS:
		if InputMap.has_action(action_name):
			InputMap.action_set_deadzone(action_name, trigger_deadzone)


func _input(event: InputEvent) -> void:
	var pad := false
	var kbm := false
	if event is InputEventJoypadButton:
		pad = event.pressed
	elif event is InputEventJoypadMotion:
		pad = absf(event.axis_value) > 0.45
	elif event is InputEventKey or event is InputEventMouseButton:
		kbm = event.pressed
	elif event is InputEventMouseMotion:
		kbm = event.relative.length() > 6.0
	if pad and not using_gamepad:
		using_gamepad = true
		device_changed.emit(true)
	elif kbm and using_gamepad:
		using_gamepad = false
		device_changed.emit(false)


## The button to show for an action, honoring Settings.prompt_style when available.
func prompt(action: String) -> String:
	var style := "auto"
	var settings := get_node_or_null("/root/Settings")
	if settings != null:
		style = str(settings.prompt_style)
	return prompt_for_style(action, style)


## The button glyph for an action under an explicit prompt style ("auto"|"ps"|"xbox"|"kbm").
func prompt_for_style(action: String, style: String) -> String:
	if not PROMPTS.has(action):
		return action
	var resolved := style
	if resolved == "auto" or resolved.is_empty():
		resolved = "ps" if using_gamepad else "kbm"
	var entry: Array = PROMPTS[action]
	match resolved:
		"ps":
			return entry[1]
		"xbox":
			return entry[2] if entry.size() > 2 else entry[1]
		_:
			return entry[0]


## Right-stick look for this frame, in radians (x = yaw, y = pitch), with a
## response curve for fine aim and a ramp-up when the stick is held at the edge.
var _edge_time := 0.0

func stick_look(delta: float, sensitivity_scale: float) -> Vector2:
	var raw := Input.get_vector("look_left", "look_right", "look_up", "look_down")
	if raw == Vector2.ZERO:
		_edge_time = 0.0
		return Vector2.ZERO
	var mag := raw.length()
	var curved := raw.normalized() * pow(mag, 2.2)
	if mag > 0.92:
		_edge_time += delta
	else:
		_edge_time = 0.0
	var boost := 1.0 + clampf((_edge_time - 0.2) / 0.35, 0.0, 1.0) * 0.45
	var y_sign := -1.0 if invert_y else 1.0
	return Vector2(
		curved.x * stick_yaw_speed * boost,
		curved.y * stick_pitch_speed * y_sign
	) * sensitivity_scale * delta


# --- helpers -----------------------------------------------------------------

func _action(action_name: String, deadzone: float, events: Array) -> void:
	if InputMap.has_action(action_name):
		InputMap.erase_action(action_name)
	InputMap.add_action(action_name, deadzone)
	for e in events:
		InputMap.action_add_event(action_name, e)


func _key(code: Key) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = code
	return e


func _mouse(button: MouseButton) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = button
	return e


func _joy(button: JoyButton) -> InputEventJoypadButton:
	var e := InputEventJoypadButton.new()
	e.button_index = button
	e.device = -1  # any controller
	return e


func _axis(axis: JoyAxis, direction: float) -> InputEventJoypadMotion:
	var e := InputEventJoypadMotion.new()
	e.axis = axis
	e.axis_value = direction
	e.device = -1
	return e
