extends CanvasLayer
## In-game menu (Esc / Options). The game keeps running underneath (it's
## multiplayer), but your player stops responding to the controls while it's open.

var _panel: Control
var _menu_card: PanelContainer
var _resume: Button
var _col: VBoxContainer
var _loadout_btn: Button
var _switch_team_btn: Button
var _end_match_btn: Button
var _leave_btn: Button
var _settings: SettingsPanel
var _loadout: LoadoutPanel
var _confirm_box: PanelContainer
var _confirm_title: Label
var _confirm_body: Label
var _confirm_ok: Button
var _confirm_cancel: Button


func _ready() -> void:
	layer = 10
	_panel = ColorRect.new()
	(_panel as ColorRect).color = Color(0, 0, 0, 0.58)
	_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	_panel.theme = UiStyle.build_theme()
	add_child(_panel)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_panel.add_child(center)

	_menu_card = PanelContainer.new()
	_menu_card.add_theme_stylebox_override("panel", UiStyle.panel_box(UiStyle.CHARCOAL_SOLID, UiStyle.BORDER, 6, 1, 22, 18))
	center.add_child(_menu_card)

	var col := VBoxContainer.new()
	_col = col
	col.custom_minimum_size = Vector2(360, 0)
	col.add_theme_constant_override("separation", 10)
	_menu_card.add_child(col)

	var title := UiStyle.label("PAUSED", 34, UiStyle.INK, HORIZONTAL_ALIGNMENT_CENTER)
	col.add_child(title)
	col.add_child(UiStyle.divider())

	_resume = _button("Resume", close)
	UiStyle.style_primary_button(_resume)
	col.add_child(_resume)

	_loadout_btn = _button("Loadout", func(): _open_sub(_loadout))
	col.add_child(_loadout_btn)

	_switch_team_btn = _button("Switch team", _switch_team)
	col.add_child(_switch_team_btn)

	_end_match_btn = _button("End match (to lobby)", _end_match)
	col.add_child(_end_match_btn)

	col.add_child(_button("Settings", func(): _open_sub(_settings)))

	_leave_btn = _button("Leave game" if Net.is_online() else "Back to menu", _on_leave_pressed)
	UiStyle.style_danger_button(_leave_btn)
	col.add_child(_leave_btn)

	var hint := InputGlyph.badge_row("pause", "back to the game", false, UiStyle.MUTED)
	hint.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_child(hint)

	_settings = SettingsPanel.new()
	_settings.visible = false
	center.add_child(_settings)
	_settings.closed.connect(_sub_closed)

	_loadout = LoadoutPanel.new()
	_loadout.visible = false
	center.add_child(_loadout)
	_loadout.closed.connect(_sub_closed)

	_confirm_box = _build_confirm_box()
	_confirm_box.visible = false
	center.add_child(_confirm_box)

	_panel.visible = false
	UiStyle.bind_ui_audio(self)


func _build_confirm_box() -> PanelContainer:
	var box := PanelContainer.new()
	box.add_theme_stylebox_override("panel", UiStyle.panel_box(UiStyle.CHARCOAL_SOLID, UiStyle.BORDER_BRIGHT, 6, 1, 22, 18))
	box.custom_minimum_size = Vector2(420, 0)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 12)
	box.add_child(col)
	col.add_child(UiStyle.section_header("CONFIRM", UiStyle.CRIMSON))

	_confirm_title = UiStyle.label("Leave this LAN game?", 20, UiStyle.INK)
	_confirm_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_confirm_title)

	_confirm_body = UiStyle.label("", 14, UiStyle.MUTED)
	_confirm_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_confirm_body)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	_confirm_cancel = _button("Cancel", _close_confirm)
	_confirm_cancel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_confirm_cancel)
	_confirm_ok = _button("Confirm", _leave)
	_confirm_ok.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UiStyle.style_danger_button(_confirm_ok)
	row.add_child(_confirm_ok)
	col.add_child(row)
	return box


func _button(text: String, on_press: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 44)
	b.add_theme_font_size_override("font_size", 19)
	b.pressed.connect(on_press)
	return b


func _match_node() -> Match:
	return get_tree().get_first_node_in_group("match") as Match


func _in_lobby() -> bool:
	var m := _match_node()
	return m != null and m.phase == Match.Phase.LOBBY


func _in_practice() -> bool:
	return _match_node() == null


func _sub_open() -> bool:
	return _settings.visible or _loadout.visible


func _open_sub(panel: Control) -> void:
	_menu_card.visible = false
	_col.visible = false
	_confirm_box.visible = false
	if panel == _loadout:
		_loadout.open(true)
	else:
		_settings.open()


func _sub_closed() -> void:
	_confirm_box.visible = false
	_menu_card.visible = true
	_col.visible = true
	_resume.grab_focus()


func _open_confirm() -> void:
	var hosting := multiplayer.is_server()
	_confirm_title.text = "Stop hosting for everyone?" if hosting else "Leave this LAN game?"
	_confirm_body.text = ("All connected players will be disconnected and returned to the main menu."
		if hosting else "You will disconnect from this LAN match and return to the main menu.")
	_menu_card.visible = false
	_col.visible = false
	_confirm_box.visible = true
	_confirm_cancel.grab_focus()


func _close_confirm() -> void:
	_confirm_box.visible = false
	_menu_card.visible = true
	_col.visible = true
	UiStyle.play_ui(self, &"back")
	_leave_btn.grab_focus()


func _unhandled_input(event: InputEvent) -> void:
	if _panel.visible and _sub_open():
		return  # the open sub-screen handles its own back button
	if _panel.visible and _confirm_box.visible:
		if event.is_action_pressed("ui_cancel") or event.is_action_pressed("pause"):
			_close_confirm()
			get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("pause"):
		if _panel.visible:
			close()
		else:
			open()
		get_viewport().set_input_as_handled()
	elif _panel.visible and event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()
	elif not _panel.visible and event is InputEventMouseButton and event.pressed \
			and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		# Clicked back into the game window: grab the mouse again.
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		get_viewport().set_input_as_handled()


func open() -> void:
	var m := _match_node()
	var lobby := m != null and m.phase == Match.Phase.LOBBY
	var active_match := m != null and m.phase != Match.Phase.LOBBY
	_panel.visible = true
	_menu_card.visible = true
	_col.visible = true
	_settings.visible = false
	_loadout.visible = false
	_confirm_box.visible = false
	_loadout_btn.visible = lobby or _in_practice()
	_switch_team_btn.visible = lobby
	_end_match_btn.visible = multiplayer.is_server() and active_match
	_leave_btn.text = "Leave game" if Net.is_online() else "Back to menu"
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_set_blocked(true)
	UiStyle.play_ui(self, &"menu_open")
	_resume.grab_focus()


func close() -> void:
	if _sub_open():
		Settings.save()
	_settings.visible = false
	_loadout.visible = false
	_confirm_box.visible = false
	_panel.visible = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_set_blocked(false)
	UiStyle.play_ui(self, &"menu_close")


func _set_blocked(on: bool) -> void:
	for p in get_tree().get_nodes_in_group("local_player"):
		p.input_blocked = on


func _switch_team() -> void:
	var m := _match_node()
	if m != null and m.phase == Match.Phase.LOBBY:
		m.request_switch_team()
	close()


func _end_match() -> void:
	var m := _match_node()
	if m != null and multiplayer.is_server() and m.phase != Match.Phase.LOBBY:
		m.server_end_match()
	close()


func _on_leave_pressed() -> void:
	if Net.is_online():
		_open_confirm()
	else:
		_leave()


func _leave() -> void:
	_set_blocked(false)
	Net.leave("")
