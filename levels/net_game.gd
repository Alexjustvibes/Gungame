extends Node3D
## A LAN game. Same scene on the host and on every client.
## The host spawns one player per connected computer (the MultiplayerSpawner
## copies them to everyone), hands each player to its owner, and respawns
## people 3 seconds after they go down.
## (Teams, rounds and the downed/revive state come in the next step.)

const PLAYER_SCENE := preload("res://player/player.tscn")
const HUD_SCRIPT := preload("res://ui/hud.gd")
const PAUSE_SCRIPT := preload("res://ui/pause_menu.gd")
const RESPAWN_TIME := 3.0

var players_root: Node3D
var spawner: MultiplayerSpawner
var hud: CanvasLayer
var _slots := {}   # peer id -> spawn slot index
var _names := {}   # peer id -> display name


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

	hud = CanvasLayer.new()
	hud.set_script(HUD_SCRIPT)
	add_child(hud)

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


func _process(_delta: float) -> void:
	var lines := []
	if multiplayer.is_server():
		lines.append("Hosting  ·  " + ", ".join(Net.local_ips()))
	for p in players_root.get_children():
		var pl := p as Player
		lines.append("%s%s   %d HP" % [pl.display_name, "  (you)" if pl.is_local else "", int(pl.health.hp)])
	if players_root.get_child_count() == 0:
		lines.append("Connecting...")
	hud.call("set_status", "\n".join(lines))


# --- host side -------------------------------------------------------------------

func _on_peer_connected(_id: int) -> void:
	# Wait for the newcomer's hello (name + version) before giving them a player.
	pass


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
	_slots.erase(id)
	_names.erase(id)
	var p := players_root.get_node_or_null(str(id))
	if p:
		p.queue_free()  # the spawner removes it on every client too


func _server_add_player(id: int) -> void:
	var slot := 0
	while slot in _slots.values():
		slot += 1
	_slots[id] = slot
	var spawn: Array = RangeMap.SPAWNS[slot % RangeMap.SPAWNS.size()]
	spawner.spawn({"id": id, "pos": spawn[0], "yaw": spawn[1], "name": _names.get(id, "Player")})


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
	p.ready.connect(_on_player_ready.bind(p), CONNECT_ONE_SHOT)
	return p


func _on_player_ready(p: Player) -> void:
	if p.is_local:
		hud.call("set_player", p)
	if multiplayer.is_server():
		p.health.died.connect(func(_f): _server_respawn_later(p))


func _server_respawn_later(p: Player) -> void:
	await get_tree().create_timer(RESPAWN_TIME).timeout
	if not is_instance_valid(p):
		return
	var id := p.get_multiplayer_authority()
	var spawn: Array = RangeMap.SPAWNS[_slots.get(id, 0) % RangeMap.SPAWNS.size()]
	p.health.reset()
	if id == multiplayer.get_unique_id():
		p.respawn_at(spawn[0], spawn[1])
	else:
		p.respawn_at.rpc_id(id, spawn[0], spawn[1])
