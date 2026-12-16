class_name SettingsPanel
extends PanelContainer
## Settings screen (main menu and pause menu). Four tabs; every change applies
## at once and is saved when you leave the screen.
## Pad: L1/R1 ([ / ] on keyboard) or the tab buttons switch tabs, ○ / Esc goes back.

signal closed

const TABS := ["Controls", "Camera & HUD", "Audio", "Graphics"]

var _tab := 0
var _tab_buttons: Array[Button] = []
var _rows: VBoxContainer
var _scroll: ScrollContainer


func _ready() -> void:
	add_theme_stylebox_override("panel", UiStyle.panel_box(UiStyle.CHARCOAL_SOLID, UiStyle.BORDER, 6, 1))
	custom_minimum_size = Vector2(760, 620)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 10)
	add_child(col)

	col.add_child(UiStyle.section_header("SETTINGS"))
	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 6)
	col.add_child(tabs)
	for i in TABS.size():
		var b := MenuKit.button(TABS[i], func(): show_tab(i), 16)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tabs.add_child(b)
		_tab_buttons.append(b)

	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.follow_focus = true
	col.add_child(_scroll)
	var pad := MarginContainer.new()
	pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pad.add_theme_constant_override("margin_right", 22)
	_scroll.add_child(pad)
	_rows = VBoxContainer.new()
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows.add_theme_constant_override("separation", 4)
	pad.add_child(_rows)

	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", 10)
	col.add_child(foot)
	var reset := MenuKit.button("Reset all to defaults", func():
		Settings.reset_defaults()
		Settings.save()
		show_tab(_tab), 16)
	UiStyle.style_danger_button(reset)
	foot.add_child(reset)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	foot.add_child(spacer)
	var back := MenuKit.button("Back", close, 16)
	back.custom_minimum_size.x = 160
	UiStyle.style_primary_button(back)
	foot.add_child(back)
	show_tab(0)


func open() -> void:
	visible = true
	show_tab(_tab)


func close() -> void:
	Settings.save()
	visible = false
	closed.emit()


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_tab_prev"):
		show_tab((_tab + TABS.size() - 1) % TABS.size())
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_tab_next"):
		show_tab((_tab + 1) % TABS.size())
		get_viewport().set_input_as_handled()


func show_tab(i: int) -> void:
	_tab = i
	for k in _tab_buttons.size():
		UiStyle.style_tab_button(_tab_buttons[k], k == i)
	for c in _rows.get_children():
		_rows.remove_child(c)
		c.queue_free()
	match i:
		0: _controls()
		1: _camera_hud()
		2: _audio()
		3: _graphics()
	await get_tree().process_frame
	var first := _first_focusable(_rows)
	if first and visible:
		first.grab_focus()


func _first_focusable(n: Node) -> Control:
	for c in n.get_children():
		if c is Control and (c as Control).focus_mode == Control.FOCUS_ALL and not (c is Label):
			return c
		var f := _first_focusable(c)
		if f:
			return f
	return null


# --- helpers ------------------------------------------------------------------------

func _getter(prop: String) -> Callable:
	return func(): return Settings.get(prop)


func _setter(prop: String) -> Callable:
	return func(v):
		Settings.set(prop, v)
		Settings.apply_all()


func _choice(label: String, prop: String, options: Array, hint := "") -> void:
	_rows.add_child(MenuKit.choice_row(label, options, _getter(prop), _setter(prop), hint))


func _toggle(label: String, prop: String, on_text := "On", off_text := "Off", hint := "") -> void:
	_rows.add_child(MenuKit.toggle_row(label, _getter(prop), _setter(prop), on_text, off_text, hint))


func _slider(label: String, prop: String, lo: float, hi: float, step: float, fmt: Callable = Callable(), hint := "") -> void:
	_rows.add_child(MenuKit.slider_row(label, lo, hi, step, _getter(prop), _setter(prop), fmt, hint))


func _heading(text: String) -> void:
	var l := UiStyle.label(text.to_upper(), 13, UiStyle.MUTED)
	l.custom_minimum_size = Vector2(0, 30)
	l.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_rows.add_child(l)


static func _times(v: float) -> String:
	return "%.2f×" % v


# --- tabs ---------------------------------------------------------------------------

func _controls() -> void:
	_heading("Mouse")
	_slider("Mouse sensitivity", "mouse_sensitivity", 0.0006, 0.006, 0.0001,
		func(v): return "%.1f" % (v / 0.0024 * 5.0))
	_slider("Aiming sensitivity", "ads_sensitivity_scale", 0.3, 1.0, 0.05, MenuKit.percent,
		"Look speed while aiming, compared with normal")
	_heading("Controller")
	_slider("Look speed (left / right)", "stick_yaw_speed", 1.0, 5.0, 0.1, func(v): return "%.1f" % v)
	_slider("Look speed (up / down)", "stick_pitch_speed", 0.8, 4.0, 0.1, func(v): return "%.1f" % v)
	_slider("Stick deadzone", "stick_deadzone", 0.05, 0.4, 0.01, MenuKit.percent)
	_slider("Trigger deadzone", "trigger_deadzone", 0.05, 0.6, 0.01, MenuKit.percent)
	_toggle("Aim slowdown over targets", "aim_assist_slowdown")
	_heading("Both")
	_toggle("Invert look up / down", "invert_y")
	_toggle("Crouch", "crouch_toggle", "Press to toggle", "Hold")
	_toggle("Aim", "aim_hold", "Hold", "Press to toggle")
	_toggle("Sprint", "sprint_hold", "Hold", "Press to toggle")
	_choice("Button icons", "prompt_style",
		[["auto", "Automatic"], ["ps", "PlayStation"], ["xbox", "Xbox"], ["kbm", "Keyboard"]])


func _camera_hud() -> void:
	_heading("Camera")
	_slider("Field of view", "fov_normal", 50.0, 80.0, 1.0, func(v): return "%d°" % roundi(v))
	_slider("Camera bob", "head_bob_scale", 0.0, 1.5, 0.05, MenuKit.percent)
	_choice("Start on shoulder", "default_shoulder", [[1, "Right"], [-1, "Left"]])
	_heading("HUD")
	_slider("HUD size", "hud_scale", 0.8, 1.3, 0.05, MenuKit.percent)
	_choice("Crosshair", "reticle_mode",
		[["ads", "Only when aiming"], ["hip_dot", "Aiming + small dot"], ["always", "Always"]])
	_toggle("Crosshair opens with sway", "reticle_dynamic")
	_choice("Crosshair colour", "reticle_color", [
		[Color(0.92, 0.90, 0.84), "Bone"], [Color(0.45, 0.95, 0.55), "Green"],
		[Color(0.35, 0.85, 0.95), "Cyan"], [Color(0.98, 0.85, 0.25), "Yellow"]])
	_toggle("Hitmarkers", "hitmarker_enabled")
	_slider("Low-health red edges", "vignette_intensity", 0.0, 1.5, 0.05, MenuKit.percent)
	_toggle("Control hints (top left)", "show_hints", "Show", "Hide")
	_toggle("Speed / sway readout", "show_telemetry", "Show", "Hide")


func _audio() -> void:
	_slider("Master volume", "master_vol", 0.0, 1.0, 0.05, MenuKit.percent)
	_slider("Effects (guns, steps)", "sfx_vol", 0.0, 1.0, 0.05, MenuKit.percent)
	_slider("Menu sounds", "ui_vol", 0.0, 1.0, 0.05, MenuKit.percent)
	_slider("Ambience (wind, water)", "ambience_vol", 0.0, 1.0, 0.05, MenuKit.percent)
	_toggle("Mute when in the background", "mute_unfocused")


func _graphics() -> void:
	_choice("Display", "display_mode",
		[[0, "Window"], [1, "Borderless fullscreen"], [2, "Exclusive fullscreen"]])
	_toggle("VSync", "vsync")
	_choice("Frame-rate cap", "fps_cap", [[0, "None"], [30, "30"], [60, "60"], [120, "120"], [144, "144"]])
	_slider("Render scale", "render_scale", 0.5, 1.0, 0.05, MenuKit.percent,
		"Lower = faster on older computers, but blurrier")
	_choice("Anti-aliasing", "msaa", [[0, "Off"], [1, "2×"], [2, "4×"], [3, "8×"]])
	_toggle("Ambient occlusion (soft shadows in corners)", "ssao")
	_toggle("Shadows", "shadows")
