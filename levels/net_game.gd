extends Node3D
## A LAN game. Same scene on the host and on every client.
## The host spawns one player per connected computer (the MultiplayerSpawner
## copies them to everyone) and runs the Match (teams, rounds, score).
## Starts in the LOBBY: warm up, pick teams, and the host holds Start.

const PLAYER_SCENE := preload("res://player/player.tscn")
const HUD_SCRIPT := preload("res://ui/hud.gd")
const PAUSE_SCRIPT := preload("res://ui/pause_menu.gd")
const START_HOLD := 1.0

var players_root: Node3D
var spawner: MultiplayerSpawner
var match_node: Match
var hud: CanvasLayer
var _names := {}   # peer id -> display name
var _start_held := 0.0


func _ready() -> void:
	var map := RangeMap.new()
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
	else:
		multiplayer.connected_to_server.connect(func():
			_rpc_hello.rpc_id(1, Net.player_name, Net.version()))


func _process(delta: float) -> void:
	var lines := []
	if multiplayer.is_server():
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
	if players_root.get_child_count() >= Net.MAX_PLAYERS:
		_rpc_kicked.rpc_id(id, "That game is full.")
		return
	_names[id] = player_name.substr(0, 16)
	_server_add_player(id)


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


func _server_add_player(id: int) -> void:
	# Pick the team first so the player appears at the right spawn straight away.
	var t := match_node.pick_team()
	var spawn: Array = RangeMap.SPAWNS[t * 2 + mini(match_node.team_count(t), 1)]
	spawner.spawn({"id": id, "pos": spawn[0], "yaw": spawn[1], "name": _names.get(id, "Player"), "team": t})


## Runs on every computer when the host spawns a player.
func _spawn_player(data: Dictionary) -> Node:
	var p: Player = PLAYER_SCENE.instantiate()
	var id: int = data.id
	p.name = str(id)
	p.display_name = data.name
	p.position = data.pos
	p.rotation.y = data.yaw
	p.is_local = id == multiplayer.get_unique_id()
	p.set_multiplayer_authority(id)
	p.set_meta("team", data.get("team", 0))
	p.ready.connect(_on_player_ready.bind(p), CONNECT_ONE_SHOT)
	return p


func _on_player_ready(p: Player) -> void:
	if p.is_local:
		hud.call("set_player", p)
	if multiplayer.is_server():
		match_node.server_add_player(p)
	else:
		match_node.call("_apply_local")
