extends Node
## Two-computer LAN test, run as two processes on one PC (loopback only):
##   Godot_console --headless --path . res://tests/net_test.tscn -- --role=host
##   Godot_console --headless --path . res://tests/net_test.tscn -- --role=client
## The client must FIND the host through LAN discovery (no IP typed), join,
## move, crouch and shoot the host; the host shoots back. Each side checks
## what it can see.

var role := "host"
var failures := 0
var _t0 := 0


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--role="):
			role = a.substr(7)
	Net.loopback_only = true
	Net.fill_bots = false  # this test is about two humans; bots have their own test
	Net.map_name = "range"  # open range: the two spawns can see each other for the long shots
	Net.player_name = role.to_upper()
	Controls.using_gamepad = true  # headless has no mouse to capture
	# This node must survive the scene change into the game, so move it to the root.
	get_parent().remove_child.call_deferred(self)
	get_tree().root.add_child.call_deferred(self)
	_run.call_deferred()


func _run() -> void:
	await get_tree().process_frame
	_t0 = Time.get_ticks_msec()
	if role == "host":
		await _host()
	else:
		await _client()
	print("\n[%s] RESULT: %s (%d failure(s))" % [role, "ALL PASS" if failures == 0 else "FAIL", failures])
	get_tree().quit(failures)


func _check(name: String, ok: bool, detail := "") -> void:
	print("[%s] %s  %s  %s" % [role, "PASS" if ok else "FAIL", name, ("(%s)" % detail) if detail != "" else ""])
	if not ok:
		failures += 1


func _wait_for(cond: Callable, timeout: float) -> bool:
	var end := Time.get_ticks_msec() + int(timeout * 1000.0)
	while Time.get_ticks_msec() < end:
		if cond.call():
			return true
		await get_tree().physics_frame
	return false


func _players() -> Array:
	var game := get_tree().current_scene
	if game == null or not game.has_node("Players"):
		return []
	return game.get_node("Players").get_children()


func _me() -> Player:
	for p in _players():
		if p.is_local:
			return p
	return null


func _other() -> Player:
	for p in _players():
		if not p.is_local:
			return p
	return null


func _aim_and_fire(target: Player) -> void:
	var me := _me()
	me.combat.precision_test = true
	Input.action_press("aim")
	for k in 8:
		await get_tree().process_frame
		var d := (target.global_position + Vector3(0, 1.0, 0)) - me.camera.global_position
		me.look_yaw = atan2(-d.x, -d.z)
		me.look_pitch = atan2(d.y, Vector2(d.x, d.z).length())
		await get_tree().physics_frame
	Input.action_press("fire")
	await get_tree().physics_frame
	await get_tree().physics_frame
	Input.action_release("fire")
	await get_tree().physics_frame
	Input.action_release("aim")


# --- host ----------------------------------------------------------------------

func _host() -> void:
	Net.host()
	var both := await _wait_for(func(): return _players().size() == 2, 25.0)
	_check("client joined and both players exist on host", both, "%d players" % _players().size())
	if not both:
		return
	var client_p := _other()
	_check("client player is a puppet on the host", client_p.is_puppet())
	_check("client's name arrived", client_p.display_name == "CLIENT", client_p.display_name)
	_check("teams: host on ASH, client on RUST", _me().team == 0 and client_p.team == 1,
		"host %d client %d" % [_me().team, client_p.team])
	var start := client_p.global_position
	var moved := await _wait_for(func(): return client_p.global_position.distance_to(start) > 1.0, 10.0)
	_check("host sees the client walk", moved, "moved %.1f m" % client_p.global_position.distance_to(start))
	var crouched := await _wait_for(func(): return client_p.stance == Player.Stance.CROUCH, 10.0)
	_check("host sees the client crouch", crouched)
	var hurt := await _wait_for(func(): return _me().health.hp < 100.0, 15.0)
	_check("client's shot damaged the host (host decided the hit)", hurt, "host hp %.0f" % _me().health.hp)
	await _wait_for(func(): return client_p.stance == Player.Stance.STAND, 5.0)
	var hits := [0.0]
	client_p.health.damaged.connect(func(a, _h, _f): hits[0] += a)
	await _aim_and_fire(client_p)
	var hit_client := await _wait_for(func(): return hits[0] > 0.0, 5.0)
	_check("host's shot damaged the client", hit_client, "%.0f damage" % hits[0])
	for k in 4:  # ~33 damage a shot at 50 m (falloff), so up to 4 more
		if client_p.health.dead:
			break
		await _wait_for(func(): return false, 0.6)
		await _aim_and_fire(client_p)
	var killed := await _wait_for(func(): return client_p.health.dead, 3.0)
	_check("long-range shots kill the client (lobby: no downed state)", killed, "client hp %.0f" % client_p.health.hp)
	var back := await _wait_for(func(): return not client_p.health.dead and client_p.health.hp == 100.0, 6.0)
	_check("host respawns the client after 3 s", back)

	# A real match round over the network.
	var m: Match = get_tree().current_scene.match_node
	m.countdown_time = 2.0
	await _wait_for(func(): return false, 1.0)
	m.server_start_match()
	var live := await _wait_for(func(): return m.phase == Match.Phase.LIVE, 5.0)
	_check("match started: countdown -> live", live)
	for k in 6:
		if m.phase != Match.Phase.LIVE:
			break
		await _aim_and_fire(client_p)
		await _wait_for(func(): return false, 0.5)
	var over := await _wait_for(func(): return m.phase == Match.Phase.ROUND_OVER, 3.0)
	_check("client's whole team down -> ASH wins round 1", over and m.score[0] == 1, str(m.score))
	# Stay up until the client finishes its checks.
	await _wait_for(func(): return multiplayer.get_peers().is_empty(), 20.0)


# --- client ----------------------------------------------------------------------

func _client() -> void:
	Net.start_discovery()
	var found := await _wait_for(func(): return not Net.found_hosts.is_empty(), 15.0)
	_check("found the host by LAN discovery (no IP typed)", found)
	if not found:
		return
	var h: Dictionary = Net.found_hosts.values()[0]
	_check("discovery shows host name, version, players", h.name == "HOST" and h.version == Net.version() and h.players == 1,
		"%s v%s %d/%d" % [h.name, h.version, h.players, h.max])
	Net.join(h.ip)
	var both := await _wait_for(func(): return _players().size() == 2 and _me() != null, 20.0)
	_check("joined: my player + the host's player exist", both, "%d players" % _players().size())
	if not both:
		return
	var host_p := _other()
	_check("host player is a puppet here", host_p.is_puppet())
	var hud_ok: bool = get_tree().current_scene.hud.player == _me()
	_check("HUD follows my player", hud_ok)
	await _wait_for(func(): return _me().team == 1 and host_p.team == 0, 3.0)
	_check("I see the teams the host picked", _me().team == 1 and host_p.team == 0)

	# Walk forward for a second, then crouch.
	Input.action_press("move_forward")
	await _wait_for(func(): return false, 1.0)
	Input.action_release("move_forward")
	Input.action_press("crouch")
	await get_tree().physics_frame
	await get_tree().physics_frame
	Input.action_release("crouch")
	await _wait_for(func(): return false, 1.0)

	var confirmed := [false]
	_me().combat.hit_confirmed.connect(func(_h, _k): confirmed[0] = true)
	await _aim_and_fire(host_p)
	var synced := await _wait_for(func(): return host_p.health.hp < 100.0, 5.0)
	_check("host's HP drop reached the client", synced, "host hp %.0f" % host_p.health.hp)
	_check("got a hitmarker from the host", confirmed[0])

	# Stand back up so the host can shoot us.
	Input.action_press("crouch")
	await get_tree().physics_frame
	await get_tree().physics_frame
	Input.action_release("crouch")
	var hit_me := await _wait_for(func(): return _me().health.hp < 100.0, 10.0)
	_check("host's shot on me reached me", hit_me, "my hp %.0f" % _me().health.hp)
	var me := _me()
	var died := await _wait_for(func(): return me.is_dead, 10.0)
	_check("I know I'm down", died)
	var t := Time.get_ticks_msec()
	var revived := await _wait_for(func(): return not me.is_dead and me.health.hp == 100.0, 8.0)
	_check("I respawn with full HP", revived, "after %.1f s" % ((Time.get_ticks_msec() - t) / 1000.0))
	await get_tree().physics_frame
	var spawn: Vector3 = (get_tree().get_first_node_in_group("map") as GameMap).spawn_point(1, 0)[0]  # RUST's first spawn
	_check("back at my spawn point with full ammo", me.global_position.distance_to(spawn) < 1.0 and me.combat.mag() == 5,
		"%.1f m from spawn, mag %d" % [me.global_position.distance_to(spawn), me.combat.mag()])
	var m: Match = get_tree().current_scene.match_node
	var announced := []
	m.announcement.connect(func(t, _s): announced.append(t))
	var cd := await _wait_for(func(): return m.phase == Match.Phase.COUNTDOWN, 10.0)
	await get_tree().physics_frame
	_check("I see the countdown and I'm frozen", cd and me.frozen)
	var live := await _wait_for(func(): return m.phase == Match.Phase.LIVE, 5.0)
	_check("round goes live for me too", live and not me.frozen)
	var lost := await _wait_for(func(): return m.phase == Match.Phase.ROUND_OVER, 15.0)
	_check("I see the round end with ASH 1 - 0", lost and m.score[0] == 1 and me.is_dead, "score %s dead %s" % [m.score, me.is_dead])
	_check("big announcements reached me", announced.has("ROUND 1") and announced.has("ASH WINS THE ROUND"), str(announced))
	await _wait_for(func(): return false, 1.0)  # let the host finish its checks
	Net.leave("")
	await get_tree().process_frame
