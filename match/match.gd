class_name Match
extends Node
## 2v2 elimination rounds. The host runs all of this and sends the state to
## everyone else a few times a second.
##
## LOBBY      warm-up: run around, pick teams, the host starts the match
## COUNTDOWN  5 s at your spawn: look around, can't move
## LIVE       last team with someone still standing wins the round.
##            Getting shot to 0 puts you DOWN (revivable), not dead.
##            If your whole team is down at once, you lose the round.
##            Time runs out -> more players up wins, then more total health.
## ROUND_OVER 5 s, then the next round (everyone back at full health/ammo)
## MATCH_OVER first team to 4 rounds wins; back to the lobby after 8 s

signal state_changed
signal team_changed   ## host: someone switched team (bots may need new roles)
signal event(text: String)
signal announcement(text: String, seconds: float)
signal feed_event(data: Dictionary)

enum Phase { LOBBY, COUNTDOWN, LIVE, ROUND_OVER, MATCH_OVER }
const TEAM_NAMES := ["ASH", "RUST"]
const TEAM_SIZE := 2
const TRANSIENT_GROUPS := ["throwables", "smoke_volumes", "frag_dangers", "supply_drops"]

@export var rounds_to_win := 4
@export var countdown_time := 5.0
@export var round_time := 150.0
@export var round_over_time := 5.0
@export var match_over_time := 8.0
@export var lobby_respawn_time := 3.0

var players_root: Node
var phase: int = Phase.LOBBY
var round_num := 0
var score := [0, 0]
var time_left := 0.0
var teams := {}          ## player node name -> team index
var round_winner := -1   ## -1 = draw / none
var match_winner := -1
var round_end_reason := ""
var stats := {}          ## player display_name -> {team, downs, kills, finishes, revives, deaths, damage, headshots}

var _phase_timer := 0.0
var _sync_timer := 0.0
var _bleed_sync := 0.0
var _spawn_seqs := {}    ## player node name -> int
var _last_spectate: Player = null


func _ready() -> void:
	add_to_group("match")


func _player(name_: String) -> Player:
	if players_root == null:
		return null
	return players_root.get_node_or_null(name_) as Player


func all_players() -> Array[Player]:
	var out: Array[Player] = []
	if players_root == null:
		return out
	for c in players_root.get_children():
		if c is Player and not c.is_queued_for_deletion():
			out.append(c)
	return out


func team_players(t: int) -> Array[Player]:
	var out: Array[Player] = []
	for p in all_players():
		if teams.get(str(p.name), -1) == t:
			out.append(p)
	return out


func team_count(t: int) -> int:
	return team_players(t).size()


func can_start() -> bool:
	return team_count(0) > 0 and team_count(1) > 0


# --- host: players coming and going -----------------------------------------------

## The team with fewer players (ASH first).
func pick_team() -> int:
	var t := 0 if team_count(0) <= team_count(1) else 1
	if team_count(t) >= TEAM_SIZE:
		t = 1 - t
	return t


## The player is already standing at its team spawn (see NetGame), so no
## respawn here: a message to a player the client hasn't spawned yet would be lost.
func server_add_player(p: Player) -> void:
	var t: int = p.get_meta("team", pick_team())
	teams[str(p.name)] = t
	p.set_team(t)
	p.health.allow_downed = phase != Phase.LOBBY
	p.health.died.connect(func(_f): _on_player_died(p))
	_ensure_stat(p.display_name, t)
	if phase in [Phase.COUNTDOWN, Phase.LIVE, Phase.ROUND_OVER]:
		# Joined mid-round: watch until the next round.
		p.health.kill()
	_send_state(true)


func server_remove_player(name_: String) -> void:
	var p := _player(name_)
	teams.erase(name_)
	_spawn_seqs.erase(name_)
	if phase == Phase.LOBBY and p != null:
		var shared := all_players().any(func(other): return other != p and other.display_name == p.display_name)
		if not shared:
			stats.erase(p.display_name)
	_send_state(true)


func server_switch_team(p: Player) -> void:
	if phase != Phase.LOBBY:
		return
	var t: int = 1 - teams.get(str(p.name), 0)
	if team_count(t) >= TEAM_SIZE:
		# Full: trade places with a bot on that team, if there is one.
		var bot: Player = null
		for m in team_players(t):
			if m.is_bot:
				bot = m
		if bot == null:
			announce_event("%s is full" % TEAM_NAMES[t])
			return
		teams[str(bot.name)] = 1 - t
		bot.set_team(1 - t)
		_ensure_stat(bot.display_name, 1 - t)
	teams[str(p.name)] = t
	p.set_team(t)
	_ensure_stat(p.display_name, t)
	for m in all_players():
		_respawn(m)
	team_changed.emit()
	_send_state(true)


func server_start_match() -> void:
	if phase != Phase.LOBBY:
		return
	if not can_start():
		announce_event("Need at least one player on each team")
		return
	score = [0, 0]
	round_num = 0
	match_winner = -1
	round_end_reason = ""
	_reset_stats()
	_start_round()


## Host: return an active match cleanly to the lobby warm-up.
func server_end_match() -> void:
	if not multiplayer.is_server() or phase == Phase.LOBBY:
		return
	_back_to_lobby()


# --- host: round flow ----------------------------------------------------------------

func _start_round() -> void:
	_cleanup_transient()
	round_num += 1
	round_winner = -1
	round_end_reason = ""
	phase = Phase.COUNTDOWN
	_phase_timer = countdown_time
	time_left = round_time
	for p in all_players():
		p.health.allow_downed = true
		_respawn(p)
	_announce("ROUND %d" % round_num, countdown_time)
	_send_state(true)


func _physics_process(delta: float) -> void:
	if not multiplayer.is_server() or players_root == null:
		return
	_sync_timer -= delta
	match phase:
		Phase.COUNTDOWN:
			_phase_timer -= delta
			if _phase_timer <= 0.0:
				phase = Phase.LIVE
				_announce("FIGHT", 1.2)
				_send_state(true)
		Phase.LIVE:
			time_left -= delta
			_bleed(delta)
			_check_round_end()
		Phase.ROUND_OVER:
			_phase_timer -= delta
			if _phase_timer <= 0.0:
				if score[0] >= rounds_to_win or score[1] >= rounds_to_win:
					phase = Phase.MATCH_OVER
					match_winner = 0 if score[0] > score[1] else 1
					_phase_timer = match_over_time
					_announce("%s WINS THE MATCH  %d - %d" % [TEAM_NAMES[match_winner], score[0], score[1]], match_over_time)
					_send_state(true)
				elif not can_start():
					_back_to_lobby()
					_announce("Not enough players — returning to lobby", 3.5)
					announce_event("Not enough players — returning to lobby")
				else:
					_start_round()
		Phase.MATCH_OVER:
			_phase_timer -= delta
			if _phase_timer <= 0.0:
				_back_to_lobby()
	if _sync_timer <= 0.0:
		_send_state()


func _bleed(delta: float) -> void:
	_bleed_sync -= delta
	var send := _bleed_sync <= 0.0
	if send:
		_bleed_sync = 0.5
	for p in all_players():
		if p.health.downed:
			p.health.bleed(Health.BLEED_PER_SEC * delta)
			if p.health.dead:
				announce_event("%s bled out" % p.display_name)
				announce_feed("bleedout", p)
				record_stat(p.display_name, "deaths", 1)
			elif send:
				p._broadcast_health()


func _check_round_end() -> void:
	var up := [0, 0]
	var members := [0, 0]
	for p in all_players():
		var t: int = teams.get(str(p.name), -1)
		if t < 0:
			continue
		members[t] += 1
		if p.health.is_up():
			up[t] += 1
	if members[0] == 0 or members[1] == 0:
		if members[0] == 0 and members[1] == 0:
			_end_round(-1, "draw")
		else:
			var empty := 0 if members[0] == 0 else 1
			_end_round(1 - empty, "forfeit")
		return
	var out0: bool = members[0] > 0 and up[0] == 0
	var out1: bool = members[1] > 0 and up[1] == 0
	if out0 or out1:
		# Nobody left standing to revive: the downed players are done too.
		for p in all_players():
			var t: int = teams.get(str(p.name), -1)
			if p.health.downed and ((t == 0 and out0) or (t == 1 and out1)):
				p.health.kill()
				record_stat(p.display_name, "deaths", 1)
		if out0 and out1:
			_end_round(-1, "draw")
		else:
			_end_round(1 if out0 else 0, "elimination")
	elif time_left <= 0.0:
		var w := _timeout_winner(up)
		_end_round(w, "draw" if w < 0 else "timeout")


func _timeout_winner(up: Array) -> int:
	if up[0] != up[1]:
		return 0 if up[0] > up[1] else 1
	var hp := [0.0, 0.0]
	for p in all_players():
		var t: int = teams.get(str(p.name), -1)
		if t >= 0 and p.health.is_up():
			hp[t] += p.health.hp
	if absf(hp[0] - hp[1]) < 0.5:
		return -1
	return 0 if hp[0] > hp[1] else 1


func _end_round(winner: int, reason := "") -> void:
	round_winner = winner
	round_end_reason = reason if reason != "" else ("draw" if winner < 0 else "elimination")
	if winner >= 0:
		score[winner] += 1
		_announce("%s WINS THE ROUND" % TEAM_NAMES[winner], round_over_time)
	else:
		_announce("DRAW", round_over_time)
	phase = Phase.ROUND_OVER
	_phase_timer = round_over_time
	_send_state(true)


func _back_to_lobby() -> void:
	_cleanup_transient()
	phase = Phase.LOBBY
	score = [0, 0]
	round_num = 0
	round_winner = -1
	match_winner = -1
	time_left = 0.0
	round_end_reason = ""
	for p in all_players():
		p.health.allow_downed = false
		_respawn(p)
		p.combat.refill()
	_reset_stats()
	_send_state(true)


func _cleanup_transient() -> void:
	var tree := get_tree()
	if tree == null:
		return
	for grp in TRANSIENT_GROUPS:
		for node in tree.get_nodes_in_group(grp):
			if is_instance_valid(node) and not node.is_queued_for_deletion():
				node.queue_free()


func _on_player_died(p: Player) -> void:
	if phase == Phase.LOBBY:
		await get_tree().create_timer(lobby_respawn_time).timeout
		if is_instance_valid(p) and phase == Phase.LOBBY and p.health.dead:
			_respawn(p)


func _respawn(p: Player) -> void:
	var t: int = teams.get(str(p.name), 0)
	var mates := team_players(t)
	var slot := mates.find(p)
	var map := get_tree().get_first_node_in_group("map") as GameMap
	if map == null:
		p.health.reset()
		return
	var spawn: Array = map.spawn_point(t, clampi(slot, 0, 1))
	var seq := _next_spawn_seq(p)
	var has_seq := _respawn_has_seq(p)
	var owner_id := p.get_multiplayer_authority()
	# Send respawn_at BEFORE health.reset() so clients always arrive at spawn with full ammo
	# before receiving the revived health state on reliable channel 0.
	if owner_id == multiplayer.get_unique_id():
		if has_seq:
			p.call(&"respawn_at", spawn[0], spawn[1], seq)
		else:
			p.respawn_at(spawn[0], spawn[1])
	else:
		_snap_puppet(p, spawn[0], spawn[1])
		if has_seq:
			p.rpc_id(owner_id, &"respawn_at", spawn[0], spawn[1], seq)
		else:
			p.respawn_at.rpc_id(owner_id, spawn[0], spawn[1])
	p.health.reset()


func _next_spawn_seq(p: Player) -> int:
	if p.has_method(&"next_spawn_seq"):
		return int(p.call(&"next_spawn_seq"))
	var key := str(p.name)
	var seq := int(_spawn_seqs.get(key, 0)) + 1
	_spawn_seqs[key] = seq
	return seq


func _respawn_has_seq(p: Player) -> bool:
	for m in p.get_method_list():
		if m.name == "respawn_at":
			return m.args.size() >= 3
	return false


func _snap_puppet(p: Player, pos: Vector3, yaw: float) -> void:
	p.global_position = pos
	p.velocity = Vector3.ZERO
	p.net_pos = pos
	p.net_vel = Vector3.ZERO
	p.look_yaw = yaw
	p.look_pitch = 0.0
	p.net_body_yaw = yaw
	p.body.rotation.y = yaw
	p.interact_progress = 0.0
	p.interact_target = null
	p.combat.refill()
	if p.stance == Player.Stance.CROUCH:
		p._set_stance(Player.Stance.STAND)


# --- host-authoritative stats ----------------------------------------------------

func _blank_stat(t: int) -> Dictionary:
	return {
		"team": t,
		"downs": 0,
		"kills": 0,
		"finishes": 0,
		"revives": 0,
		"deaths": 0,
		"damage": 0.0,
		"headshots": 0,
	}


func _ensure_stat(player_name: String, t: int) -> void:
	if stats.has(player_name):
		if t >= 0:
			stats[player_name]["team"] = t
	else:
		stats[player_name] = _blank_stat(t)


func _reset_stats() -> void:
	stats.clear()
	for p in all_players():
		var t: int = teams.get(str(p.name), p.team)
		stats[p.display_name] = _blank_stat(t)


## Record damage dealt by an attacker to an enemy victim during a live round.
func record_damage(attacker: Player, victim: Player, amount: float, is_head: bool) -> void:
	if not multiplayer.is_server() or phase != Phase.LIVE:
		return
	if attacker == null or victim == null or attacker == victim or amount <= 0.0:
		return
	if attacker.team >= 0 and attacker.team == victim.team:
		return
	record_stat(attacker.display_name, "damage", amount)
	if is_head:
		record_stat(attacker.display_name, "headshots", 1)


## Increment a stat counter for a player during a live round (host only).
func record_stat(player_name: String, key: String, delta: float = 1.0) -> void:
	if not multiplayer.is_server() or phase != Phase.LIVE:
		return
	var resolved := player_name
	if not stats.has(resolved):
		var by_node := _player(resolved)
		if by_node != null:
			resolved = by_node.display_name
	if not stats.has(resolved):
		var t := -1
		for p in all_players():
			if p.display_name == resolved:
				t = teams.get(str(p.name), p.team)
				break
		stats[resolved] = _blank_stat(t)
	var entry: Dictionary = stats[resolved]
	if key == "damage":
		entry[key] = float(entry.get(key, 0.0)) + delta
	else:
		entry[key] = int(entry.get(key, 0)) + int(delta)


## Record a combat/revive event into stats (during LIVE) and emit structured feed_event.
func record_hit_event(arg0: Variant, arg1: Variant = null, arg2: Variant = null, weapon_id: String = "", is_head: bool = false) -> void:
	var kind := ""
	var actor: Player = null
	var target: Player = null
	if arg0 is String:
		kind = arg0
		actor = arg1 as Player
		target = arg2 as Player
	elif arg0 is Player:
		actor = arg0 as Player
		target = arg1 as Player
		var was_downed := bool(arg2)
		if target != null:
			if target.health.dead and was_downed:
				kind = "finish"
			elif target.health.dead:
				kind = "kill"
			elif target.health.downed and not was_downed:
				kind = "down"
	if kind.is_empty():
		return
	if multiplayer.is_server() and phase == Phase.LIVE:
		match kind:
			"down", "downed":
				if actor != null:
					record_stat(actor.display_name, "downs", 1)
			"finish", "finished":
				if actor != null:
					record_stat(actor.display_name, "finishes", 1)
					record_stat(actor.display_name, "kills", 1)
				if target != null:
					record_stat(target.display_name, "deaths", 1)
			"kill", "killed":
				if actor != null:
					record_stat(actor.display_name, "kills", 1)
				if target != null:
					record_stat(target.display_name, "deaths", 1)
			"revive", "revived":
				if actor != null:
					record_stat(actor.display_name, "revives", 1)
	announce_feed(kind, actor, target, weapon_id, is_head)


# --- state to everyone -----------------------------------------------------------

func _state() -> Dictionary:
	return {
		"phase": phase,
		"round": round_num,
		"score": score,
		"time": time_left,
		"teams": teams,
		"rw": round_winner,
		"mw": match_winner,
		"rw_reason": round_end_reason,
		"stats": stats,
	}


func _send_state(reliable := false) -> void:
	_sync_timer = 0.5
	_apply_local()
	if Net.is_online():
		var st := _state()
		if reliable:
			_rpc_state_reliable.rpc(st)
		else:
			_rpc_state.rpc(st)


## Host -> newly ready peer: send full reliable match state and every player's health.
func sync_peer(peer_id: int) -> void:
	if not multiplayer.is_server() or not Net.is_online():
		return
	_rpc_state_reliable.rpc_id(peer_id, _state())
	for p in all_players():
		if p.has_method(&"sync_health_to"):
			p.call(&"sync_health_to", peer_id)
		else:
			p.rpc_id(peer_id, &"_rpc_health_state", p.health.hp, p.health.dead, p.health.downed)


@rpc("any_peer", "call_remote", "unreliable_ordered")
func _rpc_state(st: Dictionary) -> void:
	if multiplayer.get_remote_sender_id() != 1:
		return
	phase = st.phase
	round_num = st.round
	score = st.score
	time_left = st.time
	teams = st.teams
	round_winner = st.rw
	match_winner = st.mw
	round_end_reason = str(st.get("rw_reason", ""))
	stats = st.get("stats", {})
	_apply_local()


@rpc("any_peer", "call_remote", "reliable")
func _rpc_state_reliable(st: Dictionary) -> void:
	_rpc_state(st)


func _apply_local() -> void:
	for p in all_players():
		var t: int = teams.get(str(p.name), -1)
		if p.team != t:
			p.set_team(t)
		p.frozen = phase == Phase.COUNTDOWN
	state_changed.emit()


func _process(delta: float) -> void:
	# Clients count the timer down smoothly between updates.
	if not multiplayer.is_server() and phase == Phase.LIVE:
		time_left = maxf(time_left - delta, 0.0)
	_update_spectate()


## Player currently viewed by the local camera (local player or living teammate when spectating).
func spectate_target() -> Player:
	var me := get_tree().get_first_node_in_group("local_player") as Player
	if me == null:
		return null
	if me.is_dead and phase in [Phase.LIVE, Phase.ROUND_OVER, Phase.COUNTDOWN]:
		for p in team_players(me.team):
			if p != me and not p.is_dead:
				return p
	return me


## While you're dead in a round, watch a teammate who's still alive.
func _update_spectate() -> void:
	var watch := spectate_target()
	if watch == null:
		return
	if not watch.camera.current:
		watch.camera.current = true
	if watch != _last_spectate:
		if is_instance_valid(_last_spectate) and _last_spectate.has_method(&"set_audio_listener_active"):
			_last_spectate.call(&"set_audio_listener_active", false)
		if watch.has_method(&"set_audio_listener_active"):
			watch.call(&"set_audio_listener_active", true)
		else:
			var audio := get_node_or_null("/root/Audio")
			if audio != null and audio.has_method(&"set_listener_target"):
				audio.call(&"set_listener_target", watch)
		_last_spectate = watch


# --- events and announcements ---------------------------------------------------

func announce_event(text: String) -> void:
	event.emit(text)
	if multiplayer.is_server() and Net.is_online():
		_rpc_event.rpc(text)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_event(text: String) -> void:
	if multiplayer.get_remote_sender_id() == 1:
		event.emit(text)


## Emit a structured killfeed event to the host and all connected peers.
func announce_feed(kind: String, actor: Player, target: Player = null, weapon_id: String = "", is_head: bool = false) -> void:
	var data := {
		"kind": kind,
		"actor": actor.display_name if actor else "",
		"actor_team": actor.team if actor else -1,
		"target": target.display_name if target else "",
		"target_team": target.team if target else -1,
		"weapon": weapon_id,
		"head": is_head,
	}
	feed_event.emit(data)
	if multiplayer.is_server() and Net.is_online():
		_rpc_feed_event.rpc(data)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_feed_event(data: Dictionary) -> void:
	if multiplayer.get_remote_sender_id() == 1:
		feed_event.emit(data)


func _announce(text: String, seconds: float) -> void:
	announcement.emit(text, seconds)
	if multiplayer.is_server() and Net.is_online():
		_rpc_announce.rpc(text, seconds)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_announce(text: String, seconds: float) -> void:
	if multiplayer.get_remote_sender_id() == 1:
		announcement.emit(text, seconds)


# --- client requests ---------------------------------------------------------------

func request_switch_team() -> void:
	var me := get_tree().get_first_node_in_group("local_player") as Player
	if me == null:
		return
	if multiplayer.is_server():
		server_switch_team(me)
	else:
		_rpc_switch_team.rpc_id(1)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_switch_team() -> void:
	if not multiplayer.is_server():
		return
	var p := _player(str(multiplayer.get_remote_sender_id()))
	if p:
		server_switch_team(p)
