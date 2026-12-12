extends Node3D
## Headless 2v2 match checks (one process, four scripted players: the same
## path bots will use). Run with:
##   Godot_console.exe --headless --path . res://tests/match_test.tscn

const PLAYER_SCENE := preload("res://player/player.tscn")

var m: Match
var players_root: Node3D
var a1: Player
var a2: Player
var b1: Player
var b2: Player
var failures := 0
var events: Array[String] = []


func _ready() -> void:
	add_child(RangeMap.new())
	players_root = Node3D.new()
	players_root.name = "Players"
	add_child(players_root)
	m = Match.new()
	m.players_root = players_root
	m.countdown_time = 1.0
	m.round_over_time = 1.0
	m.match_over_time = 1.0
	m.lobby_respawn_time = 1.0
	add_child(m)
	m.event.connect(func(t: String): events.append(t))
	a1 = _add("A1", 0)
	a2 = _add("A2", 0)
	b1 = _add("B1", 1)
	b2 = _add("B2", 1)
	await _ticks(10)
	await _run()
	print("\nRESULT: %s (%d failure(s))" % ["ALL PASS" if failures == 0 else "FAIL", failures])
	get_tree().quit(failures)


func _add(n: String, team: int) -> Player:
	var p: Player = PLAYER_SCENE.instantiate()
	p.name = n
	p.display_name = n
	p.is_local = false
	p.set_meta("team", team)
	p.position = RangeMap.SPAWNS[team * 2 + m.team_count(team)][0]
	players_root.add_child(p)
	p.combat.precision_test = true
	m.server_add_player(p)
	return p


func _ticks(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func _secs(s: float) -> void:
	await _ticks(int(s * 60.0))


func _check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s  %s" % ["PASS" if ok else "FAIL", name, ("(%s)" % detail) if detail != "" else ""])
	if not ok:
		failures += 1


func _idle_all() -> void:
	for p in [a1, a2, b1, b2]:
		p.input = PlayerInput.new()


## Put a shooter 6 m from the target with a clear line, and fire one aimed shot.
func _shoot(shooter: Player, target: Player) -> void:
	var tpos := target.global_position
	# Pick a spot 6 m away, inside the map, with nobody standing in the line of fire.
	var best := tpos + Vector3(0, 0, -6.0 if tpos.z > 0.0 else 6.0)
	var best_clear := -1.0
	for dir in [Vector3.BACK, Vector3.FORWARD, Vector3.LEFT, Vector3.RIGHT,
			Vector3(1, 0, 1).normalized(), Vector3(-1, 0, 1).normalized(),
			Vector3(1, 0, -1).normalized(), Vector3(-1, 0, -1).normalized()]:
		var spot: Vector3 = tpos + dir * 6.0
		if absf(spot.x) > 27.0 or absf(spot.z) > 27.0:
			continue
		var clear := 99.0
		for p in [a1, a2, b1, b2]:
			if p == shooter or p == target or p.is_dead:
				continue
			var q: Vector3 = Geometry3D.get_closest_point_to_segment(p.global_position, spot, tpos)
			clear = minf(clear, q.distance_to(p.global_position))
		if clear > best_clear:
			best_clear = clear
			best = spot
	shooter.global_position = best
	shooter.velocity = Vector3.ZERO
	await _ticks(2)
	var aim_y := 0.5 if target.is_downed else 1.0
	for k in 5:
		await get_tree().process_frame
		var d := (tpos + Vector3(0, aim_y, 0)) - shooter.camera.global_position
		shooter.look_yaw = atan2(-d.x, -d.z)
		shooter.look_pitch = atan2(d.y, Vector2(d.x, d.z).length())
	var i := PlayerInput.new()
	i.aim = true
	i.fire = true
	shooter.input = i
	await _ticks(2)  # resuming on physics_frame runs before the player's tick, so hold 2
	var r := PlayerInput.new()
	r.aim = true
	shooter.input = r
	await _ticks(28)
	shooter.input = PlayerInput.new()


func _down(shooter: Player, target: Player) -> void:
	for k in 4:
		if target.is_downed or target.is_dead:
			break
		if shooter.combat.mag() == 0:
			shooter.combat.refill()
		await _shoot(shooter, target)


## Hold interact next to a downed player for `secs`.
func _hold_interact(who: Player, target: Player, secs: float) -> void:
	# Kneel down on whichever side of the target is furthest from everyone else.
	var tp := target.global_position
	var best := Vector3.RIGHT
	var best_d := -1.0
	for dir in [Vector3.RIGHT, Vector3.LEFT, Vector3.FORWARD, Vector3.BACK]:
		var spot: Vector3 = tp + dir * 0.95
		var nearest := 99.0
		for p in [a1, a2, b1, b2]:
			if p != who and p != target:
				nearest = minf(nearest, p.global_position.distance_to(spot))
		if nearest > best_d:
			best_d = nearest
			best = dir
	who.global_position = tp + best * 0.95
	who.velocity = Vector3.ZERO
	await _ticks(3)
	var t := 0
	while t < int(secs * 60.0):
		var i := PlayerInput.new()
		i.interact = true
		who.input = i
		await get_tree().physics_frame
		t += 1
	who.input = PlayerInput.new()
	await _ticks(2)


func _run() -> void:
	# --- lobby -----------------------------------------------------------------
	_check("2v2 teams assigned", m.team_count(0) == 2 and m.team_count(1) == 2 and a1.team == 0 and b1.team == 1)
	_check("teams have different colours", a1.TEAM_COLORS[0] != a1.TEAM_COLORS[1])
	await _down(a1, b1)
	_check("lobby warm-up: no downed state, you just die", b1.is_dead and not b1.is_downed)
	await _secs(1.3)
	_check("lobby warm-up: respawn after a moment", not b1.is_dead and b1.health.hp == 100.0)

	# --- countdown ----------------------------------------------------------------
	m.server_start_match()
	await _ticks(2)
	_check("start -> countdown, round 1", m.phase == Match.Phase.COUNTDOWN and m.round_num == 1)
	var start := a1.global_position
	var fwd := PlayerInput.new()
	fwd.move = Vector2(0, -1)
	a1.input = fwd
	await _ticks(30)
	_check("frozen during countdown", a1.global_position.distance_to(start) < 0.05 and a1.frozen)
	_check("everyone at team spawns", a1.global_position.z > 20.0 and b1.global_position.z < -20.0,
		"A1 z=%.0f B1 z=%.0f" % [a1.global_position.z, b1.global_position.z])
	_idle_all()
	await _secs(0.8)
	_check("countdown ends -> live", m.phase == Match.Phase.LIVE and not a1.frozen)

	# --- downed ---------------------------------------------------------------------
	events.clear()
	await _down(a1, b1)
	_check("0 HP in a round = DOWN, not dead", b1.is_downed and not b1.is_dead and b1.health.hp > 25.0,
		"pool %.1f" % b1.health.hp)
	_check("kill feed: downed", events.any(func(e): return e.contains("downed B1")), str(events))
	var mag_before := b1.combat.mag()
	var try := PlayerInput.new()
	try.fire = true
	try.aim = true
	b1.input = try
	await _ticks(3)
	_check("downed can't shoot or aim", b1.combat.mag() == mag_before and not b1.is_aiming)
	var crawl := PlayerInput.new()
	crawl.move = Vector2(0, 1)
	crawl.sprint = true
	b1.input = crawl
	await _ticks(60)
	var cs := Vector3(b1.velocity.x, 0, b1.velocity.z).length()
	_check("downed can only crawl", cs > 0.3 and cs <= Player.CRAWL_SPEED + 0.05, "%.2f m/s" % cs)
	b1.input = PlayerInput.new()
	var pool := b1.health.hp
	await _secs(2.0)
	_check("downed players bleed out slowly", pool - b1.health.hp > 2.5 and pool - b1.health.hp < 3.5,
		"%.1f lost in 2 s" % (pool - b1.health.hp))

	# --- friendly fire ------------------------------------------------------------------
	var a1_hp := a1.health.hp
	await _shoot(a2, a1)
	_check("no friendly fire", a1.health.hp == a1_hp, "A1 hp %.0f" % a1.health.hp)

	# --- revive -------------------------------------------------------------------------
	await _hold_interact(b2, b1, 2.0)
	_check("letting go early doesn't revive", b1.is_downed)
	await _hold_interact(b2, b1, Player.REVIVE_TIME + 0.15)
	_check("teammate revives after 3.5 s hold", not b1.is_downed and b1.health.hp == Player.REVIVE_HP,
		"hp %.0f" % b1.health.hp)
	_check("kill feed: revived", events.any(func(e): return e.contains("B2 revived B1")))

	# --- finish by interact -------------------------------------------------------------------
	await _down(a1, b1)
	await _hold_interact(a2, b1, Player.FINISH_TIME + 0.15)
	_check("enemy finishes a downed player (1.5 s hold)", b1.is_dead)
	_check("kill feed: finished", events.any(func(e): return e.contains("A2 finished B1")))

	# --- last enemy: shooting a downed player also finishes; team out = round over ----
	await _down(a1, b2)
	_check("last enemy downed, no one to revive -> round ends", m.phase == Match.Phase.ROUND_OVER and b2.is_dead,
		"phase %d" % m.phase)
	_check("ASH wins round 1", m.score[0] == 1 and m.score[1] == 0 and m.round_winner == 0, str(m.score))

	# --- next round resets everything -------------------------------------------------------
	await _secs(1.2)
	_check("round 2 starts", m.round_num == 2 and m.phase == Match.Phase.COUNTDOWN)
	_check("everyone back with full HP and ammo", [a1, a2, b1, b2].all(func(p): return p.health.hp == 100.0 and not p.is_dead and p.combat.mag() == 5))
	await _secs(1.2)
	await _down(b1, a1)
	await _down(b1, a2)
	await _ticks(3)
	_check("both ASH downed at once -> RUST wins round 2", m.score[1] == 1 and m.round_winner == 1, str(m.score))

	# --- timeout ------------------------------------------------------------------------
	await _secs(1.2)
	await _secs(1.2)
	await _down(a1, b1)
	m.time_left = 0.05
	await _ticks(10)
	_check("time out: more players standing wins (ASH 2 vs RUST 1)", m.score[0] == 2 and m.round_winner == 0, str(m.score))

	# --- match win ------------------------------------------------------------------------
	m.score = [3, 1]
	await _secs(1.2)
	await _secs(1.2)
	await _down(a1, b1)
	await _down(a1, b2)
	await _ticks(3)
	await _secs(1.2)
	_check("first to 4 wins the match", m.phase == Match.Phase.MATCH_OVER and m.match_winner == 0, "phase %d score %s" % [m.phase, m.score])
	await _secs(1.2)
	_check("back to the lobby after the match", m.phase == Match.Phase.LOBBY and m.score == [0, 0] and not b1.is_dead)
