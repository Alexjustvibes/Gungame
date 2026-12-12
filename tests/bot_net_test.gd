extends Node
## Bots in a real LAN game, two processes on one PC (loopback only):
##   Godot_console --headless --path . res://tests/bot_net_test.tscn -- --role=host
##   Godot_console --headless --path . res://tests/bot_net_test.tscn -- --role=client
## Host alone: 3 bots fill in. Friend joins: takes the bot seat on the host's
## team. Bots move and fight on the friend's screen too. Friend leaves: a bot
## takes the seat back. Also checks solo "Play vs bots" (no network at all).

var role := "host"
var failures := 0


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--role="):
			role = a.substr(7)
	Net.loopback_only = true
	Net.fill_bots = true
	Net.bot_level = "normal"
	Net.player_name = role.to_upper()
	Controls.using_gamepad = true
	get_parent().remove_child.call_deferred(self)
	get_tree().root.add_child.call_deferred(self)
	_run.call_deferred()


func _run() -> void:
	await get_tree().process_frame
	if role == "host":
		await _host()
	elif role == "solo":
		await _solo()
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
	return game.get_node("Players").get_children().filter(func(p): return not p.is_queued_for_deletion())


func _bots() -> Array:
	return _players().filter(func(p): return p.is_bot)


func _match() -> Match:
	return get_tree().current_scene.get_node_or_null("Match") as Match


func _lineup() -> String:
	var m := _match()
	var out := []
	for t in 2:
		var names := []
		for p in _players():
			if m.teams.get(str(p.name), -1) == t:
				names.append(p.display_name)
		out.append("%s: %s" % [Match.TEAM_NAMES[t], ", ".join(names)])
	return " | ".join(out)


func _team_of(p: Player) -> int:
	return _match().teams.get(str(p.name), -1)


func _host() -> void:
	Net.host()
	var filled := await _wait_for(func(): return _players().size() == 4, 10.0)
	var me: Player = null
	for p in _players():
		if p.is_local:
			me = p
	_check("alone: 3 bots fill the empty seats", filled and _bots().size() == 3, _lineup() if filled else "%d players" % _players().size())
	_check("I'm on ASH with a bot; 2 bots on RUST", filled and _team_of(me) == 0 and _match().team_count(0) == 2 and _match().team_count(1) == 2, _lineup())
	_check("bots have brains on the host", _bots().all(func(b): return b.has_node("Brain")))

	# Friend joins.
	var joined := await _wait_for(func(): return _players().filter(func(p): return not p.is_bot).size() == 2, 25.0)
	await _wait_for(func(): return false, 1.0)
	var friend: Player = null
	for p in _players():
		if not p.is_bot and not p.is_local:
			friend = p
	_check("friend joined and took my bot's seat: us two vs 2 bots", joined and friend != null and _team_of(friend) == 0
		and _bots().size() == 2 and _bots().all(func(b): return _team_of(b) == 1), _lineup())

	# A short real match: bots vs us. We just stand there; the bots should come and get us.
	var m := _match()
	m.countdown_time = 1.0
	await _wait_for(func(): return false, 1.0)
	m.server_start_match()
	await _wait_for(func(): return m.phase == Match.Phase.LIVE, 4.0)
	var hurt := await _wait_for(func(): return me.health.hp < 100.0 or friend.health.hp < 100.0 or m.phase != Match.Phase.LIVE, 30.0)
	_check("bots hunt us down and shoot", hurt, "me %.0f friend %.0f" % [me.health.hp, friend.health.hp])
	var done := await _wait_for(func(): return m.phase == Match.Phase.ROUND_OVER, 45.0)
	_check("bots win the round against two idle players", done and m.round_winner == 1, "%s winner %d" % [str(m.score), m.round_winner])

	# Friend leaves: a bot takes the seat back.
	var refilled := await _wait_for(func(): return _players().size() == 4 and _bots().size() == 3, 25.0)
	_check("friend left: a bot takes the empty seat", refilled, _lineup())
	Net.leave("")


func _client() -> void:
	await _wait_for(func(): return false, 2.0)
	Net.join("127.0.0.1")
	var ok := await _wait_for(func(): return _players().size() == 4 and _match() != null and _match().teams.size() == 4, 20.0)
	_check("joined: I see 4 players (2 humans, 2 bots)", ok and _bots().size() == 2, "%d players, %d bots" % [_players().size(), _bots().size()])
	var me: Player = null
	for p in _players():
		if p.is_local:
			me = p
	_check("I'm on the host's team (ASH)", me != null and _team_of(me) == 0, _lineup())
	_check("bots are puppets here (the host runs them)", _bots().all(func(b): return b.is_puppet() and not b.has_node("Brain")))
	var start := {}
	for b in _bots():
		start[b.name] = b.global_position
	var moved := await _wait_for(func(): return _bots().any(func(b): return b.global_position.distance_to(start[b.name]) > 3.0), 25.0)
	_check("I see the bots move once the round is live", moved)
	var lost := await _wait_for(func(): return _match().phase == Match.Phase.ROUND_OVER, 45.0)
	_check("I see the bots win the round", lost and _match().score[1] == 1, str(_match().score))
	Net.leave("")


func _solo() -> void:
	Net.play_solo()
	var ok := await _wait_for(func(): return _players().size() == 4, 10.0)
	_check("solo vs bots: me + 3 bots, no network", ok and _bots().size() == 3 and not (multiplayer.multiplayer_peer is ENetMultiplayerPeer),
		"%d players" % _players().size())
	var m := _match()
	m.countdown_time = 1.0
	m.server_start_match()
	var live := await _wait_for(func(): return m.phase == Match.Phase.LIVE, 4.0)
	_check("solo match starts", live)
	var bots_moved := await _wait_for(func(): return _bots().any(func(b): return b.velocity.length() > 1.0), 10.0)
	_check("bots get moving in solo", bots_moved)
	Net.leave("")
