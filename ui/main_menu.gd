extends Control
## Main menu. Works with mouse, keyboard or a PS5 controller
## (D-pad / left stick to move, ✕ to press).
##   Host LAN game  -> starts a game others on the Wi-Fi can see
##   Games found    -> appear automatically while this screen is open
##   Join by IP     -> fallback if discovery is blocked
##   Practice range -> offline, with target dummies

const PRACTICE_SCENE := "res://levels/test_range.tscn"

var _list: VBoxContainer
var _searching: Label
var _status: Label
var _name_edit: LineEdit
var _ip_edit: LineEdit
var _host_btn: Button


func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	set_anchors_preset(Control.PRESET_FULL_RECT)

	var bg := ColorRect.new()
	bg.color = Color(0.09, 0.09, 0.08)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var col := VBoxContainer.new()
	col.custom_minimum_size = Vector2(520, 0)
	col.add_theme_constant_override("separation", 12)
	center.add_child(col)

	var title := _text("GUNGAME", 64, Color(0.86, 0.83, 0.74))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(title)
	var sub := _text("v%s   ·   2v2 on your home network" % Net.version(), 16, Color(0.6, 0.6, 0.55))
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(sub)
	col.add_child(_gap(10))

	var name_row := HBoxContainer.new()
	name_row.add_child(_text("Your name", 18, Color(0.75, 0.75, 0.7)))
	_name_edit = LineEdit.new()
	_name_edit.text = Net.player_name
	_name_edit.max_length = 16
	_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_edit.add_theme_font_size_override("font_size", 18)
	_name_edit.text_changed.connect(func(t: String):
		Net.player_name = t.strip_edges() if t.strip_edges() != "" else "Player"
		Net.save_settings())
	name_row.add_child(_name_edit)
	col.add_child(name_row)

	_host_btn = _button("Host LAN game", func(): Net.host())
	col.add_child(_host_btn)
	var bot_row := HBoxContainer.new()
	bot_row.add_theme_constant_override("separation", 8)
	var solo_btn := _button("Play vs bots (solo)", func(): Net.play_solo())
	solo_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bot_row.add_child(solo_btn)
	var lvl_btn := _button("", Callable())
	lvl_btn.custom_minimum_size = Vector2(190, 0)
	var show_lvl := func(): lvl_btn.text = "Bot skill: %s" % Net.bot_level.capitalize()
	show_lvl.call()
	lvl_btn.pressed.connect(func():
		var order := ["easy", "normal", "hard"]
		Net.bot_level = order[(order.find(Net.bot_level) + 1) % order.size()]
		Net.save_settings()
		show_lvl.call())
	bot_row.add_child(lvl_btn)
	col.add_child(bot_row)
	col.add_child(_button("Practice range (offline)", func(): get_tree().change_scene_to_file(PRACTICE_SCENE)))

	col.add_child(_gap(8))
	col.add_child(_text("Games on your network", 20, Color(0.86, 0.83, 0.74)))
	_list = VBoxContainer.new()
	_list.add_theme_constant_override("separation", 6)
	col.add_child(_list)
	_searching = _text("Searching...", 16, Color(0.6, 0.6, 0.55))
	col.add_child(_searching)

	var ip_row := HBoxContainer.new()
	_ip_edit = LineEdit.new()
	_ip_edit.placeholder_text = "or type the host's IP, e.g. 192.168.1.20"
	_ip_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ip_edit.add_theme_font_size_override("font_size", 16)
	ip_row.add_child(_ip_edit)
	var ip_btn := _button("Join IP", func():
		if _ip_edit.text.strip_edges() != "":
			Net.join(_ip_edit.text))
	ip_btn.custom_minimum_size = Vector2(120, 0)
	ip_row.add_child(ip_btn)
	col.add_child(ip_row)

	var ips := Net.local_ips()
	col.add_child(_text("This computer: %s" % (", ".join(ips) if ips.size() > 0 else "no network found"),
		14, Color(0.55, 0.55, 0.5)))
	_status = _text(Net.last_error, 16, Color(0.9, 0.4, 0.35))
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_status)
	Net.last_error = ""

	col.add_child(_gap(6))
	col.add_child(_button("Quit", func(): get_tree().quit()))

	Net.hosts_changed.connect(_refresh_list)
	if not Net.start_discovery():
		_searching.text = "Can't search right now (another copy of the game on this computer is already searching). Use Join IP."
	_refresh_list()
	_host_btn.grab_focus()


func _exit_tree() -> void:
	Net.stop_discovery()


func _refresh_list() -> void:
	for c in _list.get_children():
		c.queue_free()
	var hosts := Net.found_hosts.values()
	_searching.visible = hosts.is_empty() and _searching.text.begins_with("Searching")
	for h in hosts:
		var label := "Join  %s   (%s)   %d/%d" % [h.name, "this computer" if h.ip == "127.0.0.1" else h.ip, h.players, h.max]
		var btn := _button(label, func(): Net.join(h.ip))
		if h.version != Net.version():
			btn.text = "%s   different version (%s)" % [h.name, h.version]
			btn.disabled = true
		elif h.players >= h.max:
			btn.disabled = true
		_list.add_child(btn)


func _button(text: String, on_press: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 44)
	b.add_theme_font_size_override("font_size", 20)
	if on_press.is_valid():
		b.pressed.connect(on_press)
	return b


func _text(text: String, font_size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	return l


func _gap(h: float) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(0, h)
	return c
