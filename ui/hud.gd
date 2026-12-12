extends CanvasLayer
## Test-range HUD. Kept sparse on purpose:
##  - reticle only while aiming (no hip-fire crosshair)
##  - ammo as "in mag / reserve", kits, a thin health bar
##  - a progress bar for reload / swap / heal
##  - hitmarker (red on headshot, bigger on a kill)
##  - the screen bleeds red at the edges when you're hurt

var player: Player

var _reticle: Reticle
var _hint: Label
var _debug: Label
var _ammo: Label
var _weapon: Label
var _kits: Label
var _health_bg: ColorRect
var _health_fill: ColorRect
var _progress_bg: ColorRect
var _progress_fill: ColorRect
var _progress_label: Label
var _vignette: ColorRect
var _center_text: Label
var _hitmarker: HitMarker
var _status: Label
var _extra_hint := ""

# Match UI (only when a Match is attached).
var match_node: Match
var _score: Label
var _roster: Label
var _feed: Label
var _feed_lines: Array = []   # [text, time_left]
var _announce: Label
var _announce_t := 0.0
var _lobby: Label
var _prompt: Label
var _start_progress := 0.0


func _ready() -> void:
	_vignette = ColorRect.new()
	_vignette.set_anchors_preset(Control.PRESET_FULL_RECT)
	_vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sh := Shader.new()
	sh.code = """
shader_type canvas_item;
uniform float amount = 0.0;
void fragment() {
	vec2 d = UV - vec2(0.5);
	float v = smoothstep(0.25, 0.75, length(d * vec2(1.3, 1.0)));
	COLOR = vec4(0.35, 0.0, 0.0, v * amount);
}
"""
	var mat := ShaderMaterial.new()
	mat.shader = sh
	_vignette.material = mat
	add_child(_vignette)

	_reticle = Reticle.new()
	_reticle.set_anchors_preset(Control.PRESET_FULL_RECT)
	_reticle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_reticle)

	_hitmarker = HitMarker.new()
	_hitmarker.set_anchors_preset(Control.PRESET_FULL_RECT)
	_hitmarker.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_hitmarker)

	_hint = _label(15, Color(0.85, 0.85, 0.8, 0.8))
	_hint.position = Vector2(24, 20)
	_debug = _label(14, Color(0.7, 0.75, 0.7, 0.7))
	_ammo = _label(38, Color(0.92, 0.9, 0.85))
	_ammo.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_weapon = _label(16, Color(0.8, 0.8, 0.75, 0.85))
	_weapon.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_kits = _label(16, Color(0.8, 0.8, 0.75, 0.85))
	_kits.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_center_text = _label(30, Color(0.9, 0.3, 0.25))
	_center_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	_health_bg = _rect(Color(0, 0, 0, 0.45))
	_health_fill = _rect(Color(0.82, 0.8, 0.74))
	_progress_bg = _rect(Color(0, 0, 0, 0.45))
	_progress_fill = _rect(Color(0.9, 0.88, 0.8))
	_progress_label = _label(14, Color(0.9, 0.88, 0.8))
	_progress_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	_status = _label(15, Color(0.85, 0.85, 0.8, 0.85))
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_score = _label(30, Color(0.92, 0.9, 0.85))
	_score.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_roster = _label(16, Color(0.85, 0.85, 0.8))
	_roster.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_feed = _label(16, Color(0.9, 0.88, 0.82, 0.9))
	_feed.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_announce = _label(46, Color(0.93, 0.9, 0.8))
	_announce.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_lobby = _label(20, Color(0.9, 0.88, 0.8))
	_lobby.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_prompt = _label(20, Color(0.95, 0.93, 0.85))
	_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	Controls.device_changed.connect(func(_p): _refresh_hint())
	_refresh_hint()
	if player:
		set_player(player)


func set_player(p: Player) -> void:
	if player and player != p and player.combat.hit_confirmed.is_connected(_on_hit):
		player.combat.hit_confirmed.disconnect(_on_hit)
	player = p
	if not player.combat.hit_confirmed.is_connected(_on_hit):
		player.combat.hit_confirmed.connect(_on_hit)


func set_extra_hint(text: String) -> void:
	_extra_hint = text
	_refresh_hint()


func set_status(text: String) -> void:
	_status.text = text


func set_match(m: Match) -> void:
	match_node = m
	m.event.connect(func(t: String): _feed_lines.append([t, 6.0]))
	m.announcement.connect(func(t: String, secs: float):
		_announce.text = t
		_announce_t = secs)


func set_start_progress(f: float) -> void:
	_start_progress = f


func _label(font_size: int, color: Color) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	add_child(l)
	return l


func _rect(color: Color) -> ColorRect:
	var r := ColorRect.new()
	r.color = color
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(r)
	return r


func _refresh_hint() -> void:
	var lines := []
	for a in [["aim", "Aim"], ["fire", "Fire"], ["reload", "Reload"], ["switch_weapon", "Switch weapon"],
			["heal", "Heal"], ["interact", "Revive / finish (hold)"], ["sprint", "Sprint (hold)"], ["crouch", "Crouch"],
			["swap_shoulder", "Swap shoulder"], ["pause", "Menu"]]:
		lines.append("%s  %s" % [Controls.prompt(a[0]), a[1]])
	if _extra_hint != "":
		lines.append(_extra_hint)
	_hint.text = "\n".join(lines)


func _on_hit(is_head: bool, killed: bool) -> void:
	_hitmarker.show_hit(is_head, killed)
	Fx.play_hitmarker()


func _process(_delta: float) -> void:
	var vp := get_viewport().get_visible_rect().size
	_status.size = Vector2(500, 120)
	_status.position = Vector2(vp.x - 524, 20)
	_update_match_ui(_delta, vp)
	if player == null:
		return
	var c := player.combat
	var h := player.health

	_reticle.target_visible = player.is_aiming
	_reticle.spread_px = 6.0 + c.sway_degrees() * 6.0

	# Ammo, bottom right.
	_ammo.text = "%d  /  %d" % [c.mag(), c.reserve()]
	_ammo.size = Vector2(300, 50)
	_ammo.position = Vector2(vp.x - 330, vp.y - 110)
	_ammo.add_theme_color_override("font_color", Color(0.9, 0.35, 0.3) if c.mag() == 0 else Color(0.92, 0.9, 0.85))
	_weapon.text = c.weapon().display_name
	_weapon.size = Vector2(300, 24)
	_weapon.position = Vector2(vp.x - 330, vp.y - 140)
	_kits.text = "Health kits: %d" % c.kits
	_kits.size = Vector2(300, 24)
	_kits.position = Vector2(vp.x - 330, vp.y - 58)

	# Health bar, bottom left.
	_health_bg.position = Vector2(24, vp.y - 70)
	_health_bg.size = Vector2(260, 10)
	_health_fill.position = _health_bg.position
	_health_fill.size = Vector2(260 * h.fraction(), 10)
	_health_fill.color = Color(0.82, 0.8, 0.74) if h.fraction() > 0.3 else Color(0.85, 0.3, 0.25)
	(_vignette.material as ShaderMaterial).set_shader_parameter("amount", clampf((0.6 - h.fraction()) / 0.6, 0.0, 1.0) * 0.9)

	# Reload / swap / heal progress under the reticle.
	var busy := c.action != PlayerCombat.Action.NONE
	_progress_bg.visible = busy
	_progress_fill.visible = busy
	_progress_label.visible = busy
	if busy:
		var w := 160.0
		_progress_bg.size = Vector2(w, 5)
		_progress_bg.position = Vector2(vp.x * 0.5 - w * 0.5, vp.y * 0.5 + 60)
		_progress_fill.position = _progress_bg.position
		_progress_fill.size = Vector2(w * c.busy_fraction(), 5)
		_progress_label.text = ["", "RELOADING", "SWITCHING", "HEALING"][c.action]
		_progress_label.size = Vector2(w, 20)
		_progress_label.position = _progress_bg.position + Vector2(0, 10)

	_center_text.visible = player.is_dead or player.is_downed
	if player.is_downed:
		_center_text.text = "YOU'RE DOWN  ·  crawl to cover, a teammate can revive you  ·  %ds" % int(ceil(h.hp / Health.BLEED_PER_SEC))
	elif match_node and match_node.phase != Match.Phase.LOBBY:
		_center_text.text = "YOU'RE OUT  ·  watching a teammate until next round"
	else:
		_center_text.text = "YOU'RE DOWN"
	_center_text.size = Vector2(vp.x, 40)
	_center_text.position = Vector2(0, vp.y * 0.38)

	_update_prompt(vp)
	var speed := Vector3(player.velocity.x, 0, player.velocity.z).length()
	var state := "SPRINT" if player.is_sprinting else ("CROUCH" if player.stance == Player.Stance.CROUCH else "STAND")
	if player.is_aiming:
		state += " + AIM"
	_debug.text = "%s   %.1f m/s   HP %d   sway %.2f°   %s" % [state, speed, h.hp, c.sway_degrees(),
		"PS5 pad" if Controls.using_gamepad else "KB/M"]
	_debug.position = Vector2(24, vp.y - 44)


func _update_match_ui(delta: float, vp: Vector2) -> void:
	var on := match_node != null
	for l in [_score, _roster, _feed, _announce, _lobby]:
		l.visible = on
	if not on:
		return
	var m := match_node
	var names := Match.TEAM_NAMES
	var mins := int(m.time_left) / 60
	var secs := int(m.time_left) % 60
	match m.phase:
		Match.Phase.LOBBY:
			_score.text = "LOBBY  ·  WARM-UP"
		Match.Phase.COUNTDOWN:
			_score.text = "%s  %d  —  %d  %s     ROUND %d" % [names[0], m.score[0], m.score[1], names[1], m.round_num]
		_:
			_score.text = "%s  %d  —  %d  %s     %d:%02d" % [names[0], m.score[0], m.score[1], names[1], mins, secs]
	_score.size = Vector2(vp.x, 40)
	_score.position = Vector2(0, 14)

	# Roster: ● up   ▼ down   ✕ out   (you) marks you.
	var parts := []
	for t in 2:
		var bits := []
		for p in m.team_players(t):
			var mark := "✕" if p.is_dead else ("▼" if p.is_downed else "●")
			bits.append("%s %s%s" % [mark, p.display_name, "*" if p == player else ""])
		parts.append("%s: %s" % [names[t], "  ".join(bits) if bits.size() > 0 else "(empty)"])
	_roster.text = "      ".join(parts)
	_roster.size = Vector2(vp.x, 24)
	_roster.position = Vector2(0, 54)

	# Kill feed.
	for e in _feed_lines:
		e[1] -= delta
	_feed_lines = _feed_lines.filter(func(e): return e[1] > 0.0)
	while _feed_lines.size() > 5:
		_feed_lines.pop_front()
	_feed.text = "\n".join(_feed_lines.map(func(e): return e[0]))
	_feed.size = Vector2(500, 140)
	_feed.position = Vector2(vp.x - 524, 80)

	# Big centre announcements.
	_announce_t -= delta
	var countdown := m.phase == Match.Phase.COUNTDOWN
	_announce.visible = _announce_t > 0.0
	if countdown and _announce_t > 0.0 and _announce_t < 3.5:
		_announce.text = "ROUND %d   ·   %d" % [m.round_num, int(ceil(_announce_t))]
	_announce.size = Vector2(vp.x, 60)
	_announce.position = Vector2(0, vp.y * 0.26)

	# Lobby instructions.
	_lobby.visible = m.phase == Match.Phase.LOBBY
	if _lobby.visible:
		var lines := ["%s  switch team" % Controls.prompt("switch_team")]
		var has_bots := m.all_players().any(func(p): return p.is_bot)
		if has_bots:
			lines.insert(0, "Bots wait here until the match starts")
		if Net.solo:
			lines = ["Match starting..."]
		elif multiplayer.is_server():
			if m.can_start():
				var bar := ""
				if _start_progress > 0.0:
					bar = "   " + "█".repeat(int(_start_progress * 10)) + "░".repeat(10 - int(_start_progress * 10))
				lines.append("%s  start the match%s" % [Controls.prompt("start_match"), bar])
			else:
				lines.append("Need at least one player on each team to start")
		else:
			lines.append("Waiting for the host to start")
		_lobby.text = "\n".join(lines)
		_lobby.size = Vector2(vp.x, 90)
		_lobby.position = Vector2(0, vp.y * 0.72)


func _update_prompt(vp: Vector2) -> void:
	var p := player
	var text := ""
	var frac := 0.0
	if p.interact_target and p.interact_progress > 0.0:
		text = "%s %s" % ["Reviving" if p.interact_kind == "revive" else "Finishing", p.interact_target.display_name]
		frac = p.interact_progress / p.interact_duration()
	elif p.health.is_up():
		for n in get_tree().get_nodes_in_group("players"):
			var o := n as Player
			if o != p and o.health.downed and o.global_position.distance_to(p.global_position) < Player.INTERACT_RANGE:
				var mate := p.team >= 0 and o.team == p.team
				text = "Hold %s to %s %s" % [Controls.prompt("interact"), "revive" if mate else "finish", o.display_name]
				break
	_prompt.visible = text != ""
	_prompt.text = text
	_prompt.size = Vector2(vp.x, 30)
	_prompt.position = Vector2(0, vp.y * 0.5 + 90)
	if frac > 0.0:
		_progress_bg.visible = true
		_progress_fill.visible = true
		var w := 160.0
		_progress_bg.size = Vector2(w, 5)
		_progress_bg.position = Vector2(vp.x * 0.5 - w * 0.5, vp.y * 0.5 + 60)
		_progress_fill.position = _progress_bg.position
		_progress_fill.size = Vector2(w * frac, 5)


class Reticle extends Control:
	var target_visible := false
	var spread_px := 7.0
	var _alpha := 0.0

	func _process(delta: float) -> void:
		_alpha = move_toward(_alpha, 1.0 if target_visible else 0.0, delta * 6.0)
		queue_redraw()

	func _draw() -> void:
		if _alpha <= 0.01:
			return
		var c := size * 0.5
		var col := Color(0.95, 0.95, 0.9, 0.9 * _alpha)
		var tick := 8.0
		draw_circle(c, 1.6, col)
		for d in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
			draw_line(c + d * spread_px, c + d * (spread_px + tick), col, 2.0, true)


class HitMarker extends Control:
	var _t := 0.0
	var _head := false
	var _kill := false

	func show_hit(head: bool, kill: bool) -> void:
		_t = 0.35 if kill else 0.2
		_head = head
		_kill = kill

	func _process(delta: float) -> void:
		_t = maxf(_t - delta, 0.0)
		queue_redraw()

	func _draw() -> void:
		if _t <= 0.0:
			return
		var c := size * 0.5
		var col := Color(0.9, 0.25, 0.2) if _head else Color(1, 1, 1)
		col.a = clampf(_t / 0.2, 0.0, 1.0)
		var inner := 10.0 if _kill else 8.0
		var outer := 20.0 if _kill else 14.0
		for d in [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
			var n: Vector2 = d.normalized()
			draw_line(c + n * inner, c + n * outer, col, 3.0 if _kill else 2.0, true)
