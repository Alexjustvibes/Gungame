extends CanvasLayer
## In-game menu (Esc / Options). The game keeps running underneath (it's
## multiplayer), but your player stops responding to the controls while it's open.

var _panel: Control
var _resume: Button


func _ready() -> void:
	layer = 10
	_panel = ColorRect.new()
	(_panel as ColorRect).color = Color(0, 0, 0, 0.55)
	_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_panel)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_panel.add_child(center)
	var col := VBoxContainer.new()
	col.custom_minimum_size = Vector2(360, 0)
	col.add_theme_constant_override("separation", 12)
	center.add_child(col)
	var title := Label.new()
	title.text = "PAUSED"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 36)
	col.add_child(title)
	_resume = _button("Resume", close)
	col.add_child(_resume)
	col.add_child(_button("Leave game" if Net.is_online() else "Back to menu", _leave))
	_panel.visible = false


func _button(text: String, on_press: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 46)
	b.add_theme_font_size_override("font_size", 20)
	b.pressed.connect(on_press)
	return b


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("pause"):
		if _panel.visible:
			close()
		else:
			open()
		get_viewport().set_input_as_handled()
	elif not _panel.visible and event is InputEventMouseButton and event.pressed \
			and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		# Clicked back into the game window: grab the mouse again.
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		get_viewport().set_input_as_handled()


func open() -> void:
	_panel.visible = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_set_blocked(true)
	_resume.grab_focus()


func close() -> void:
	_panel.visible = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_set_blocked(false)


func _set_blocked(on: bool) -> void:
	for p in get_tree().get_nodes_in_group("local_player"):
		p.input_blocked = on


func _leave() -> void:
	if Net.is_online():
		Net.leave("")
	else:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		get_tree().change_scene_to_file(Net.MENU_SCENE)
