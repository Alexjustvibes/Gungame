class_name UiStyle
extends RefCounted
## Shared visual theme, palette, StyleBox builders, formatting helpers, and
## safe autoload bridges for Gungame ("Industrial Dusk / High-Legibility Tactical").

# Core palette
const CHARCOAL := Color(0.071, 0.075, 0.067, 0.88)       # #121311 @ 88%
const CHARCOAL_SOLID := Color(0.071, 0.075, 0.067, 0.96) # #121311 @ 96%
const CHARCOAL_SOFT := Color(0.071, 0.075, 0.067, 0.72)
const SLATE := Color(0.106, 0.114, 0.102, 0.94)          # #1B1D1A
const SLATE_HOVER := Color(0.157, 0.169, 0.149, 0.98)
const SLATE_PRESSED := Color(0.086, 0.094, 0.082, 0.98)
const BORDER := Color(0.208, 0.220, 0.196, 1.0)          # #353832
const BORDER_BRIGHT := Color(0.365, 0.384, 0.345, 1.0)

const INK := Color(0.925, 0.906, 0.855, 1.0)             # #ECE7DA
const MUTED := Color(0.557, 0.549, 0.510, 1.0)           # #8E8C82
const DIM := Color(0.380, 0.376, 0.349, 1.0)

const ASH := Color(0.420, 0.545, 0.643, 1.0)             # #6B8BA4
const ASH_ACCENT := Color(0.502, 0.749, 0.910, 1.0)      # #80BFE8
const RUST := Color(0.722, 0.400, 0.263, 1.0)            # #B86643
const RUST_ACCENT := Color(0.949, 0.451, 0.149, 1.0)     # #F27326

const AMBER := Color(0.898, 0.663, 0.231, 1.0)           # #E5A93B
const CRIMSON := Color(0.851, 0.259, 0.220, 1.0)         # #D94238
const SAGE := Color(0.435, 0.710, 0.471, 1.0)            # #6FB578

static var _cached_theme: Theme = null


static func team_color(team: int, accent := false) -> Color:
	if team == 0:
		return ASH_ACCENT if accent else ASH
	if team == 1:
		return RUST_ACCENT if accent else RUST
	return INK if accent else MUTED


static func panel_box(bg := CHARCOAL, border := BORDER, radius := 4, border_w := 1,
		pad_x := 14, pad_y := 10) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_w)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = pad_x
	sb.content_margin_right = pad_x
	sb.content_margin_top = pad_y
	sb.content_margin_bottom = pad_y
	return sb


static func accent_panel_box(accent: Color, bg := CHARCOAL, pad_x := 14, pad_y := 10,
		left_w := 3) -> StyleBoxFlat:
	var sb := panel_box(bg, BORDER, 4, 1, pad_x, pad_y)
	sb.border_width_left = left_w
	sb.border_color = accent
	return sb


static func button_box(bg: Color, border: Color, border_w := 1, left_w := 0,
		radius := 3, pad_x := 14, pad_y := 8) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_w)
	if left_w > 0:
		sb.border_width_left = left_w
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = pad_x
	sb.content_margin_right = pad_x
	sb.content_margin_top = pad_y
	sb.content_margin_bottom = pad_y
	return sb


static func focus_box(accent := AMBER, radius := 3) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(accent.r, accent.g, accent.b, 0.14)
	sb.border_color = accent
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(radius)
	sb.expand_margin_left = 2.0
	sb.expand_margin_right = 2.0
	sb.expand_margin_top = 2.0
	sb.expand_margin_bottom = 2.0
	return sb


static func build_theme() -> Theme:
	if _cached_theme != null:
		return _cached_theme
	var t := Theme.new()
	t.default_font_size = 15

	# Panel / PanelContainer
	var panel_sb := panel_box(CHARCOAL, BORDER, 4, 1, 14, 12)
	t.set_stylebox("panel", "PanelContainer", panel_sb)
	t.set_stylebox("panel", "Panel", panel_sb)

	# Button
	var btn_normal := button_box(SLATE, BORDER, 1, 0, 3, 14, 8)
	var btn_hover := button_box(SLATE_HOVER, BORDER_BRIGHT, 1, 3, 3, 14, 8)
	var btn_pressed := button_box(SLATE_PRESSED, AMBER, 1, 3, 3, 14, 8)
	var btn_disabled := button_box(Color(0.09, 0.095, 0.085, 0.6), Color(0.18, 0.19, 0.17, 0.6), 1, 0, 3, 14, 8)
	var btn_focus := focus_box(AMBER, 3)

	for cls in ["Button", "OptionButton", "CheckButton", "CheckBox"]:
		t.set_stylebox("normal", cls, btn_normal)
		t.set_stylebox("hover", cls, btn_hover)
		t.set_stylebox("pressed", cls, btn_pressed)
		t.set_stylebox("disabled", cls, btn_disabled)
		t.set_stylebox("focus", cls, btn_focus)
		t.set_color("font_color", cls, INK)
		t.set_color("font_hover_color", cls, Color.WHITE)
		t.set_color("font_pressed_color", cls, AMBER)
		t.set_color("font_focus_color", cls, Color.WHITE)
		t.set_color("font_disabled_color", cls, DIM)

	# LineEdit
	var le_normal := button_box(Color(0.082, 0.088, 0.078, 0.96), BORDER, 1, 0, 3, 10, 7)
	var le_focus := button_box(Color(0.10, 0.108, 0.095, 0.98), AMBER, 2, 0, 3, 10, 7)
	t.set_stylebox("normal", "LineEdit", le_normal)
	t.set_stylebox("focus", "LineEdit", le_focus)
	t.set_stylebox("read_only", "LineEdit", btn_disabled)
	t.set_color("font_color", "LineEdit", INK)
	t.set_color("font_placeholder_color", "LineEdit", MUTED)
	t.set_color("caret_color", "LineEdit", AMBER)
	t.set_color("selection_color", "LineEdit", Color(AMBER.r, AMBER.g, AMBER.b, 0.32))

	# HSlider
	var slider_bg := StyleBoxFlat.new()
	slider_bg.bg_color = Color(0.18, 0.19, 0.17, 1.0)
	slider_bg.set_corner_radius_all(3)
	slider_bg.content_margin_top = 4
	slider_bg.content_margin_bottom = 4
	var slider_fill := StyleBoxFlat.new()
	slider_fill.bg_color = AMBER
	slider_fill.set_corner_radius_all(3)
	var slider_hi := StyleBoxFlat.new()
	slider_hi.bg_color = Color(0.96, 0.76, 0.34, 1.0)
	slider_hi.set_corner_radius_all(3)
	t.set_stylebox("slider", "HSlider", slider_bg)
	t.set_stylebox("grabber_area", "HSlider", slider_fill)
	t.set_stylebox("grabber_area_highlight", "HSlider", slider_hi)

	# PopupMenu (used by OptionButton)
	var pop_panel := panel_box(CHARCOAL_SOLID, BORDER_BRIGHT, 4, 1, 6, 6)
	var pop_hover := button_box(Color(AMBER.r, AMBER.g, AMBER.b, 0.22), AMBER, 1, 0, 2, 8, 5)
	t.set_stylebox("panel", "PopupMenu", pop_panel)
	t.set_stylebox("hover", "PopupMenu", pop_hover)
	t.set_color("font_color", "PopupMenu", INK)
	t.set_color("font_hover_color", "PopupMenu", Color.WHITE)

	# Label
	t.set_color("font_color", "Label", INK)
	t.set_color("font_shadow_color", "Label", Color(0.0, 0.0, 0.0, 0.72))

	_cached_theme = t
	return t


static func style_primary_button(b: Button, accent := AMBER) -> void:
	var dark_bg := Color(accent.r * 0.22, accent.g * 0.22, accent.b * 0.22, 0.94)
	var hover_bg := Color(accent.r * 0.34, accent.g * 0.34, accent.b * 0.34, 0.98)
	var press_bg := Color(accent.r * 0.18, accent.g * 0.18, accent.b * 0.18, 0.98)
	b.add_theme_stylebox_override("normal", button_box(dark_bg, accent, 1, 4, 3, 16, 10))
	b.add_theme_stylebox_override("hover", button_box(hover_bg, accent.lightened(0.2), 1, 4, 3, 16, 10))
	b.add_theme_stylebox_override("pressed", button_box(press_bg, accent, 2, 4, 3, 16, 10))
	b.add_theme_stylebox_override("focus", focus_box(accent.lightened(0.15), 3))
	b.add_theme_color_override("font_color", INK)
	b.add_theme_color_override("font_hover_color", Color.WHITE)


static func style_danger_button(b: Button) -> void:
	var normal_bg := Color(0.20, 0.09, 0.085, 0.92)
	var hover_bg := Color(0.32, 0.12, 0.11, 0.98)
	b.add_theme_stylebox_override("normal", button_box(normal_bg, Color(CRIMSON.r, CRIMSON.g, CRIMSON.b, 0.75), 1, 3, 3, 14, 9))
	b.add_theme_stylebox_override("hover", button_box(hover_bg, CRIMSON, 1, 3, 3, 14, 9))
	b.add_theme_stylebox_override("pressed", button_box(Color(0.16, 0.06, 0.06, 0.98), CRIMSON, 2, 3, 3, 14, 9))
	b.add_theme_stylebox_override("focus", focus_box(CRIMSON, 3))
	b.add_theme_color_override("font_color", Color(0.98, 0.80, 0.78))
	b.add_theme_color_override("font_hover_color", Color.WHITE)


static func style_tab_button(b: Button, active: bool, accent := AMBER) -> void:
	if active:
		var sb := button_box(Color(accent.r * 0.22, accent.g * 0.22, accent.b * 0.22, 0.95), accent, 1, 0, 3, 14, 8)
		sb.border_width_bottom = 3
		b.add_theme_stylebox_override("normal", sb)
		b.add_theme_stylebox_override("hover", sb)
		b.add_theme_color_override("font_color", Color.WHITE)
	else:
		b.remove_theme_stylebox_override("normal")
		b.remove_theme_stylebox_override("hover")
		b.add_theme_color_override("font_color", MUTED)


static func label(text: String, font_size := 15, color := INK,
		align := HORIZONTAL_ALIGNMENT_LEFT) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = align
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.75))
	l.add_theme_constant_override("shadow_offset_x", 1)
	l.add_theme_constant_override("shadow_offset_y", 1)
	return l


static func section_header(text: String, accent := AMBER) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var pip := ColorRect.new()
	pip.color = accent
	pip.custom_minimum_size = Vector2(3, 14)
	pip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	pip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(pip)
	var lbl := label(text.to_upper(), 12, MUTED)
	row.add_child(lbl)
	var rule := ColorRect.new()
	rule.color = Color(BORDER.r, BORDER.g, BORDER.b, 0.75)
	rule.custom_minimum_size = Vector2(0, 1)
	rule.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rule.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(rule)
	return row


static func divider(color := BORDER) -> ColorRect:
	var r := ColorRect.new()
	r.color = color
	r.custom_minimum_size = Vector2(0, 1)
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r


static func format_clock(secs: float) -> String:
	var clamped := maxi(0, int(ceil(secs)))
	var mins := clamped / 60
	var rem := clamped % 60
	return "%02d:%02d" % [mins, rem]


static func format_int(val: int, min_digits := 1) -> String:
	if min_digits <= 1:
		return str(val)
	return ("%0" + str(min_digits) + "d") % val


# --- Safe autoload bridges ----------------------------------------------------

static func _root_node(context: Node, node_name: String) -> Node:
	if context != null and context.is_inside_tree():
		return context.get_tree().root.get_node_or_null(node_name)
	var loop := Engine.get_main_loop()
	if loop is SceneTree:
		return (loop as SceneTree).root.get_node_or_null(node_name)
	return null


static func setting(context: Node, prop: String, fallback: Variant) -> Variant:
	var s := _root_node(context, "Settings")
	if s != null and prop in s:
		return s.get(prop)
	return fallback


static func bind_ui_audio(root: Node) -> void:
	if root == null:
		return
	var audio := _root_node(root, "Audio")
	if audio != null and audio.has_method(&"bind_ui_tree"):
		audio.call(&"bind_ui_tree", root)


static func play_ui(context: Node, kind: StringName) -> void:
	var audio := _root_node(context, "Audio")
	if audio != null and audio.has_method(&"play_ui"):
		audio.call(&"play_ui", kind)


static func play_match_cue(context: Node, kind: StringName) -> void:
	var audio := _root_node(context, "Audio")
	if audio != null and audio.has_method(&"play_match_cue"):
		audio.call(&"play_match_cue", kind)


static func play_hitmarker(context: Node, is_head: bool, killed: bool) -> void:
	var audio := _root_node(context, "Audio")
	if audio != null and audio.has_method(&"play_hitmarker"):
		audio.call(&"play_hitmarker", is_head, killed)
		return
	var fx := _root_node(context, "Fx")
	if fx != null and fx.has_method(&"play_hitmarker"):
		fx.call(&"play_hitmarker")
