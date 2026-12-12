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
var _names := {}   # peer id -> display name (humans only)
var _bot_serial := 0
var _bot_names_used := {}
var _start_held := 0.0


func _ready() -> void:
	map = RangeMap.new() if Net.map_name == "range" else CinderYard.new()
	map.name = "Map"
	add_child(map)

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
	add_child(match_node)

	hud = CanvasLayer.new()
	hud.set_script(HUD_SCRIPT)
	add_child(hud)
	hud.call("set_match", match_node)

	if Net.start_pending() != OK:
		return  # Net already sent us back to the menu with a message

	var pause := CanvasLayer.new()
	pause.set_script(PAUSE_SCRIPT)
	add_child(pause)

	if multiplayer.is_server():
		multiplayer.peer_connected.connect(_on_peer_connected)
		multiplayer.peer_disconnected.connect(_on_peer_disconnected)
		_names[1] = Net.player_name
		_server_add_player(1)
		match_node.team_changed.connect(_assign_bot_roles)
		_fill_bots.call_deferred()
		if Net.solo:
			_solo_autostart()
	else:
		multiplayer.connected_to_server.connect(func():
			_rpc_hello.rpc_id(1, Net.player_name, Net.version()))


func _process(delta: float) -> void:
	var lines := []
	if Net.solo:
		lines.append("Solo vs bots (%s)" % Net.bot_level)
	elif multiplayer.is_server():
		lines.append("Hosting  ·  " + ", ".join(Net.local_ips()))
	if players_root.get_child_count() == 0:
		lines.append("Connecting...")
	hud.call("set_status", "\n".join(lines))
	_lobby_controls(delta)


## Lobby: anyone can switch team; the host holds Start to begin.
func _lobby_controls(delta: float) -> void:
	if match_node.phase != Match.Phase.LOBBY or _paused():
		_start_held = 0.0
		hud.call("set_start_progress", 0.0)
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
	hud.call("set_start_progress", _start_held / START_HOLD)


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


@rpc("any_peer", "call_remote", "reliable")
func _rpc_hello(player_name: String, version: String) -> void:
	if not multiplayer.is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	if version != Net.version():
		_rpc_kicked.rpc_id(id, "Version mismatch: host has %s, you have %s." % [Net.version(), version])
		return
	if _names.size() >= Net.MAX_PLAYERS:
		_rpc_kicked.rpc_id(id, "That game is full.")
		return
	_names[id] = player_name.substr(0, 16)
	_server_add_player(id)
	_fill_bots.call_deferred()


@rpc("any_peer", "call_remote", "reliable")
func _rpc_kicked(reason: String) -> void:
	if multiplayer.get_remote_sender_id() == 1:
		Net.leave(reason)


func _on_peer_disconnected(id: int) -> void:
	_names.erase(id)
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
	spawner.spawn({"id": id, "pos": spawn[0], "yaw": spawn[1], "name": _names.get(id, "Player"), "team": t})


func _humans_on(t: int) -> int:
	var n := 0
	for p in match_node.team_players(t):
		if not p.is_bot:
			n += 1
	return n


func _human_team() -> int:
	if not Net.fill_bots:
		return match_node.pick_team()  # no bots: split the humans up
	if _humans_on(0) < Match.TEAM_SIZE:
		return 0
	return 1


# --- bots (host only) -------------------------------------------------------------

## Top both teams up to 2 with bots.
func _fill_bots() -> void:
	if not multiplayer.is_server() or not is_inside_tree():
		return
	if not Net.fill_bots:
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
	if p.is_bot and multiplayer.is_server():
		var brain := BotBrain.new()
		brain.name = "Brain"
		p.add_child(brain)
	p.ready.connect(_on_player_ready.bind(p), CONNECT_ONE_SHOT)
	return p


func _on_player_ready(p: Player) -> void:
	if p.is_local:
		hud.call("set_player", p)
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
