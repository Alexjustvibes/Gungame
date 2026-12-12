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

enum Phase { LOBBY, COUNTDOWN, LIVE, ROUND_OVER, MATCH_OVER }
const TEAM_NAMES := ["ASH", "RUST"]
const TEAM_SIZE := 2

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

var _phase_timer := 0.0
var _sync_timer := 0.0
var _bleed_sync := 0.0


func _ready() -> void:
	add_to_group("match")


func _player(name_: String) -> Player:
	return players_root.get_node_or_null(name_) as Player


func all_players() -> Array[Player]:
	var out: Array[Player] = []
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
	if phase in [Phase.COUNTDOWN, Phase.LIVE, Phase.ROUND_OVER]:
		# Joined mid-round: watch until the next round.
		await get_tree().create_timer(0.5).timeout
		if is_instance_valid(p):
			p.health.kill()
	_send_state()


func server_remove_player(name_: String) -> void:
	teams.erase(name_)
	_send_state()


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
	teams[str(p.name)] = t
	p.set_team(t)
	for m in all_players():
		_respawn(m)
	team_changed.emit()
	_send_state()


func server_start_match() -> void:
	if phase != Phase.LOBBY:
		return
	if not can_start():
		announce_event("Need at least one player on each team")
		return
	score = [0, 0]
	round_num = 0
	match_winner = -1
	_start_round()


# --- host: round flow ----------------------------------------------------------------

func _start_round() -> void:
	round_num += 1
	round_winner = -1
	phase = Phase.COUNTDOWN
	_phase_timer = countdown_time
	time_left = round_time
	for p in all_players():
		p.health.allow_downed = true
		_respawn(p)
	_announce("ROUND %d" % round_num, countdown_time)
	_send_state()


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
				_send_state()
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
					_send_state()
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
	var out0: bool = members[0] > 0 and up[0] == 0
	var out1: bool = members[1] > 0 and up[1] == 0
	if out0 or out1:
		# Nobody left standing to revive: the downed players are done too.
		for p in all_players():
			var t: int = teams.get(str(p.name), -1)
			if p.health.downed and ((t == 0 and out0) or (t == 1 and out1)):
				p.health.kill()
		if out0 and out1:
			_end_round(-1)
		else:
			_end_round(1 if out0 else 0)
	elif time_left <= 0.0:
		_end_round(_timeout_winner(up))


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


func _end_round(winner: int) -> void:
	round_winner = winner
	if winner >= 0:
		score[winner] += 1
		_announce("%s WINS THE ROUND" % TEAM_NAMES[winner], round_over_time)
	else:
		_announce("DRAW", round_over_time)
	phase = Phase.ROUND_OVER
	_phase_timer = round_over_time
	_send_state()


func _back_to_lobby() -> void:
	phase = Phase.LOBBY
	score = [0, 0]
	round_num = 0
	for p in all_players():
		p.health.allow_downed = false
		_respawn(p)
	_send_state()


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
	var spawn: Array = map.spawn_point(t, clampi(slot, 0, 1))
	p.health.reset()
	var owner_id := p.get_multiplayer_authority()
	if owner_id == multiplayer.get_unique_id():
		p.respawn_at(spawn[0], spawn[1])
	else:
		p.respawn_at.rpc_id(owner_id, spawn[0], spawn[1])


# --- state to everyone -----------------------------------------------------------

func _state() -> Dictionary:
	return {"phase": phase, "round": round_num, "score": score, "time": time_left,
		"teams": teams, "rw": round_winner, "mw": match_winner}


func _send_state() -> void:
	_sync_timer = 0.5
	_apply_local()
	if Net.is_online():
		_rpc_state.rpc(_state())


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
	_apply_local()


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


## While you're dead in a round, watch a teammate who's still alive.
func _update_spectate() -> void:
	var me := get_tree().get_first_node_in_group("local_player") as Player
	if me == null:
		return
	var watch: Player = me
	if me.is_dead and phase in [Phase.LIVE, Phase.ROUND_OVER, Phase.COUNTDOWN]:
		for p in team_players(me.team):
			if p != me and not p.is_dead:
				watch = p
				break
	if not watch.camera.current:
		watch.camera.current = true


# --- events and announcements ---------------------------------------------------

func announce_event(text: String) -> void:
	event.emit(text)
	if multiplayer.is_server() and Net.is_online():
		_rpc_event.rpc(text)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_event(text: String) -> void:
	if multiplayer.get_remote_sender_id() == 1:
		event.emit(text)


func _announce(text: String, seconds: float) -> void:
	announcement.emit(text, seconds)
	if Net.is_online():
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
