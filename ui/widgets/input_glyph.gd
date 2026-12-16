class_name InputGlyph
extends Control
## Procedural keycap & controller glyph badge driven by Controls.prompt(action).
## Renders crisp KBM keycaps, PlayStation face/shoulder buttons, and Xbox prompts.

var action: String = ""
var custom_text: String = ""
var compact: bool = false
var highlight: bool = false
var accent_color: Color = UiStyle.AMBER

var _display_text := ""
var _kind := "key"  # "key" | "ps_face" | "xbox_face" | "shoulder" | "mouse"
var _face_tint := UiStyle.INK


static func for_action(act: String, is_compact := false, accent := UiStyle.AMBER) -> InputGlyph:
	var g := InputGlyph.new()
	g.action = act
	g.compact = is_compact
	g.accent_color = accent
	return g


static func for_text(text: String, is_compact := false, accent := UiStyle.AMBER) -> InputGlyph:
	var g := InputGlyph.new()
	g.custom_text = text
	g.compact = is_compact
	g.accent_color = accent
	return g


static func badge_row(act: String, label_text: String, is_compact := true,
		text_color := UiStyle.INK) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6 if is_compact else 8)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var g := for_action(act, is_compact)
	g.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(g)
	var lbl := UiStyle.label(label_text, 12 if is_compact else 14, text_color)
	lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(lbl)
	return row


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ctrl := get_node_or_null("/root/Controls")
	if ctrl != null and ctrl.has_signal("device_changed"):
		ctrl.connect("device_changed", _on_input_changed)
	var settings := get_node_or_null("/root/Settings")
	if settings != null and settings.has_signal("changed"):
		settings.connect("changed", _on_settings_changed)
	refresh()


func _exit_tree() -> void:
	var ctrl := get_node_or_null("/root/Controls")
	if ctrl != null and ctrl.has_signal("device_changed") and ctrl.is_connected("device_changed", _on_input_changed):
		ctrl.disconnect("device_changed", _on_input_changed)
	var settings := get_node_or_null("/root/Settings")
	if settings != null and settings.has_signal("changed") and settings.is_connected("changed", _on_settings_changed):
		settings.disconnect("changed", _on_settings_changed)


func set_action(act: String) -> void:
	action = act
	custom_text = ""
	refresh()


func set_highlight(on: bool, col := UiStyle.AMBER) -> void:
	if highlight == on and accent_color == col:
		return
	highlight = on
	accent_color = col
	queue_redraw()


func _on_input_changed(_is_pad: bool) -> void:
	refresh()


func _on_settings_changed() -> void:
	refresh()


func refresh() -> void:
	var raw := custom_text
	if raw.is_empty() and not action.is_empty():
		var ctrl := get_node_or_null("/root/Controls")
		if ctrl != null and ctrl.has_method(&"prompt"):
			raw = str(ctrl.call(&"prompt", action))
		else:
			raw = action.to_upper()
	_display_text = _shorten(raw)
	_classify(_display_text)
	_update_min_size()
	queue_redraw()


func _shorten(raw: String) -> String:
	var s := raw.strip_edges()
	s = s.replace(" (hold)", "")
	s = s.replace("D-pad ", "D-")
	return s


func _classify(txt: String) -> void:
	_kind = "key"
	_face_tint = UiStyle.INK
	if txt in ["✕", "○", "□", "△"]:
		_kind = "ps_face"
		match txt:
			"✕": _face_tint = UiStyle.ASH_ACCENT
			"○": _face_tint = Color(0.92, 0.44, 0.40)
			"□": _face_tint = Color(0.86, 0.56, 0.74)
			"△": _face_tint = UiStyle.SAGE
		return

	var style := str(UiStyle.setting(self, "prompt_style", "auto"))
	var ctrl := get_node_or_null("/root/Controls")
	var is_xbox := style == "xbox"
	var is_pad := style in ["ps", "xbox"] or (style == "auto" and ctrl != null and bool(ctrl.get("using_gamepad")))
	if is_xbox and txt in ["A", "B", "X", "Y"]:
		_kind = "xbox_face"
		match txt:
			"A": _face_tint = UiStyle.SAGE
			"B": _face_tint = UiStyle.CRIMSON
			"X": _face_tint = UiStyle.ASH_ACCENT
			"Y": _face_tint = UiStyle.AMBER
		return

	if txt in ["LMB", "RMB", "MMB", "Wheel", "Z / MMB"]:
		_kind = "mouse"
		return

	if is_pad or txt in ["L1", "R1", "L2", "R2", "LB", "RB", "LT", "RT", "L3", "R3", "LS", "RS",
			"Options", "Menu", "Touchpad", "View", "L-stick", "R-stick"] or txt.begins_with("D-"):
		_kind = "shoulder"


func _update_min_size() -> void:
	var h := 20.0 if compact else 24.0
	if _kind == "ps_face" or _kind == "xbox_face":
		custom_minimum_size = Vector2(h, h)
		return
	var font := get_theme_default_font()
	var fs := 11 if compact else 12
	var tw := font.get_string_size(_display_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x if font else float(_display_text.length() * 8)
	var pad := 12.0 if compact else 16.0
	var extra := 10.0 if _kind == "mouse" else 0.0
	custom_minimum_size = Vector2(maxf(h, ceil(tw + pad + extra)), h)


func _draw() -> void:
	if _display_text.is_empty():
		return
	var font := get_theme_default_font()
	var fs := 11 if compact else 12
	var rect := Rect2(Vector2.ZERO, size)
	var border_col := accent_color if highlight else UiStyle.BORDER_BRIGHT
	var bg_col := Color(0.11, 0.12, 0.105, 0.96) if not highlight else Color(accent_color.r * 0.22, accent_color.g * 0.22, accent_color.b * 0.22, 0.96)

	if _kind == "ps_face" or _kind == "xbox_face":
		var c := size * 0.5
		var r := minf(size.x, size.y) * 0.5 - 1.0
		draw_circle(c, r, bg_col)
		draw_arc(c, r, 0.0, TAU, 24, accent_color if highlight else _face_tint, 1.6, true)
		_draw_centered_text(font, fs, _display_text, c, _face_tint if not highlight else Color.WHITE)
		return

	if _kind == "shoulder":
		var sb := StyleBoxFlat.new()
		sb.bg_color = bg_col
		sb.border_color = border_col
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(int(size.y * 0.45))
		draw_style_box(sb, rect)
		_draw_centered_text(font, fs, _display_text, size * 0.5, Color.WHITE if highlight else UiStyle.INK)
		return

	# Keycap / Mouse pill with subtle bottom bevel
	var cap := StyleBoxFlat.new()
	cap.bg_color = bg_col
	cap.border_color = border_col
	cap.border_width_left = 1
	cap.border_width_right = 1
	cap.border_width_top = 1
	cap.border_width_bottom = 2
	cap.set_corner_radius_all(3)
	draw_style_box(cap, rect)

	if _kind == "mouse":
		# Tiny mouse icon on left edge
		var mx := 6.0
		var my := size.y * 0.5
		var mr := Rect2(mx - 2.5, my - 5.0, 5.0, 10.0)
		draw_rect(mr, UiStyle.MUTED, false, 1.0)
		draw_line(Vector2(mx, my - 4.0), Vector2(mx, my - 1.0), accent_color if highlight else UiStyle.AMBER, 1.2)
		var text_center := Vector2(size.x * 0.5 + 4.5, size.y * 0.5)
		_draw_centered_text(font, fs, _display_text, text_center, Color.WHITE if highlight else UiStyle.INK)
	else:
		_draw_centered_text(font, fs, _display_text, size * 0.5 - Vector2(0, 0.5),
			Color.WHITE if highlight else UiStyle.INK)


func _draw_centered_text(font: Font, fs: int, txt: String, center: Vector2, col: Color) -> void:
	if font == null:
		return
	var sz := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	var ascent := font.get_ascent(fs)
	var pos := Vector2(center.x - sz.x * 0.5, center.y + ascent * 0.36)
	draw_string(font, pos, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
