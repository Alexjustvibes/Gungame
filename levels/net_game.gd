extends Node3D
## A LAN game. Same scene on the host and on every client.
## The host spawns one player per connected computer (the MultiplayerSpawner
## copies them to everyone) and runs the Match (teams, rounds, score).
## Starts in the LOBBY: warm up, pick teams, and the host holds Start.

const PLAYER_SCENE := preload("res://player/player.tscn")
const HUD_SCRIPT := preload("res://ui/hud.gd")
const PAUSE_SCRIPT := preload("res://ui/pause_menu.gd")
const START_HOLD := 1.0
const BOT_NAMES := ["Hale", "Wren", "Moss", "Pike", "Cole", "Vale", "Reed", "Lark"]

var map: GameMap
var players_root: Node3D
var spawner: MultiplayerSpawner
var match_node: Match
var hud: CanvasLayer
var _names := {}         # peer id -> display name (humans only)
var _loadouts := {}      # player node name -> [primary, secondary, tactical]
var _bot_serial := 0
var _bot_names_used := {}
var _start_held := 0.0
var _current_map_name := ""
var _welcomed := false
var _last_local_loadout: Array = []


func _ready() -> void:
	_current_map_name = Net.map_name
	map = _create_map(_current_map_name)
	map.name = "Map"
	add_child(map)
	_apply_map_graphics(map)

	players_root = Node3D.new()
	players_root.name = "Players"
	add_child(players_root)
	spawner = MultiplayerSpawner.new()
	spawner.name = "PlayerSpawner"
	add_child(spawner)
	spawner.spawn_path = spawner.get_path_to(players_root)
	spawner.spawn_function = _spawn_player

	match_node = Match.new()
	match_node.name = "Match"
	match_node.players_root = players_root
	match_node.rounds_to_win = Net.rounds_to_win
	add_child(match_node)

	hud = CanvasLayer.new()
	hud.set_script(HUD_SCRIPT)
	add_child(hud)
	if hud.has_method(&"set_match"):
		hud.call(&"set_match", match_node)

	if Net.start_pending() != OK:
		return  # Net already sent us back to the menu with a message

	var pause := CanvasLayer.new()
	pause.set_script(PAUSE_SCRIPT)
	add_child(pause)

	var settings := get_node_or_null("/root/Settings")
	if settings != null:
		_last_local_loadout = _local_loadout()
		settings.changed.connect(_on_settings_changed)

	if multiplayer.is_server():
		multiplayer.peer_connected.connect(_on_peer_connected)
		multiplayer.peer_disconnected.connect(_on_peer_disconnected)
		_names[1] = _sanitize_name(Net.player_name)
		_server_add_player(1)
		match_node.team_changed.connect(_assign_bot_roles)
		_fill_bots.call_deferred()
		if Net.solo:
			_solo_autostart()
	else:
		multiplayer.connected_to_server.connect(func():
			_rpc_hello.rpc_id(1, Net.player_name, Net.version()))


func _create_map(map_id: String) -> GameMap:
	if map_id == "range":
		return RangeMap.new()
	if map_id == "sluice" and ResourceLoader.exists("res://levels/sluiceway.gd"):
		var script := load("res://levels/sluiceway.gd") as Script
		if script != null:
			var inst: Variant = script.new()
			if inst is GameMap:
				return inst
	return CinderYard.new()


func _apply_map_graphics(target_map: Node) -> void:
	var settings := get_node_or_null("/root/Settings")
	if settings != null and settings.has_method(&"apply_graphics_to"):
		settings.call(&"apply_graphics_to", target_map)


func _rebuild_map(server_map: String) -> void:
	if server_map.is_empty() or server_map == _current_map_name:
		return
	Net.map_name = server_map
	_current_map_name = server_map
	if is_instance_valid(map):
		remove_child(map)
		map.queue_free()
	map = _create_map(server_map)
	map.name = "Map"
	add_child(map)
	move_child(map, 0)
	_apply_map_graphics(map)


func _process(delta: float) -> void:
	var lines := []
	if Net.solo:
		lines.append("Solo vs bots (%s)" % Net.bot_level)
	elif multiplayer.is_server():
		lines.append("Hosting  ·  " + ", ".join(Net.local_ips()))
	if players_root.get_child_count() == 0:
		lines.append("Connecting...")
	if hud.has_method(&"set_status"):
		hud.call(&"set_status", "\n".join(lines))
	_lobby_controls(delta)


## Lobby: anyone can switch team; the host holds Start to begin.
func _lobby_controls(delta: float) -> void:
	if match_node.phase != Match.Phase.LOBBY or _paused():
		_start_held = 0.0
		if hud.has_method(&"set_start_progress"):
			hud.call(&"set_start_progress", 0.0)
		return
	if Input.is_action_just_pressed("switch_team"):
		match_node.request_switch_team()
	if multiplayer.is_server() and Input.is_action_pressed("start_match"):
		_start_held += delta
		if _start_held >= START_HOLD:
			_start_held = 0.0
			match_node.server_start_match()
	else:
		_start_held = 0.0
	if hud.has_method(&"set_start_progress"):
		hud.call(&"set_start_progress", _start_held / START_HOLD)


## Solo vs bots: no lobby to sit in. Start as soon as the bots are in,
## and again after each match.
func _solo_autostart() -> void:
	while is_inside_tree():
		await get_tree().create_timer(2.0).timeout
		if not is_inside_tree():
			return
		if match_node.phase == Match.Phase.LOBBY and match_node.can_start():
			match_node.server_start_match()


func _paused() -> bool:
	var me := get_tree().get_first_node_in_group("local_player") as Player
	return me != null and me.input_blocked


# --- host side -------------------------------------------------------------------

func _on_peer_connected(_id: int) -> void:
	pass  # wait for the newcomer's hello (name + version) before giving them a player


func _sanitize_name(raw: String) -> String:
	var out := ""
	for i in raw.length():
		var code := raw.unicode_at(i)
		if code >= 32 and code != 127:
			out += raw[i]
	out = out.strip_edges().substr(0, 16).strip_edges()
	return "Player" if out.is_empty() else out


func _disconnect_peer_later(id: int) -> void:
	get_tree().create_timer(0.3).timeout.connect(func():
		if not is_inside_tree():
			return
		var peer := multiplayer.multiplayer_peer
		if peer != null and Net.is_online() and id in multiplayer.get_peers():
			peer.disconnect_peer(id, true))


@rpc("any_peer", "call_remote", "reliable")
func _rpc_hello(player_name: String, version: String) -> void:
	if not multiplayer.is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	if version != Net.version():
		_rpc_kicked.rpc_id(id, "Version mismatch: host has %s, you have %s." % [Net.version(), version])
		_disconnect_peer_later(id)
		return
	if _names.size() >= Net.MAX_PLAYERS:
		_rpc_kicked.rpc_id(id, "That game is full.")
		_disconnect_peer_later(id)
		return
	if _names.has(id):
		return
	_names[id] = _sanitize_name(player_name)
	_rpc_welcome.rpc_id(id, _current_map_name, match_node.rounds_to_win)
	_server_add_player(id)
	_fill_bots.call_deferred()


@rpc("any_peer", "call_remote", "reliable")
func _rpc_kicked(reason: String) -> void:
	if multiplayer.get_remote_sender_id() == 1:
		Net.leave(reason)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_welcome(server_map: String, rounds: int) -> void:
	if multiplayer.get_remote_sender_id() != 1:
		return
	Net.rounds_to_win = rounds
	match_node.rounds_to_win = rounds
	_rebuild_map(server_map)
	_welcomed = true
	_rpc_client_ready.rpc_id(1)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_client_ready() -> void:
	if not multiplayer.is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	match_node.sync_peer(id)
	for node_name in _loadouts:
		var lo: Array = _loadouts[node_name]
		if lo.size() >= 3:
			_rpc_apply_loadout.rpc_id(id, str(node_name), str(lo[0]), str(lo[1]), str(lo[2]))


func _on_peer_disconnected(id: int) -> void:
	_names.erase(id)
	_loadouts.erase(str(id))
	var p := players_root.get_node_or_null(str(id))
	if p:
		match_node.announce_event("%s left" % (p as Player).display_name)
		p.queue_free()  # the spawner removes it on every client too
		match_node.server_remove_player(str(id))
		_fill_bots.call_deferred()


func _server_add_player(id: int) -> void:
	# Humans team up first (you and your friend vs the bots); a bot gives up its seat.
	var t := _human_team()
	if match_node.team_count(t) >= Match.TEAM_SIZE:
		_remove_bot(t)
	var spawn: Array = map.spawn_point(t, mini(match_node.team_count(t), 1))
	var data := {
		"id": id,
		"pos": spawn[0],
		"yaw": spawn[1],
		"name": _names.get(id, "Player"),
		"team": t,
	}
	if id == 1:
		var lo := _local_loadout()
		data["loadout"] = lo
		_loadouts[str(id)] = lo
	spawner.spawn(data)


func _humans_on(t: int) -> int:
	var n := 0
	for p in match_node.team_players(t):
		if not p.is_bot:
			n += 1
	return n


func _human_team() -> int:
	if not (Net.fill_bots or Net.solo):
		return match_node.pick_team()  # no bots: split the humans up
	if _humans_on(0) < Match.TEAM_SIZE:
		return 0
	return 1


# --- loadout sync (lobby only) ---------------------------------------------------

func _local_loadout() -> Array:
	var s := get_node_or_null("/root/Settings")
	if s != null:
		return [str(s.loadout_primary), str(s.loadout_secondary), str(s.loadout_tactical)]
	return ["carbine", "pistol", "smoke"]


func _on_settings_changed() -> void:
	if match_node == null or match_node.phase != Match.Phase.LOBBY:
		return
	var lo := _local_loadout()
	if lo != _last_local_loadout:
		_last_local_loadout = lo
		set_local_loadout(str(lo[0]), str(lo[1]), str(lo[2]))


## Apply a loadout change for the local player while in the Lobby.
func set_local_loadout(primary_id: String, secondary_id: String, tactical_id: String) -> void:
	if match_node == null or match_node.phase != Match.Phase.LOBBY:
		return
	if multiplayer.is_server():
		_apply_player_loadout("1", primary_id, secondary_id, tactical_id)
	elif Net.is_online():
		_rpc_set_loadout.rpc_id(1, primary_id, secondary_id, tactical_id)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_set_loadout(primary_id: String, secondary_id: String, tactical_id: String) -> void:
	if not multiplayer.is_server() or match_node.phase != Match.Phase.LOBBY:
		return
	var id := multiplayer.get_remote_sender_id()
	_apply_player_loadout(str(id), primary_id, secondary_id, tactical_id)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_apply_loadout(node_name: String, primary_id: String, secondary_id: String, tactical_id: String) -> void:
	if multiplayer.get_remote_sender_id() != 1:
		return
	var p := players_root.get_node_or_null(node_name) as Player
	if p == null:
		return
	if p.has_method(&"set_loadout"):
		p.call(&"set_loadout", primary_id, secondary_id, tactical_id)
	else:
		p.set_meta("loadout", [primary_id, secondary_id, tactical_id])


func _apply_player_loadout(node_name: String, primary_id: String, secondary_id: String, tactical_id: String) -> void:
	var p := players_root.get_node_or_null(node_name) as Player
	if p == null:
		return
	var p_id := primary_id if not primary_id.is_empty() else "carbine"
	var s_id := secondary_id if not secondary_id.is_empty() else "pistol"
	var t_id := tactical_id if not tactical_id.is_empty() else "smoke"
	var lo := [p_id, s_id, t_id]
	_loadouts[node_name] = lo
	if p.has_method(&"set_loadout"):
		p.call(&"set_loadout", p_id, s_id, t_id)
	if Net.is_online():
		_rpc_apply_loadout.rpc(node_name, p_id, s_id, t_id)


# --- bots (host only) -------------------------------------------------------------

## Top both teams up to 2 with bots.
func _fill_bots() -> void:
	if not multiplayer.is_server() or not is_inside_tree():
		return
	if not (Net.fill_bots or Net.solo):
		return
	for t in 2:
		while match_node.team_count(t) + _pending_bots(t) < Match.TEAM_SIZE:
			_add_bot(t)
	_assign_bot_roles.call_deferred()


var _pending := {0: 0, 1: 0}   # bots spawned but not registered with the match yet

func _pending_bots(t: int) -> int:
	return _pending[t]


func _add_bot(t: int) -> void:
	_bot_serial += 1
	var bot_name := "Bot"
	for n in BOT_NAMES:
		if not _bot_names_used.has(n):
			bot_name = n
			break
	_bot_names_used[bot_name] = true
	var spawn: Array = map.spawn_point(t, mini(match_node.team_count(t) + _pending[t], 1))
	_pending[t] += 1
	spawner.spawn({"id": 1, "node": "Bot%d" % _bot_serial, "bot": true, "pos": spawn[0], "yaw": spawn[1],
		"name": bot_name + " (bot)", "team": t})


func _remove_bot(t: int) -> void:
	for p in match_node.team_players(t):
		if p.is_bot:
			_bot_names_used.erase(p.display_name.trim_suffix(" (bot)"))
			match_node.server_remove_player(str(p.name))
			p.queue_free()
			return


## Bot alone with humans: sticks with them. Two bots: one holds, one flanks.
func _assign_bot_roles() -> void:
	for t in 2:
		var first := true
		for p in match_node.team_players(t):
			if not p.is_bot or not p.has_node("Brain"):
				continue
			var brain := p.get_node("Brain") as BotBrain
			var all_bots := _humans_on(t) == 0
			brain.role = "flanker" if (all_bots and not first) else "anchor"
			first = false


## Runs on every computer when the host spawns a player.
func _spawn_player(data: Dictionary) -> Node:
	var p: Player = PLAYER_SCENE.instantiate()
	var id: int = data.id
	p.is_bot = data.get("bot", false)
	p.name = data.get("node", str(id))
	p.display_name = data.name
	p.position = data.pos
	p.rotation.y = data.yaw
	p.is_local = id == multiplayer.get_unique_id() and not p.is_bot
	p.set_multiplayer_authority(id)
	p.set_meta("team", data.get("team", 0))
	if data.has("loadout"):
		p.set_meta("loadout", data["loadout"])
	if p.is_bot and multiplayer.is_server():
		var brain := BotBrain.new()
		brain.name = "Brain"
		p.add_child(brain)
	p.ready.connect(_on_player_ready.bind(p), CONNECT_ONE_SHOT)
	return p


func _on_player_ready(p: Player) -> void:
	if p.has_meta("loadout"):
		var lo: Variant = p.get_meta("loadout")
		if lo is Array and lo.size() >= 3 and p.has_method(&"set_loadout"):
			p.call(&"set_loadout", str(lo[0]), str(lo[1]), str(lo[2]))
	if p.is_local and hud.has_method(&"set_player"):
		hud.call(&"set_player", p)
	if multiplayer.is_server():
		if p.is_bot:
			var t: int = p.get_meta("team", 0)
			_pending[t] = maxi(_pending[t] - 1, 0)
			(p.get_node("Brain") as BotBrain).setup(p, match_node, Net.bot_level)
		match_node.server_add_player(p)
		if p.is_bot:
			_assign_bot_roles()
	else:
		match_node.call("_apply_local")
		if p.is_local:
			if _welcomed:
				_rpc_client_ready.rpc_id(1)
			var lo := _local_loadout()
			if match_node.phase == Match.Phase.LOBBY and lo.size() >= 3:
				_rpc_set_loadout.rpc_id(1, str(lo[0]), str(lo[1]), str(lo[2]))
