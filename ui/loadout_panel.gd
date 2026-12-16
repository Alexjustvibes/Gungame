class_name LoadoutPanel
extends PanelContainer
## Pick your primary, sidearm and throwable. Saved to Settings; in a game it is
## applied immediately in the lobby or practice range and used from the next spawn.

signal closed

const TACTICALS := [
	["smoke", "Smoke canister", "Hold to aim, release to throw. A 6 m cloud that blocks sight for about 9 s: cover a revive or a crossing."],
	["frag", "Frag grenade", "Hold to aim, release to throw. Bursts about 2 s later, deadly within 5.5 m: flush someone out of cover."],
]

const STAT_ROWS := [
	["damage", "Damage"],
	["fire_rate", "Fire Rate"],
	["range", "Range"],
	["stability", "Stability"],
]

var _info: Label
var _note: Label
var _primary_card: Dictionary = {}
var _secondary_card: Dictionary = {}
var _tactical_title: Label
var _tactical_desc: Label


func _ready() -> void:
	add_theme_stylebox_override("panel", UiStyle.panel_box(UiStyle.CHARCOAL_SOLID, UiStyle.BORDER, 6, 1, 18, 14))
	custom_minimum_size = Vector2(760, 0)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	add_child(col)
	col.add_child(UiStyle.section_header("LOADOUT"))

	col.add_child(MenuKit.choice_row("Primary", _weapon_options(WeaponData.primaries()),
		func(): return Settings.loadout_primary, func(v): _pick("loadout_primary", v)))
	col.add_child(MenuKit.choice_row("Sidearm", _weapon_options(WeaponData.secondaries()),
		func(): return Settings.loadout_secondary, func(v): _pick("loadout_secondary", v)))
	col.add_child(MenuKit.choice_row("Throwable", TACTICALS.map(func(t): return [t[0], t[1]]),
		func(): return Settings.loadout_tactical, func(v): _pick("loadout_tactical", v)))

	col.add_child(UiStyle.divider())

	var cards := HBoxContainer.new()
	cards.add_theme_constant_override("separation", 10)
	col.add_child(cards)
	_primary_card = _build_weapon_card("PRIMARY", UiStyle.AMBER)
	cards.add_child(_primary_card.panel)
	_secondary_card = _build_weapon_card("SIDEARM", UiStyle.ASH_ACCENT)
	cards.add_child(_secondary_card.panel)

	var tact_panel := PanelContainer.new()
	tact_panel.add_theme_stylebox_override("panel", UiStyle.panel_box(UiStyle.SLATE, UiStyle.BORDER, 4, 1, 12, 8))
	var tact_col := VBoxContainer.new()
	tact_col.add_theme_constant_override("separation", 2)
	tact_panel.add_child(tact_col)
	_tactical_title = UiStyle.label("", 13, UiStyle.AMBER)
	tact_col.add_child(_tactical_title)
	_tactical_desc = UiStyle.label("", 13, UiStyle.INK)
	_tactical_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tact_col.add_child(_tactical_desc)
	col.add_child(tact_panel)

	# Keep _info reference for compatibility (hidden summary mirror).
	_info = UiStyle.label("", 13, UiStyle.MUTED)
	_info.visible = false
	col.add_child(_info)

	_note = UiStyle.label("", 13, UiStyle.MUTED)
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_note)

	var back := MenuKit.button("Done", close, 16)
	UiStyle.style_primary_button(back)
	col.add_child(back)

	_refresh()
	UiStyle.bind_ui_audio(self)


func open(in_game := false) -> void:
	visible = true
	if in_game:
		var in_practice := get_tree().get_first_node_in_group("match") == null
		_note.text = ("Changes apply immediately on the practice range."
			if in_practice else "Changes apply immediately while in the lobby and carry into the match.")
	else:
		_note.text = "Used in every game you host or join."
	for b in find_children("*", "Button", true, false):
		if b is MenuKit.CycleButton:
			(b as MenuKit.CycleButton).refresh()
	_refresh()
	await get_tree().process_frame
	if not is_inside_tree() or not visible:
		return
	var first := find_children("*", "Button", true, false)
	if not first.is_empty():
		(first[0] as Control).grab_focus()


func close() -> void:
	Settings.save()
	visible = false
	closed.emit()


func _unhandled_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()


func _pick(prop: String, v: Variant) -> void:
	Settings.set(prop, v)
	Settings.apply_all()
	Settings.save()
	_refresh()


static func _weapon_options(list: Array[WeaponData]) -> Array:
	var out := []
	for w in list:
		out.append([str(w.id), w.display_name])
	return out


static func describe(w: WeaponData) -> String:
	var mode := "semi-auto"
	match w.fire_mode:
		WeaponData.FireMode.AUTO: mode = "full-auto"
		WeaponData.FireMode.BURST: mode = "%d-round burst" % w.burst_count
	if w.pellets > 1:
		mode = "pump, %d pellets" % w.pellets
	var per_shot := w.damage * maxi(w.pellets, 1)
	return "%s  ·  %s  ·  %d dmg/shot  ·  %d rounds  ·  %d spare  ·  %.0f shots/min  ·  full damage to %d m" % [
		w.display_name, mode, roundi(per_shot), w.mag_size, w.start_reserve,
		60.0 / maxf(w.fire_interval, 0.01), roundi(w.falloff_start)]


func _build_weapon_card(slot_tag: String, accent: Color) -> Dictionary:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", UiStyle.accent_panel_box(accent, UiStyle.SLATE, 12, 10, 3))
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 5)
	panel.add_child(col)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 6)
	var tag := UiStyle.label(slot_tag, 11, accent)
	tag.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	head.add_child(tag)
	var title := UiStyle.label("", 15, UiStyle.INK)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	col.add_child(head)

	var spec := UiStyle.label("", 12, UiStyle.MUTED)
	spec.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	spec.custom_minimum_size = Vector2(0, 30)
	col.add_child(spec)

	var bars := {}
	for row_def in STAT_ROWS:
		var key: String = row_def[0]
		var label_text: String = row_def[1]
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var lbl := UiStyle.label(label_text, 12, UiStyle.MUTED)
		lbl.custom_minimum_size = Vector2(64, 0)
		lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		row.add_child(lbl)

		var track := Control.new()
		track.custom_minimum_size = Vector2(0, 8)
		track.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		track.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		track.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var bg := ColorRect.new()
		bg.color = Color(0.18, 0.19, 0.17, 1.0)
		bg.set_anchors_preset(Control.PRESET_FULL_RECT)
		bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		track.add_child(bg)
		var fill := ColorRect.new()
		fill.color = accent
		fill.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		fill.anchor_right = 0.5
		fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
		track.add_child(fill)
		row.add_child(track)

		var val_lbl := UiStyle.label("", 12, UiStyle.INK, HORIZONTAL_ALIGNMENT_RIGHT)
		val_lbl.custom_minimum_size = Vector2(46, 0)
		val_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		row.add_child(val_lbl)

		col.add_child(row)
		bars[key] = {"fill": fill, "value": val_lbl}

	return {"panel": panel, "title": title, "spec": spec, "bars": bars}


static func _weapon_stats(w: WeaponData) -> Dictionary:
	var per_shot := w.damage * maxi(w.pellets, 1)
	var rpm := 60.0 / maxf(w.fire_interval, 0.01)
	var eff_range := w.falloff_start + w.falloff_end * 0.5
	var kick := w.recoil_pitch_deg + w.recoil_yaw_deg * 0.7 + w.bloom_per_shot_deg * 2.0 + w.aim_spread_deg * 1.5
	var stability := clampf(1.0 - (kick - 0.8) / 6.2, 0.12, 0.96)
	return {
		"damage": [clampf(per_shot / 90.0, 0.08, 1.0), "%d" % roundi(per_shot)],
		"fire_rate": [clampf(pow(rpm / 560.0, 0.55), 0.10, 1.0), "%.0f/m" % rpm],
		"range": [clampf(eff_range / 98.0, 0.10, 1.0), "%d m" % roundi(w.falloff_start)],
		"stability": [stability, "%d%%" % roundi(stability * 100.0)],
	}


func _update_weapon_card(card: Dictionary, w: WeaponData) -> void:
	if card.is_empty() or w == null:
		return
	(card.title as Label).text = w.display_name
	var mode := "Semi-auto"
	match w.fire_mode:
		WeaponData.FireMode.AUTO: mode = "Full-auto"
		WeaponData.FireMode.BURST: mode = "%d-rd burst" % w.burst_count
	if w.pellets > 1:
		mode = "Pump (%d pellets)" % w.pellets
	(card.spec as Label).text = "%s · %d mag / %d spare · %.1fs reload" % [
		mode, w.mag_size, w.start_reserve, w.reload_time]
	var stats := _weapon_stats(w)
	var bars: Dictionary = card.bars
	for key in stats:
		var bar: Dictionary = bars[key]
		var entry: Array = stats[key]
		(bar.fill as ColorRect).anchor_right = float(entry[0])
		(bar.value as Label).text = str(entry[1])


func _refresh() -> void:
	if _info == null:
		return
	var p := WeaponData.by_id(StringName(Settings.loadout_primary))
	var s := WeaponData.by_id(StringName(Settings.loadout_secondary))
	_update_weapon_card(_primary_card, p)
	_update_weapon_card(_secondary_card, s)

	var t := "Smoke canister"
	var t_desc := ""
	for row in TACTICALS:
		if row[0] == Settings.loadout_tactical:
			t = row[1]
			t_desc = row[2]
	_tactical_title.text = "THROWABLE  ·  %s" % t.to_upper()
	_tactical_desc.text = t_desc
	_info.text = "%s\n%s\n%s: %s" % [describe(p) if p else "?", describe(s) if s else "?", t, t_desc]
