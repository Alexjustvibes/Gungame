extends Control
## Main menu. Works with mouse, keyboard or a PS5 controller
## (D-pad / left stick to move, ←/→ to change a choice, ✕ to press, ○ to go back).
## Left: play + match setup (map, rounds, bots), loadout, settings.
## Right: games found on your network, join by IP.

const PRACTICE_SCENE := "res://levels/test_range.tscn"
const PLAY_MAPS := ["yard", "sluice"]

var _list: VBoxContainer
var _searching: Label
var _status: Label
var _name_edit: LineEdit
var _ip_edit: LineEdit
var _host_btn: Button
var _map_desc: Label
var _main: Control
var _settings: SettingsPanel
var _loadout: LoadoutPanel
var _backdrop: ColorRect
var _return_focus: Control

var _known_hosts: Dictionary = {}
var _preview_vp: SubViewport
var _preview_cam: Camera3D
var _preview_map: GameMap
var _preview_map_id := ""
var _preview_fade: ColorRect
var _preview_tween: Tween
var _orbit_angle := 0.55


func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	theme = UiStyle.build_theme()

	var bg := ColorRect.new()
	bg.color = Color(0.075, 0.078, 0.07)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	var use_3d := DisplayServer.get_name() != "headless"
	if use_3d:
		_build_3d_backdrop()

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var page := VBoxContainer.new()
	page.add_theme_constant_override("separation", 14)
	center.add_child(page)
	_main = page

	var title := UiStyle.label("GUNGAME", 60, UiStyle.INK, HORIZONTAL_ALIGNMENT_CENTER)
	page.add_child(title)
	var sub := UiStyle.label("v%s   ·   2v2 on your home network" % Net.version(), 16, UiStyle.MUTED,
		HORIZONTAL_ALIGNMENT_CENTER)
	page.add_child(sub)

	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 24)
	page.add_child(cols)

	var card_style := UiStyle.panel_box(Color(0.055, 0.060, 0.054, 0.86), UiStyle.BORDER, 6, 1, 18, 16)
	var left_card := PanelContainer.new()
	left_card.add_theme_stylebox_override("panel", card_style)
	cols.add_child(left_card)
	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(540, 0)
	left.add_theme_constant_override("separation", 9)
	left_card.add_child(left)

	var right_card := PanelContainer.new()
	right_card.add_theme_stylebox_override("panel", card_style)
	cols.add_child(right_card)
	var right := VBoxContainer.new()
	right.custom_minimum_size = Vector2(490, 0)
	right.add_theme_constant_override("separation", 9)
	right_card.add_child(right)

	# --- left: you, play, match setup -------------------------------------------
	var name_row := HBoxContainer.new()
	name_row.add_theme_constant_override("separation", 12)
	var name_l := UiStyle.label("Your name", 17, UiStyle.MUTED)
	name_l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	name_row.add_child(name_l)
	_name_edit = LineEdit.new()
	_name_edit.text = Net.player_name
	_name_edit.max_length = 16
	_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_edit.add_theme_font_size_override("font_size", 18)
	_name_edit.text_changed.connect(func(t: String):
		Net.player_name = t.strip_edges() if t.strip_edges() != "" else "Player"
		Net.save_settings())
	name_row.add_child(_name_edit)
	left.add_child(name_row)

	_host_btn = MenuKit.button("Host LAN game", func(): Net.host())
	UiStyle.style_primary_button(_host_btn)
	left.add_child(_host_btn)
	left.add_child(MenuKit.button("Play vs bots (solo)", func(): Net.play_solo()))

	left.add_child(UiStyle.section_header("MATCH SETUP  (when you host or play solo)"))
	left.add_child(MenuKit.choice_row("Map", PLAY_MAPS.map(func(id): return [id, GameMap.map_info(id).get("name", id)]),
		func(): return Net.map_name if Net.map_name in PLAY_MAPS else "yard",
		func(v):
			Net.map_name = v
			Net.save_settings()
			_show_map_desc()
			_switch_preview_map(str(v))))
	_map_desc = UiStyle.label("", 14, UiStyle.MUTED)
	_map_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_map_desc.custom_minimum_size = Vector2(520, 0)
	left.add_child(_map_desc)
	_show_map_desc()
	left.add_child(MenuKit.choice_row("Rounds to win", [[3, "3"], [4, "4"], [5, "5"], [6, "6"]],
		func(): return Net.rounds_to_win,
		func(v):
			Net.rounds_to_win = v
			Net.save_settings()))
	left.add_child(MenuKit.choice_row("Bots", [[true, "Fill empty seats"], [false, "None (people only)"]],
		func(): return Net.fill_bots,
		func(v):
			Net.fill_bots = v
			Net.save_settings()))
	left.add_child(MenuKit.choice_row("Bot skill", [["easy", "Easy"], ["normal", "Normal"], ["hard", "Hard"]],
		func(): return Net.bot_level,
		func(v):
			Net.bot_level = v
			Net.save_settings()))

	var gear := HBoxContainer.new()
	gear.add_theme_constant_override("separation", 8)
	var lo_btn := MenuKit.button("Loadout", func(): _open(_loadout))
	lo_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gear.add_child(lo_btn)
	var set_btn := MenuKit.button("Settings", func(): _open(_settings))
	set_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gear.add_child(set_btn)
	left.add_child(gear)
	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", 8)
	var practice := MenuKit.button("Practice range (offline)", func(): get_tree().change_scene_to_file(PRACTICE_SCENE))
	practice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(practice)
	var quit := MenuKit.button("Quit", func(): get_tree().quit())
	quit.custom_minimum_size.x = 140
	bottom.add_child(quit)
	left.add_child(bottom)

	# --- right: network ----------------------------------------------------------
	right.add_child(UiStyle.section_header("GAMES ON YOUR NETWORK"))
	_list = VBoxContainer.new()
	_list.add_theme_constant_override("separation", 6)
	right.add_child(_list)
	_searching = UiStyle.label("Searching...", 16, UiStyle.MUTED)
	_searching.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	right.add_child(_searching)

	var ip_row := HBoxContainer.new()
	ip_row.add_theme_constant_override("separation", 8)
	_ip_edit = LineEdit.new()
	_ip_edit.placeholder_text = "or type the host's IP, e.g. 192.168.1.20"
	_ip_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ip_edit.add_theme_font_size_override("font_size", 16)
	_ip_edit.text_submitted.connect(_join_by_ip)
	ip_row.add_child(_ip_edit)
	var ip_btn := MenuKit.button("Join IP", func(): _join_by_ip(_ip_edit.text))
	ip_btn.custom_minimum_size = Vector2(120, 0)
	ip_row.add_child(ip_btn)
	right.add_child(ip_row)

	var ips := Net.local_ips()
	var here := UiStyle.label("This computer: %s" % (", ".join(ips) if ips.size() > 0 else "no network found"),
		14, UiStyle.MUTED)
	right.add_child(here)
	var initial_error := Net.last_error
	_status = UiStyle.label(initial_error, 16, UiStyle.CRIMSON)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	right.add_child(_status)
	Net.last_error = ""

	# --- bottom legend bar -------------------------------------------------------
	add_child(_build_legend_bar())

	# --- overlays ------------------------------------------------------------------
	_backdrop = ColorRect.new()
	_backdrop.color = Color(0, 0, 0, 0.62)
	_backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	_backdrop.visible = false
	add_child(_backdrop)
	var over := CenterContainer.new()
	over.set_anchors_preset(Control.PRESET_FULL_RECT)
	over.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(over)
	_settings = SettingsPanel.new()
	_settings.visible = false
	over.add_child(_settings)
	_settings.closed.connect(_overlay_closed)
	_loadout = LoadoutPanel.new()
	_loadout.visible = false
	over.add_child(_loadout)
	_loadout.closed.connect(_overlay_closed)

	UiStyle.bind_ui_audio(self)

	if use_3d:
		var start_map := Net.map_name if Net.map_name in PLAY_MAPS else "yard"
		_mount_preview_map(start_map)

	Net.hosts_changed.connect(_refresh_list)
	if not Net.start_discovery():
		_searching.text = "Can't search right now (another copy of the game on this computer is already searching). Use Join IP."
	_refresh_list()
	if initial_error != "":
		UiStyle.play_ui(self, &"error")
	_host_btn.grab_focus()


func _exit_tree() -> void:
	if Net.hosts_changed.is_connected(_refresh_list):
		Net.hosts_changed.disconnect(_refresh_list)
	Net.stop_discovery()


func _process(delta: float) -> void:
	if _preview_cam != null:
		_orbit_angle += delta * 0.055
		_update_preview_camera()


func _build_3d_backdrop() -> void:
	var svc := SubViewportContainer.new()
	svc.stretch = true
	svc.set_anchors_preset(Control.PRESET_FULL_RECT)
	svc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(svc)

	_preview_vp = SubViewport.new()
	_preview_vp.own_world_3d = true
	_preview_vp.handle_input_locally = false
	_preview_vp.physics_object_picking = false
	_preview_vp.audio_listener_enable_3d = false
	_preview_vp.audio_listener_enable_2d = false
	_preview_vp.msaa_3d = Viewport.MSAA_2X
	_preview_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	# Prevent Audio.bind_ui_tree(self) from watching 3D map nodes mounted inside.
	_preview_vp.set_meta("_audio_tree_watched", true)
	svc.add_child(_preview_vp)

	_preview_cam = Camera3D.new()
	_preview_cam.fov = 50.0
	_preview_cam.near = 0.2
	_preview_cam.far = 220.0
	_preview_cam.current = true
	_preview_vp.add_child(_preview_cam)
	_update_preview_camera()

	# Base atmospheric scrim + soft radial edge darkening for crisp UI legibility.
	var scrim := ColorRect.new()
	scrim.color = Color(0.05, 0.055, 0.05, 0.62)
	scrim.set_anchors_preset(Control.PRESET_FULL_RECT)
	scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(scrim)

	var grad := Gradient.new()
	grad.colors = PackedColorArray([
		Color(0.05, 0.055, 0.05, 0.12),
		Color(0.04, 0.045, 0.04, 0.52),
	])
	grad.offsets = PackedFloat32Array([0.25, 1.0])
	var vig_tex := GradientTexture2D.new()
	vig_tex.gradient = grad
	vig_tex.fill = GradientTexture2D.FILL_RADIAL
	vig_tex.fill_from = Vector2(0.5, 0.48)
	vig_tex.fill_to = Vector2(1.0, 0.5)
	vig_tex.width = 256
	vig_tex.height = 256
	var vig := TextureRect.new()
	vig.texture = vig_tex
	vig.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	vig.stretch_mode = TextureRect.STRETCH_SCALE
	vig.set_anchors_preset(Control.PRESET_FULL_RECT)
	vig.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(vig)

	_preview_fade = ColorRect.new()
	_preview_fade.color = Color(0.05, 0.055, 0.05, 0.0)
	_preview_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	_preview_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_preview_fade)


func _mount_preview_map(map_id: String) -> void:
	if _preview_vp == null:
		return
	var target := map_id if map_id in PLAY_MAPS else "yard"
	if _preview_map != null and is_instance_valid(_preview_map):
		_preview_vp.remove_child(_preview_map)
		_preview_map.queue_free()
		_preview_map = null
	_preview_map_id = target
	_preview_map = GameMap.create_map(target)
	_preview_vp.add_child(_preview_map)
	var settings := get_node_or_null("/root/Settings")
	if settings != null and settings.has_method(&"apply_graphics_to"):
		settings.call(&"apply_graphics_to", _preview_map)
	_update_preview_camera()


func _switch_preview_map(map_id: String) -> void:
	if _preview_vp == null:
		return
	var target := map_id if map_id in PLAY_MAPS else "yard"
	if target == _preview_map_id:
		return
	if _preview_tween != null and _preview_tween.is_valid():
		_preview_tween.kill()
	_preview_tween = create_tween()
	_preview_tween.tween_property(_preview_fade, "color:a", 0.90, 0.16)
	_preview_tween.tween_callback(func(): _mount_preview_map(target))
	_preview_tween.tween_property(_preview_fade, "color:a", 0.0, 0.36)


func _update_preview_camera() -> void:
	if _preview_cam == null:
		return
	var pos := Vector3(
		cos(_orbit_angle) * 21.0,
		10.6 + sin(_orbit_angle * 1.7) * 1.4,
		sin(_orbit_angle) * 19.0
	)
	var look_target := Vector3(
		sin(_orbit_angle * 0.8) * 3.0,
		2.0,
		cos(_orbit_angle * 0.65) * 3.0
	)
	_preview_cam.look_at_from_position(pos, look_target, Vector3.UP)


func _build_legend_bar() -> Control:
	var bar := PanelContainer.new()
	bar.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bar.anchor_top = 1.0
	bar.offset_top = -42.0
	bar.offset_bottom = 0.0
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_theme_stylebox_override("panel",
		UiStyle.panel_box(Color(0.05, 0.055, 0.05, 0.82), UiStyle.BORDER, 0, 0, 16, 8))
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 12)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_child(row)

	_add_legend_item(row, ["D-pad/Stick"], "Move")
	_add_legend_sep(row)
	_add_legend_item(row, ["←/→"], "Change")
	_add_legend_sep(row)
	_add_legend_item(row, ["✕", "Click"], "Select")
	_add_legend_sep(row)
	_add_legend_item(row, ["○", "Esc"], "Back")
	return bar


func _add_legend_item(parent: HBoxContainer, glyphs: Array, label_text: String) -> void:
	var item := HBoxContainer.new()
	item.add_theme_constant_override("separation", 5)
	item.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for i in glyphs.size():
		if i > 0:
			var slash := UiStyle.label("/", 12, UiStyle.DIM)
			slash.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			slash.mouse_filter = Control.MOUSE_FILTER_IGNORE
			item.add_child(slash)
		var g := InputGlyph.for_text(str(glyphs[i]), true)
		g.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		item.add_child(g)
	var lbl := UiStyle.label(label_text, 13, UiStyle.MUTED)
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	item.add_child(lbl)
	parent.add_child(item)


func _add_legend_sep(parent: HBoxContainer) -> void:
	var dot := UiStyle.label("·", 13, UiStyle.DIM)
	dot.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(dot)


func _show_map_desc() -> void:
	var info := GameMap.map_info(Net.map_name if Net.map_name in PLAY_MAPS else "yard")
	_map_desc.text = "%s. %s" % [info.get("subtitle", ""), info.get("description", "")]


func _join_by_ip(raw: String) -> void:
	var clean := raw.strip_edges()
	if clean.is_empty():
		_status.text = "Enter a host IP address."
		UiStyle.play_ui(self, &"error")
		return
	Net.join(clean)


func _open(panel: Control) -> void:
	_return_focus = get_viewport().gui_get_focus_owner()
	_main.visible = false
	_backdrop.visible = true
	UiStyle.play_ui(self, &"menu_open")
	panel.call("open")


func _overlay_closed() -> void:
	_backdrop.visible = false
	_main.visible = true
	UiStyle.play_ui(self, &"menu_close")
	if _return_focus and is_instance_valid(_return_focus):
		_return_focus.grab_focus()
	else:
		_host_btn.grab_focus()


func _refresh_list() -> void:
	var vp := get_viewport()
	var focused := vp.gui_get_focus_owner() if vp != null else null
	var had_list_focus := focused != null and _list.is_ancestor_of(focused)
	var focused_ip := str(focused.get_meta("host_ip", "")) if had_list_focus else ""

	for c in _list.get_children():
		_list.remove_child(c)
		c.queue_free()

	var hosts: Array = Net.found_hosts.values()
	hosts.sort_custom(func(a, b): return str(a.get("ip", "")) < str(b.get("ip", "")))
	_searching.visible = hosts.is_empty() and _searching.text.begins_with("Searching")

	var next_known: Dictionary = {}
	var found_new := false
	var restored_btn: Button = null
	var first_enabled: Button = null

	for h in hosts:
		var host_ip := str(h.get("ip", ""))
		var host_map := str(h.get("map", "yard"))
		next_known[host_ip] = true
		if not _known_hosts.has(host_ip):
			found_new = true

		var map_label := str(GameMap.map_info(host_map).get("name", "?"))
		var bots_label := ("Bots: %s" % str(h.get("bot_level", "normal"))) \
			if bool(h.get("fill_bots", true)) else "No bots"
		var label := "Join %s · %s · %d/%d · %s" % [
			str(h.get("name", "?")), map_label, int(h.get("players", 1)), int(h.get("max", Net.MAX_PLAYERS)), bots_label
		]
		var btn := MenuKit.button(label, func():
			Net.map_name = host_map
			Net.join(host_ip), 15)
		btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		btn.set_meta("host_ip", host_ip)
		btn.tooltip_text = "%s  ·  First to %d rounds" % [
			"this computer" if host_ip == "127.0.0.1" else host_ip,
			int(h.get("rounds_to_win", 4)),
		]
		if str(h.get("version", "")) != Net.version():
			btn.text = "%s · different version (%s): update to match" % [str(h.get("name", "?")), str(h.get("version", "?"))]
			btn.disabled = true
		elif int(h.get("players", 0)) >= int(h.get("max", Net.MAX_PLAYERS)):
			btn.text = "%s · %s · full" % [str(h.get("name", "?")), map_label]
			btn.disabled = true
		_list.add_child(btn)

		if not btn.disabled:
			if first_enabled == null:
				first_enabled = btn
			if had_list_focus and host_ip == focused_ip:
				restored_btn = btn

	_known_hosts = next_known
	UiStyle.bind_ui_audio(_list)

	if found_new:
		UiStyle.play_ui(self, &"host_found")

	if had_list_focus and _main.visible:
		if restored_btn != null:
			restored_btn.grab_focus()
		elif first_enabled != null:
			first_enabled.grab_focus()
		else:
			_host_btn.grab_focus()
	elif _main.visible and vp != null and vp.gui_get_focus_owner() == null:
		_host_btn.grab_focus()
