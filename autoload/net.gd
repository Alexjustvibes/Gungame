extends Node
## Net (autoload): LAN games over ENet, plus automatic host discovery.
##
## How a LAN game works:
##  - The HOST runs the match (it's the server and a player at the same time).
##    It decides every hit and owns everyone's health, so nobody can fake damage.
##  - Each player moves their own character and sends their position/aim to the
##    others (smooth on a home network, no waiting for the host to echo it back).
##  - While hosting, the game shouts "there's a game here" on the LAN about
##    once a second. The Join screen listens for that, so nobody types an IP.

signal hosts_changed
signal status_changed(text: String)

const GAME_PORT := 7777
const DISCOVERY_PORT := 7778
const MAX_PLAYERS := 4
const BEACON_INTERVAL := 1.0
const HOST_TIMEOUT := 3.5
const MENU_SCENE := "res://ui/main_menu.tscn"
const GAME_SCENE := "res://levels/net_game.tscn"
const GAME_ID := "gungame"

var player_name := "Player"
## Tests: keep all traffic on 127.0.0.1 so no firewall prompt appears.
var loopback_only := false
var fill_bots := true          ## host: bots take any empty slots
var bot_level := "normal"      ## easy / normal / hard
var solo := false              ## "Play vs bots": no network at all
var map_name := "yard"         ## "yard" (Cinder Yard), "sluice" (Sluiceway), or "range" (test range)
var rounds_to_win := 4
## "ip" -> {ip, port, name, players, max, version, seen, map, bot_level, fill_bots, rounds_to_win}
var found_hosts := {}
var last_error := ""

var _mode := ""          # "host" or "join", consumed when the game scene loads
var _join_ip := ""
var _beacon: PacketPeerUDP
var _beacon_timer := 0.0
var _listener: PacketPeerUDP
var _clock := 0.0
var _my_ips: Array[String] = []


func _ready() -> void:
	if "--selftest" in OS.get_cmdline_user_args():
		_selftest.call_deferred()
	multiplayer.connection_failed.connect(func(): leave("Couldn't connect to that game."))
	multiplayer.server_disconnected.connect(func(): leave("The host left the game."))
	_load_settings()


func version() -> String:
	return str(ProjectSettings.get_setting("application/config/version", "dev"))


func is_online() -> bool:
	return multiplayer.multiplayer_peer != null \
		and not (multiplayer.multiplayer_peer is OfflineMultiplayerPeer)


# --- starting and leaving ----------------------------------------------------

func host() -> void:
	_mode = "host"
	solo = false
	stop_discovery()
	get_tree().change_scene_to_file(GAME_SCENE)


## You + bots, nothing on the network (no firewall prompt).
func play_solo() -> void:
	_mode = "solo"
	solo = true
	stop_discovery()
	get_tree().change_scene_to_file(GAME_SCENE)


func join(ip: String) -> void:
	var clean := ip.strip_edges()
	if clean.is_empty():
		last_error = "Enter a host IP address."
		status_changed.emit(last_error)
		return
	_mode = "join"
	_join_ip = clean
	stop_discovery()
	get_tree().change_scene_to_file(GAME_SCENE)


## Called by the game scene once it's loaded, so the player spawner exists
## before any network traffic arrives.
func start_pending() -> Error:
	var peer := ENetMultiplayerPeer.new()
	var err: Error
	if _mode == "solo":
		multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
		_mode = ""
		return OK
	if _mode == "host":
		if loopback_only:
			peer.set_bind_ip("127.0.0.1")
		err = peer.create_server(GAME_PORT, MAX_PLAYERS - 1)
		if err != OK:
			leave("Couldn't host (is another game already hosting on this computer?)")
			return err
		multiplayer.multiplayer_peer = peer
		_start_beacon()
		status_changed.emit("Hosting on " + ", ".join(local_ips()))
	elif _mode == "join":
		err = peer.create_client(_join_ip, GAME_PORT)
		if err != OK:
			leave("Couldn't reach %s." % _join_ip)
			return err
		multiplayer.multiplayer_peer = peer
		status_changed.emit("Joining %s..." % _join_ip)
	else:
		return ERR_UNCONFIGURED
	_mode = ""
	return OK


func leave(reason := "") -> void:
	last_error = reason
	_stop_beacon()
	if multiplayer.multiplayer_peer:
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	_mode = ""
	solo = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	get_tree().change_scene_to_file(MENU_SCENE)


# --- discovery: host side (beacon) --------------------------------------------

func _start_beacon() -> void:
	_beacon = PacketPeerUDP.new()
	if loopback_only:
		_beacon.bind(0, "127.0.0.1")
	_beacon.set_broadcast_enabled(true)
	_beacon_timer = 0.0


func _stop_beacon() -> void:
	if _beacon:
		_beacon.close()
	_beacon = null


func _send_beacon() -> void:
	var msg := JSON.stringify({
		"g": GAME_ID, "v": version(), "n": player_name, "p": GAME_PORT,
		"c": multiplayer.get_peers().size() + 1, "m": MAX_PLAYERS,
		"mp": map_name, "bl": bot_level, "fb": fill_bots, "rw": rounds_to_win,
	}).to_utf8_buffer()
	for addr in _beacon_targets():
		_beacon.set_dest_address(addr, DISCOVERY_PORT)
		_beacon.put_packet(msg)


func _beacon_targets() -> Array[String]:
	var t: Array[String] = ["127.0.0.1"]  # lets two copies on one PC find each other
	if loopback_only:
		return t
	t.append("255.255.255.255")
	for ip in local_ips():
		var parts := ip.split(".")
		if parts.size() == 4:
			t.append("%s.%s.%s.255" % [parts[0], parts[1], parts[2]])  # home networks are /24
	return t


# --- discovery: joining side (listener) ---------------------------------------

func start_discovery() -> bool:
	stop_discovery()
	found_hosts.clear()
	_my_ips = local_ips()
	_listener = PacketPeerUDP.new()
	var err := _listener.bind(DISCOVERY_PORT, "127.0.0.1" if loopback_only else "*")
	if err != OK:
		_listener = null
		return false
	return true


func stop_discovery() -> void:
	if _listener:
		_listener.close()
	_listener = null


func _poll_discovery() -> void:
	var changed := false
	while _listener.get_available_packet_count() > 0:
		var pkt := _listener.get_packet()
		var ip := _listener.get_packet_ip()
		var data = JSON.parse_string(pkt.get_string_from_utf8())
		if typeof(data) != TYPE_DICTIONARY or data.get("g", "") != GAME_ID:
			continue
		if ip in _my_ips:
			ip = "127.0.0.1"  # a game hosted on this same computer: show it once
		var was := found_hosts.has(ip)
		found_hosts[ip] = {
			"ip": ip, "port": int(data.get("p", GAME_PORT)), "name": str(data.get("n", "?")),
			"players": int(data.get("c", 1)), "max": int(data.get("m", MAX_PLAYERS)),
			"version": str(data.get("v", "?")), "seen": _clock,
			"map": str(data.get("mp", "yard")),
			"bot_level": str(data.get("bl", "normal")),
			"fill_bots": bool(data.get("fb", true)),
			"rounds_to_win": int(data.get("rw", 4)),
		}
		if not was:
			changed = true
	for ip in found_hosts.keys():
		if _clock - found_hosts[ip].seen > HOST_TIMEOUT:
			found_hosts.erase(ip)
			changed = true
	if changed:
		hosts_changed.emit()


func _process(delta: float) -> void:
	_clock += delta
	if _beacon:
		_beacon_timer -= delta
		if _beacon_timer <= 0.0:
			_beacon_timer = BEACON_INTERVAL
			_send_beacon()
	if _listener:
		_poll_discovery()


## This computer's home-network addresses (shown on screen for manual joining).
func local_ips() -> Array[String]:
	var out: Array[String] = []
	for ip in IP.get_local_addresses():
		if ip.contains(":"):
			continue  # skip IPv6
		if ip.begins_with("192.168.") or ip.begins_with("10.") or _is_172_private(ip):
			out.append(ip)
	return out


func _is_172_private(ip: String) -> bool:
	if not ip.begins_with("172."):
		return false
	var parts := ip.split(".")
	if parts.size() < 2:
		return false
	var second := int(parts[1])
	return second >= 16 and second <= 31


# --- self-check -------------------------------------------------------------------

## Run the real build with  -- --selftest  (e.g. Gungame.exe --headless -- --selftest):
## starts a solo match, checks the bots get moving, prints the result and quits.
func _selftest() -> void:
	player_name = "Selftest"
	fill_bots = true
	play_solo()
	var tree := get_tree()
	var t := 0.0
	var bots: Array = []
	var start := {}
	while t < 30.0:
		await tree.create_timer(0.5).timeout
		t += 0.5
		var game := tree.current_scene
		var m := game.get_node_or_null("Match") if game else null
		var players_node := game.get_node_or_null("Players") if game else null
		if m == null or players_node == null or m.phase != Match.Phase.LIVE:
			continue
		if bots.is_empty():
			bots = players_node.get_children().filter(func(p): return p.is_bot)
			for b in bots:
				start[b] = b.global_position
			continue
		var moved := bots.filter(func(b): return is_instance_valid(b) and b.global_position.distance_to(start[b]) > 5.0)
		if moved.size() == bots.size():
			print("SELFTEST PASS: %d bots moving %.1f s into the game" % [bots.size(), t])
			tree.quit(0)
			return
	print("SELFTEST FAIL: bots didn't move (found %d bots)" % bots.size())
	tree.quit(1)


# --- settings ------------------------------------------------------------------

func save_settings() -> void:
	var s := get_node_or_null("/root/Settings")
	if s != null:
		s.player_name = player_name
		s.bot_level = bot_level
		s.fill_bots = fill_bots
		s.map_name = map_name
		s.rounds_to_win = rounds_to_win
		s.save()
		return
	var cfg := ConfigFile.new()
	cfg.load("user://settings.cfg")
	cfg.set_value("player", "name", player_name)
	cfg.set_value("bots", "level", bot_level)
	cfg.set_value("bots", "fill", fill_bots)
	cfg.set_value("match", "map_name", map_name)
	cfg.set_value("match", "rounds_to_win", rounds_to_win)
	cfg.save("user://settings.cfg")


func _load_settings() -> void:
	var s := get_node_or_null("/root/Settings")
	if s != null:
		player_name = s.player_name
		bot_level = s.bot_level
		fill_bots = s.fill_bots
		map_name = s.map_name
		rounds_to_win = s.rounds_to_win
		return
	var cfg := ConfigFile.new()
	if cfg.load("user://settings.cfg") == OK:
		player_name = str(cfg.get_value("player", "name", player_name))
		bot_level = str(cfg.get_value("bots", "level", bot_level))
		fill_bots = bool(cfg.get_value("bots", "fill", fill_bots))
		map_name = str(cfg.get_value("match", "map_name", map_name))
		rounds_to_win = int(cfg.get_value("match", "rounds_to_win", rounds_to_win))
