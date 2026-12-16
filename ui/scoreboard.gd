class_name Scoreboard
extends PanelContainer
## Hold Tab / touchpad (or shown automatically at Match Over): both teams with
## each player's match stats, map/round/end-reason subtitle, and Match MVP banner.
## Stats come from the host (Match.stats, sent to everyone with the match state).

const COLUMNS := [["kills", "Kills"], ["downs", "Downs"], ["finishes", "Finishes"],
	["revives", "Revives"], ["deaths", "Deaths"], ["damage", "Damage"]]

const REASON_LABELS := {
	"elimination": "ELIMINATION",
	"timeout": "TIME EXPIRED",
	"forfeit": "FORFEIT",
	"draw": "DRAW",
}

var _title: Label
var _subtitle: Label
var _grids: Array[GridContainer] = []
var _headers: Array[Label] = []
var _header_pips: Array[ColorRect] = []
var _mvp_panel: PanelContainer
var _mvp_name: Label
var _mvp_accolade: Label
var _mvp_stats: Label
var _mvp_pip: ColorRect


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_stylebox_override("panel",
		UiStyle.panel_box(UiStyle.CHARCOAL_SOLID, UiStyle.BORDER_BRIGHT, 6, 1, 22, 18))
	custom_minimum_size = Vector2(780, 0)

	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_theme_constant_override("separation", 10)
	add_child(col)

	var title_box := VBoxContainer.new()
	title_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_box.add_theme_constant_override("separation", 2)
	col.add_child(title_box)

	_title = UiStyle.label("", 24, UiStyle.INK, HORIZONTAL_ALIGNMENT_CENTER)
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_box.add_child(_title)

	_subtitle = UiStyle.label("", 13, UiStyle.MUTED, HORIZONTAL_ALIGNMENT_CENTER)
	_subtitle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_box.add_child(_subtitle)

	col.add_child(UiStyle.divider(UiStyle.BORDER_BRIGHT))

	for t in 2:
		var h_row := HBoxContainer.new()
		h_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		h_row.add_theme_constant_override("separation", 8)
		col.add_child(h_row)

		var pip := ColorRect.new()
		pip.color = UiStyle.team_color(t, true)
		pip.custom_minimum_size = Vector2(4, 18)
		pip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		pip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		h_row.add_child(pip)
		_header_pips.append(pip)

		var h := UiStyle.label(Match.TEAM_NAMES[t], 18, UiStyle.team_color(t, true))
		h.mouse_filter = Control.MOUSE_FILTER_IGNORE
		h_row.add_child(h)
		_headers.append(h)

		var g := GridContainer.new()
		g.mouse_filter = Control.MOUSE_FILTER_IGNORE
		g.columns = COLUMNS.size() + 1
		g.add_theme_constant_override("h_separation", 18)
		g.add_theme_constant_override("v_separation", 5)
		col.add_child(g)
		_grids.append(g)

		if t == 0:
			col.add_child(UiStyle.divider())

	_mvp_panel = PanelContainer.new()
	_mvp_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mvp_panel.visible = false
	_mvp_panel.add_theme_stylebox_override("panel",
		UiStyle.accent_panel_box(UiStyle.AMBER, Color(0.115, 0.105, 0.075, 0.94), 16, 10, 4))
	col.add_child(_mvp_panel)

	var mvp_row := HBoxContainer.new()
	mvp_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mvp_row.add_theme_constant_override("separation", 14)
	_mvp_panel.add_child(mvp_row)

	var mvp_left := HBoxContainer.new()
	mvp_left.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mvp_left.add_theme_constant_override("separation", 8)
	mvp_left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mvp_row.add_child(mvp_left)

	var mvp_tag := UiStyle.label("MATCH MVP", 12, UiStyle.AMBER)
	mvp_tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mvp_tag.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mvp_left.add_child(mvp_tag)

	_mvp_pip = ColorRect.new()
	_mvp_pip.color = UiStyle.AMBER
	_mvp_pip.custom_minimum_size = Vector2(3, 16)
	_mvp_pip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_mvp_pip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mvp_left.add_child(_mvp_pip)

	_mvp_name = UiStyle.label("", 18, UiStyle.INK)
	_mvp_name.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mvp_name.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mvp_left.add_child(_mvp_name)

	_mvp_accolade = UiStyle.label("", 12, UiStyle.AMBER)
	_mvp_accolade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mvp_accolade.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mvp_left.add_child(_mvp_accolade)

	_mvp_stats = UiStyle.label("", 13, UiStyle.INK, HORIZONTAL_ALIGNMENT_RIGHT)
	_mvp_stats.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mvp_stats.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mvp_row.add_child(_mvp_stats)


func refresh(m: Match, me: Player) -> void:
	if m == null:
		return
	_title.text = "%s  %d  —  %d  %s      FIRST TO %d" % [
		Match.TEAM_NAMES[0], m.score[0], m.score[1], Match.TEAM_NAMES[1], m.rounds_to_win
	]
	_subtitle.text = _build_subtitle(m)

	for t in 2:
		var g := _grids[t]
		for c in g.get_children():
			g.remove_child(c)
			c.queue_free()
		_cell(g, "OPERATOR", UiStyle.MUTED, true, 12)
		for c in COLUMNS:
			_cell(g, str(c[1]).to_upper(), UiStyle.MUTED, false, 12)
		var players := m.team_players(t)
		var alive_count := 0
		for p in players:
			if not p.is_dead:
				alive_count += 1
		var status_suffix := ""
		if m.phase in [Match.Phase.LIVE, Match.Phase.COUNTDOWN]:
			status_suffix = "   ·   %d/%d UP" % [alive_count, players.size()]
		_headers[t].text = "%s   %d%s" % [Match.TEAM_NAMES[t], m.score[t], status_suffix]
		for p in players:
			var st: Dictionary = m.stats.get(p.display_name, {})
			var state := "  [OUT]" if p.is_dead else ("  [DOWN]" if p.is_downed else "")
			var pname := "%s%s" % [p.display_name, state]
			var row_col := UiStyle.AMBER if p == me else (UiStyle.MUTED if p.is_dead else UiStyle.INK)
			if p.is_downed and p != me:
				row_col = UiStyle.CRIMSON
			_cell(g, pname, row_col, true, 16)
			for c in COLUMNS:
				var key: String = str(c[0])
				var val := int(round(float(st.get(key, 0))))
				var num_col := UiStyle.AMBER if p == me else (UiStyle.MUTED if p.is_dead else UiStyle.INK)
				_cell(g, str(val), num_col, false, 16)

	_refresh_mvp(m)


func _build_subtitle(m: Match) -> String:
	var info := GameMap.map_info(Net.map_name)
	var map_title := str(info.get("name", Net.map_name)).to_upper()
	var parts: Array[String] = [map_title]
	if m.phase == Match.Phase.LOBBY:
		parts.append("LOBBY · WARM-UP")
	else:
		parts.append("ROUND %d" % maxi(m.round_num, 1))
	if m.phase in [Match.Phase.ROUND_OVER, Match.Phase.MATCH_OVER]:
		var reason_key := m.round_end_reason.to_lower()
		var reason_text: String = str(REASON_LABELS.get(reason_key, reason_key.to_upper()))
		if not reason_text.is_empty():
			parts.append(reason_text)
	return "   ·   ".join(parts)


func _refresh_mvp(m: Match) -> void:
	if m.phase != Match.Phase.MATCH_OVER:
		_mvp_panel.visible = false
		return

	var best_name := ""
	var best_team := -1
	var best_score := -1.0
	var best_st: Dictionary = {}

	var candidates: Dictionary = {}
	for p in m.all_players():
		var st: Dictionary = m.stats.get(p.display_name, {})
		candidates[p.display_name] = {"team": p.team, "stats": st}
	for pname in m.stats:
		if not candidates.has(pname):
			var st: Dictionary = m.stats[pname]
			candidates[pname] = {"team": int(st.get("team", -1)), "stats": st}

	for pname in candidates:
		var entry: Dictionary = candidates[pname]
		var st: Dictionary = entry["stats"]
		var kills := float(st.get("kills", 0))
		var downs := float(st.get("downs", 0))
		var revives := float(st.get("revives", 0))
		var headshots := float(st.get("headshots", 0))
		var damage := float(st.get("damage", 0.0))
		var score := kills * 100.0 + downs * 60.0 + revives * 90.0 + headshots * 30.0 + damage * 0.5
		if score > best_score or best_name.is_empty():
			best_score = score
			best_name = str(pname)
			best_team = int(entry["team"])
			best_st = st

	if best_name.is_empty():
		_mvp_panel.visible = false
		return

	var k := int(best_st.get("kills", 0))
	var dn := int(best_st.get("downs", 0))
	var rv := int(best_st.get("revives", 0))
	var hs := int(best_st.get("headshots", 0))
	var dmg := int(round(float(best_st.get("damage", 0.0))))
	var accolade := _pick_accolade(k, dn, rv, hs, dmg)

	var t_col := UiStyle.team_color(best_team, true) if best_team >= 0 else UiStyle.AMBER
	var team_tag: String = str(Match.TEAM_NAMES[best_team]) if (best_team >= 0 and best_team < Match.TEAM_NAMES.size()) else ""
	_mvp_pip.color = t_col
	_mvp_name.text = "%s%s" % [best_name, ("  (%s)" % team_tag) if not team_tag.is_empty() else ""]
	_mvp_name.add_theme_color_override("font_color", t_col)
	_mvp_accolade.text = "[%s]" % accolade
	_mvp_stats.text = "%d KILLS  ·  %d DOWNS  ·  %d REV  ·  %d HS  ·  %d DMG" % [k, dn, rv, hs, dmg]
	_mvp_panel.visible = true


func _pick_accolade(kills: int, _downs: int, revives: int, headshots: int, damage: int) -> String:
	if headshots >= 2 and headshots >= revives:
		return "DEADEYE"
	if revives >= 2 or (revives >= 1 and revives * 90 >= kills * 50):
		return "LIFESAVER"
	if kills >= 3 or damage >= 250:
		return "ENFORCER"
	return "ANCHOR"


func _cell(g: GridContainer, text: String, color: Color, first: bool, font_size := 16) -> void:
	var l := UiStyle.label(text, font_size, color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if first:
		l.custom_minimum_size = Vector2(250, 0)
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	else:
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		l.custom_minimum_size = Vector2(64, 0)
	g.add_child(l)
