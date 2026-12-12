extends Node3D
## Bot behaviour checks: one bot (A1) at a time in controlled setups.
##   Godot_console.exe --headless --path . res://tests/bot_test.tscn --fixed-fps 60

const PLAYER_SCENE := preload("res://player/player.tscn")

var m: Match
var players_root: Node3D
var a1: Player
var a2: Player
var b1: Player
var b2: Player
var brain: BotBrain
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
	m.round_time = 9999.0
	m.round_over_time = 0.5
	add_child(m)
	m.event.connect(func(t: String): events.append(t))
	a1 = _add("A1", 0)
	a2 = _add("A2", 0)
	b1 = _add("B1", 1)
	b2 = _add("B2", 1)
	brain = BotBrain.new()
	brain.name = "Brain"
	a1.add_child(brain)
	brain.setup(a1, m, "normal")
	brain.role = "flanker"
	await _ticks(10)
	m.server_start_match()
	await _secs(1.3)
	_check("bot holds still during the countdown, match goes live", m.phase == Match.Phase.LIVE)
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
	m.server_add_player(p)
	return p


func _ticks(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func _secs(s: float) -> void:
	await _ticks(int(s * 60.0))


func _wait_for(cond: Callable, secs: float) -> float:
	var t := 0
	while t < int(secs * 60.0):
		if cond.call():
			return t / 60.0
		await get_tree().physics_frame
		t += 1
	return -1.0


func _check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s  %s" % ["PASS" if ok else "FAIL", name, ("(%s)" % detail) if detail != "" else ""])
	if not ok:
		failures += 1


## Fresh setup: everyone healthy and full on ammo, at given spots; bot memory wiped.
func _setup(spots: Dictionary) -> void:
	brain.set_physics_process(false)  # no peeking while the test rearranges things
	await _wait_for(func(): return m.phase == Match.Phase.LIVE, 10.0)
	# Park everyone apart first so nobody gets placed inside someone else.
	for k in 4:
		var p: Player = [a1, a2, b1, b2][k]
		p.global_position = Vector3(-27 + k * 2.0, 0, 27)
	await _ticks(1)
	for p in [a1, a2, b1, b2]:
		if p.health.dead or p.is_downed or p.health.hp < 100.0:
			p.health.reset()
		var s: Array = spots.get(p, [Vector3(-27 + [a1, a2, b1, b2].find(p) * 2.0, 0, 27), PI])
		p.respawn_at(s[0], s[1])
		p.input = PlayerInput.new()
	brain._reset_round_memory()
	brain._heard_count.clear()
	brain.ignored = []
	brain.mode = BotBrain.Mode.IDLE
	await _ticks(3)
	brain.set_physics_process(true)


func _hide_enemies() -> void:
	# Takes the enemies out of the bot's world (they're still in the match).
	brain.ignored = [b1, b2]


func _yaw_diff(a: float, b: float) -> float:
	return absf(wrapf(a - b, -PI, PI))


func _run() -> void:
	# --- seeing ---
	await _setup({a1: [Vector3(25, 0, 20), 0.0], b1: [Vector3(25, 0, 0), 0.0]})
	_check("sees an enemy in front at 20 m", brain.can_see(b1))
	await _setup({a1: [Vector3(25, 0, 0), 0.0], b1: [Vector3(25, 0, 20), 0.0]})
	_check("doesn't see an enemy 20 m behind it", not brain.can_see(b1))
	await _setup({a1: [Vector3(25, 0, 0), 0.0], b1: [Vector3(25, 0, 4), 0.0]})
	_check("notices an enemy right behind it (4 m)", brain.can_see(b1))
	await _setup({a1: [Vector3(-10, 0, -2), 0.0], b1: [Vector3(-10, 0, -10), 0.0]})
	_check("can't see through a wall", not brain.can_see(b1))
	await _setup({a1: [Vector3(-4, 0, 16), 0.0], b1: [Vector3(-4, 0, -24), 0.0]})
	b1.stance = Player.Stance.CROUCH
	_check("misses a crouched, still enemy far off in the haze (40 m)", not brain.can_see(b1))
	b1.stance = Player.Stance.STAND

	# --- hearing ---
	await _setup({a1: [Vector3(25, 0, 0), 0.0], b1: [Vector3(25, 0, 20), PI]})
	brain.ignored = [b2]
	await _ticks(2)
	b1.combat.shots_fired += 1  # B1 fires a shot behind the bot
	var turned := await _wait_for(func(): return _yaw_diff(a1.look_yaw, PI) < 0.5, 4.0)
	_check("hears a gunshot behind it and turns to look", turned >= 0.0, "%.1f s" % turned)

	# --- reaction + aim ---
	await _setup({a1: [Vector3(25, 0, 20), 0.0], b1: [Vector3(25, 0, 0), PI]})
	brain.ignored = [b2]
	var shots0: int = a1.combat.shots_fired
	var first := await _wait_for(func(): return a1.combat.shots_fired > shots0, 5.0)
	_check("human reaction: first shot not instant, but within 2 s", first >= 0.4 and first < 2.0, "%.2f s" % first)
	var down := await _wait_for(func(): return b1.is_downed or b1.health.dead, 12.0)
	var fired: int = a1.combat.shots_fired - shots0
	_check("downs a standing enemy at 20 m (normal bot)", down >= 0.0, "in %.1f s, %d shots" % [first + down, fired])

	# Accuracy over many engagements: should hit most, but not all.
	var shots := 0
	var hits := 0
	for k in 12:
		await _setup({a1: [Vector3(25, 0, 20), 0.0], b1: [Vector3(25, 0, -5), PI]})
		brain.ignored = [b2]
		var hp_before: float = b1.health.hp
		var s_before: int = a1.combat.shots_fired
		await _wait_for(func(): return a1.combat.shots_fired >= s_before + 2 or b1.health.hp < 30.0, 6.0)
		await _ticks(10)
		shots += a1.combat.shots_fired - s_before
		hits += roundi((hp_before - b1.health.hp) / 40.0)  # 40 a body hit at 25 m
	var rate := float(hits) / maxf(shots, 1)
	_check("not a perfect aimbot at 25 m: hits most shots, misses some", rate > 0.4 and rate < 0.92, "%d/%d hits" % [hits, shots])

	# --- moving through the map ---
	await _setup({a1: [Vector3(0, 0.1, 24), 0.0], a2: [Vector3(-27, 0, -27), 0.0]})
	_hide_enemies()
	# Arrived = close enough that the bot switches to searching the area
	# (after that it wanders between spots there, so a tighter check is luck).
	var side := brain._enemy_side()
	var arrived := await _wait_for(func(): return Vector2(a1.global_position.x - side.x, a1.global_position.z - side.z).length() < BotBrain.ARRIVE_RADIUS + 0.5, 30.0)
	_check("walks across the map, around the walls, to the far side", arrived >= 0.0, "%.1f s, now at %s" % [arrived, a1.global_position.snapped(Vector3.ONE * 0.1)])
	var searching := await _wait_for(func(): return brain._roam != Vector3.INF, 3.0)
	_check("then starts searching the enemy area", searching >= 0.0)

	# --- reviving a teammate ---
	await _setup({a1: [Vector3(20, 0, 20), 0.0], a2: [Vector3(10, 0, 18), 0.0]})
	_hide_enemies()
	a2.health.take_damage(150.0)
	await _ticks(2)
	var revived := await _wait_for(func(): return a2.health.is_up(), 15.0)
	_check("goes over and revives a downed teammate", revived >= 0.0 and a2.is_downed == false, "%.1f s" % revived)

	# --- finishing a downed enemy ---
	await _setup({a1: [Vector3(25, 0, 20), 0.0], b1: [Vector3(25, 0, 12), 0.0]})
	brain.ignored = [b2]
	b1.health.take_damage(150.0)
	await _ticks(2)
	var finished := await _wait_for(func(): return b1.health.dead, 12.0)
	_check("finishes off a downed enemy", finished >= 0.0, "%.1f s" % finished)

	# --- reload and heal when safe ---
	await _setup({a1: [Vector3(20, 0, 20), 0.0]})
	_hide_enemies()
	a1.combat.mags[0] = 0
	var reloaded := await _wait_for(func(): return a1.combat.mag() > 0, 5.0)
	_check("reloads when empty", reloaded >= 0.0, "%.1f s" % reloaded)
	await _setup({a1: [Vector3(20, 0, 20), 0.0]})
	_hide_enemies()
	a1.health.take_damage(55.0)
	var hp0: float = a1.health.hp
	var healed := await _wait_for(func(): return a1.health.hp > hp0 + 20.0, 10.0)
	_check("heals with a kit when hurt and nobody's around", healed >= 0.0, "hp %.0f -> %.0f" % [hp0, a1.health.hp])

	# --- cover ---
	await _setup({a1: [Vector3(-4, 0, 5), 0.0], b1: [Vector3(-4, 0, -8), PI]})
	brain.ignored = [b2]
	await _ticks(5)
	a1.combat.mags[0] = 0
	a1.health.take_damage(65.0)
	var hid := await _wait_for(func(): return not _seen_by(b1, a1), 6.0)
	_check("hurt and empty in a fight: gets out of sight", hid >= 0.0, "%.1f s, at %s" % [hid, a1.global_position.snapped(Vector3.ONE * 0.1)])

	# --- no shooting teammates ---
	await _setup({a1: [Vector3(25, 0, 20), 0.0], a2: [Vector3(25, 0, 10), 0.0]})
	_hide_enemies()
	var s0: int = a1.combat.shots_fired
	await _secs(2.0)
	_check("never fires at a teammate", a1.combat.shots_fired == s0 and a2.health.hp == 100.0)


func _seen_by(viewer: Player, p: Player) -> bool:
	var eye := viewer.global_position + Vector3(0, 1.55, 0)
	var space := get_world_3d().direct_space_state
	for target in [BotBrain.head_of(p), BotBrain.chest_of(p)]:
		var q := PhysicsRayQueryParameters3D.create(eye, target, Hitbox.LAYER_WORLD)
		if space.intersect_ray(q).is_empty():
			return true
	return false
