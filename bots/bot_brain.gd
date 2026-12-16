class_name BotBrain
extends Node
## Drives a bot player. Runs on the host only and fills in a PlayerInput every
## physics tick, exactly like a human's controller, so bots obey all the same
## rules: sway, recoil, spread, tiny mags, slow reloads, slow heals, downed.
##
## What a bot does, most urgent first:
##   down      -> crawl toward a teammate / away from enemies (stop once reviver is close)
##   frag      -> sprint out of active grenade blast radius
##   healing   -> keep holding heal (unless an enemy is right on top of it)
##   enemy seen in range -> fight: aim (with human-like error that settles), crouch
##                or peek cover, swap to pistol at CQB when dry, fire only with a clear
##                line and clear friendly lane; sprint to cover before reloading.
##                Out of range: don't waste scarce ammo, close the distance instead.
##   teammate down and no enemy close -> throw smoke if threatened, go revive crouched
##   hurt and nobody in sight -> heal
##   enemy downed nearby -> shoot if clear LOS & ammo, else move in to finish
##   enemy last seen/heard somewhere -> push there, or flank wide (2nd bot)
##   otherwise -> advance with the team toward the enemy side

enum Mode { IDLE, ADVANCE, HUNT, FLANK, ENGAGE, COVER, HEAL, REVIVE, FINISH, DOWNED }

const PROFILES := {
	# reaction: s before the first shot at a new target; aim_err: how far off (deg) the
	# first aim is; settle: how fast that closes; floor: the shake that never goes away.
	"easy": {
		"reaction": 0.9, "aim_err": 7.0, "settle": 2.4, "floor": 2.5, "turn": 150.0,
		"fire_cone": 3.0, "extra_delay": 0.7, "head_chance": 0.0, "view": 50.0, "range": 28.0,
		"recoil_lag": 0.25, "recoil_comp": 0.35, "peek": false, "pistol_swap": false,
		"suppress": false, "tactical": false, "push_vuln": false,
	},
	"normal": {
		"reaction": 0.65, "aim_err": 5.0, "settle": 3.2, "floor": 1.6, "turn": 210.0,
		"fire_cone": 2.2, "extra_delay": 0.35, "head_chance": 0.1, "view": 62.0, "range": 36.0,
		"recoil_lag": 0.10, "recoil_comp": 0.65, "peek": true, "pistol_swap": true,
		"suppress": true, "tactical": true, "push_vuln": true,
	},
	"hard": {
		"reaction": 0.4, "aim_err": 2.8, "settle": 4.8, "floor": 0.85, "turn": 320.0,
		"fire_cone": 1.5, "extra_delay": 0.14, "head_chance": 0.28, "view": 72.0, "range": 46.0,
		"recoil_lag": 0.03, "recoil_comp": 0.92, "peek": true, "pistol_swap": true,
		"suppress": true, "tactical": true, "push_vuln": true,
	},
}
const HEAR_RANGE := 45.0
const MEMORY := 12.0          ## seconds a last-known position stays useful
## Within this of the enemy area, stop heading for it and start searching it.
const ARRIVE_RADIUS := 6.0
const CLOSE_AWARENESS := 6.0  ## notices you this close even from behind
const CQB_SWAP_RANGE := 15.0  ## swap to pistol if primary dry within this range
const PRIMARY_RETURN_RANGE := 20.0
const TEAM_RADIO_DELAY := 0.5 ## seconds before teammate callouts reach this bot

var player: Player
var match_node: Match
var map: GameMap
var level := "normal"
var role := "anchor"          ## "anchor" pushes with the team, "flanker" goes wide
var mode: int = Mode.IDLE
var target: Player = null
var stats := {"shots": 0, "revives": 0, "heals": 0}
var ignored: Array = []       ## tests only: players this bot acts as if it can't see or hear

var _skill: Dictionary
var _t := 0.0
var _known := {}              ## enemy name -> {pos, time, seen}
var _heard_count := {}        ## enemy name -> shots_fired last seen
var _pending_intel: Array[Dictionary] = []
var _path := PackedVector3Array()
var _path_i := 0
var _path_goal := Vector3.INF
var _repath := 0.0
var _reaction := 0.0
var _aim_err := Vector2.ZERO
var _aim_head := false
var _aim_floor := Vector2.ZERO
var _floor_t := 0.0
var _fire_wait := 0.0
var _fired_last := false
var _recoil_lag_t := 0.0
var _stuck := 0.0
var _last_pos := Vector3.ZERO
var _unstick_until := -1.0
var _unstick_dir := Vector2.ZERO
var _strafe := 0.0
var _strafe_dir := 1.0
var _crouch_cd := 0.0
var _shoulder_cd := 0.0
var _swap_cd := 0.0
var _flank_spot := Vector3.INF
var _cover_spot := Vector3.INF
var _decide := 0.0
var _last_seen_enemy := -99.0
var _under_fire_until := -1.0
var _no_shot := 0.0             ## how long we've had a target but no clear line to it
var _reposition_until := -1.0   ## committed to moving to a new angle until then
var _roam := Vector3.INF
var _flank_sign := 1.0          ## which way this bot swings round when flanking (re-rolled each round)
var _glance_until := -1.0
var _glance_target := Vector3.INF
var _peek_until := -1.0
var _peek_duck_until := -1.0
var _suppress_until := -1.0
var _suppress_pos := Vector3.INF
var _suppress_wait := 0.0
var _suppress_shots := 0
var _team_callout_t := -99.0
var _radio_share_t := -99.0
var _throw_cd := 0.0
var _tactical_aim_until := -1.0
var _tactical_target := Vector3.INF
var _rng := RandomNumberGenerator.new()


func setup(p: Player, m: Match, difficulty: String) -> void:
	player = p
	match_node = m
	level = difficulty if PROFILES.has(difficulty) else "normal"
	_skill = PROFILES[level]
	_rng.randomize()
	process_physics_priority = -10  # think before the player moves this tick
	add_to_group("bot_brains")
	if player and player.health and not player.health.damaged.is_connected(_on_damaged):
		player.health.damaged.connect(_on_damaged)
	if player:
		_last_pos = player.global_position


func _physics_process(delta: float) -> void:
	if player == null or not multiplayer.is_server():
		return
	if map == null:
		map = get_tree().get_first_node_in_group("map") as GameMap
	_t += delta
	var i := PlayerInput.new()
	var phase := match_node.phase if match_node else Match.Phase.LIVE
	if player.is_dead or phase in [Match.Phase.ROUND_OVER, Match.Phase.MATCH_OVER, Match.Phase.LOBBY]:
		mode = Mode.IDLE
		player.input = i
		return
	if phase == Match.Phase.COUNTDOWN:
		_look_toward(i, _enemy_side(), delta, 120.0)
		player.input = i
		_reset_round_memory()
		return

	_perceive()
	_decide -= delta
	if _decide <= 0.0 or (target != null and not _alive(target)):
		_decide = 0.2
		_choose_mode()
	_act(i, delta)
	_unstick(i, delta)
	player.input = i


func _reset_round_memory() -> void:
	_known.clear()
	_pending_intel.clear()
	_flank_sign = 1.0 if _rng.randf() < 0.5 else -1.0
	_roam = Vector3.INF
	_reposition_until = -1.0
	_no_shot = 0.0
	target = null
	_path = PackedVector3Array()
	_path_i = 0
	_path_goal = Vector3.INF
	_repath = 0.0
	_flank_spot = Vector3.INF
	_cover_spot = Vector3.INF
	_last_seen_enemy = -99.0
	_under_fire_until = -1.0
	_reaction = 0.0
	_aim_err = Vector2.ZERO
	_aim_head = false
	_aim_floor = Vector2.ZERO
	_floor_t = 0.0
	_fire_wait = 0.0
	_fired_last = false
	_recoil_lag_t = 0.0
	_stuck = 0.0
	_last_pos = player.global_position if is_instance_valid(player) else Vector3.ZERO
	_unstick_until = -1.0
	_unstick_dir = Vector2.ZERO
	_strafe = 0.0
	_strafe_dir = 1.0
	_crouch_cd = 0.0
	_shoulder_cd = 0.0
	_swap_cd = 0.0
	_glance_until = -1.0
	_glance_target = Vector3.INF
	_peek_until = -1.0
	_peek_duck_until = -1.0
	_suppress_until = -1.0
	_suppress_pos = Vector3.INF
	_suppress_wait = 0.0
	_suppress_shots = 0
	_team_callout_t = -99.0
	_radio_share_t = -99.0
	_throw_cd = 0.0
	_tactical_aim_until = -1.0
	_tactical_target = Vector3.INF
	_decide = 0.0


# --- perception ---------------------------------------------------------------------

func _on_damaged(_amount: float, _is_head: bool, from: Node) -> void:
	if player == null or not is_inside_tree() or not is_physics_processing():
		return
	if player.is_dead or not multiplayer.is_server():
		return
	_under_fire_until = _t + 2.5
	if not (from is Player):
		return
	var attacker := from as Player
	if attacker == player or attacker.team == player.team or attacker in ignored or attacker.is_dead:
		return
	var key := str(attacker.name)
	var already_seen := can_see(attacker)
	var est_pos := attacker.global_position
	if not already_seen:
		var to_att := attacker.global_position - player.global_position
		var ang_err := deg_to_rad(_rng.randf_range(-12.0, 12.0))
		var flat := Vector3(to_att.x, 0.0, to_att.z).rotated(Vector3.UP, ang_err)
		est_pos = Vector3(player.global_position.x + flat.x, attacker.global_position.y, player.global_position.z + flat.z)
	_known[key] = {"pos": est_pos, "time": _t, "seen": already_seen}
	_glance_target = est_pos + Vector3(0.0, 1.2, 0.0)
	_glance_until = _t + 1.4
	_decide = 0.0


## Delayed team radio callout from a teammate bot (always seen = false).
func receive_team_intel(enemy_key: String, pos: Vector3, deliver_at: float) -> void:
	if player == null or player.is_dead:
		return
	for ign in ignored:
		if is_instance_valid(ign) and str(ign.name) == enemy_key:
			return
	_pending_intel.append({"key": enemy_key, "pos": pos, "deliver_at": deliver_at})
	if _pending_intel.size() > 8:
		_pending_intel.pop_front()


func _share_team_intel(enemy_key: String, pos: Vector3) -> void:
	if _t - _radio_share_t >= 1.0:
		_radio_share_t = _t
		var tree := get_tree()
		if tree:
			for n in tree.get_nodes_in_group("bot_brains"):
				var other := n as BotBrain
				if other == null or other == self or other.player == null:
					continue
				if other.player.team == player.team and not other.player.is_dead:
					other.receive_team_intel(enemy_key, pos, _t + TEAM_RADIO_DELAY)
	if _t - _team_callout_t >= 6.0:
		_team_callout_t = _t
		if player.has_method("request_ping"):
			player.call("request_ping", pos, 1)
		elif player.has_method("server_ping"):
			player.call("server_ping", pos, 1)


func _enemies() -> Array[Player]:
	var out: Array[Player] = []
	for n in get_tree().get_nodes_in_group("players"):
		var p := n as Player
		if p != player and p.team != player.team and p.team >= 0 and not p.is_dead and not p in ignored:
			out.append(p)
	return out


func _mates() -> Array[Player]:
	var out: Array[Player] = []
	for n in get_tree().get_nodes_in_group("players"):
		var p := n as Player
		if p != player and p.team == player.team and not p.is_dead:
			out.append(p)
	return out


func _alive(p: Player) -> bool:
	return is_instance_valid(p) and not p.is_dead


func _eye() -> Vector3:
	return player.global_position + Vector3(0, 1.0 if player.stance == Player.Stance.CROUCH else 1.55, 0)


static func head_of(p: Player) -> Vector3:
	if p.is_downed:
		return p.global_position + Vector3(0, 0.5, 0)
	if p.stance == Player.Stance.CROUCH:
		return p.global_position + Vector3(0, 1.3 if p.is_aiming else 1.05, 0)
	return p.global_position + Vector3(0, 1.6, 0)


static func chest_of(p: Player) -> Vector3:
	if p.is_downed:
		return p.global_position + Vector3(0, 0.4, 0)
	if p.stance == Player.Stance.CROUCH:
		return p.global_position + Vector3(0, 0.8 if p.is_aiming else 0.6, 0)
	return p.global_position + Vector3(0, 1.0, 0)


func _clear_line(from: Vector3, to: Vector3) -> bool:
	var q := PhysicsRayQueryParameters3D.create(from, to, Hitbox.LAYER_WORLD)
	return player.get_world_3d().direct_space_state.intersect_ray(q).is_empty()


func _smoke_blocks(from: Vector3, to: Vector3) -> bool:
	var tree := get_tree()
	if tree == null:
		return false
	var ab := to - from
	var ab_len_sq := ab.length_squared()
	if ab_len_sq < 0.0001:
		return false
	for n in tree.get_nodes_in_group("smoke_volumes"):
		if not (n is Node3D) or not is_instance_valid(n):
			continue
		if not bool(n.get("active")):
			continue
		var center := (n as Node3D).global_position
		var rad := float(n.get("radius"))
		if rad <= 0.0:
			continue
		var proj := clampf((center - from).dot(ab) / ab_len_sq, 0.0, 1.0)
		var closest := from + ab * proj
		if closest.distance_squared_to(center) <= rad * rad:
			return true
	return false


func can_see(e: Player) -> bool:
	var eye := _eye()
	var to := e.global_position - player.global_position
	var dist := to.length()
	if dist > 75.0:
		return false
	if dist > CLOSE_AWARENESS:
		var facing := Vector3(-sin(player.look_yaw), 0, -cos(player.look_yaw))
		var flat := Vector3(to.x, 0, to.z).normalized()
		if rad_to_deg(facing.angle_to(flat)) > _skill.view:
			return false
	# Crouched, still players far away are hard to pick out in the haze.
	var still := Vector3(e.velocity.x, 0, e.velocity.z).length() < 0.5
	if dist > 35.0 and e.stance == Player.Stance.CROUCH and still and not e.is_aiming:
		return false
	var head := head_of(e)
	if _clear_line(eye, head) and not _smoke_blocks(eye, head):
		return true
	var chest := chest_of(e)
	return _clear_line(eye, chest) and not _smoke_blocks(eye, chest)


func _perceive() -> void:
	# Deliver delayed team radio callouts (never grants live vision).
	var remaining: Array[Dictionary] = []
	for item in _pending_intel:
		if float(item.deliver_at) <= _t:
			var rkey: String = str(item.key)
			var cur: Dictionary = _known.get(rkey, {})
			if cur.is_empty() or _t - float(cur.time) > 1.5:
				_known[rkey] = {"pos": item.pos, "time": _t - TEAM_RADIO_DELAY, "seen": false}
		else:
			remaining.append(item)
	_pending_intel = remaining

	for e in _enemies():
		var key := str(e.name)
		var seen := can_see(e)
		if seen:
			_known[key] = {"pos": e.global_position, "time": _t, "seen": true}
			_last_seen_enemy = _t
			_share_team_intel(key, e.global_position)
		# Gunfire gives away your position and triggers an immediate glance.
		var shots: int = e.combat.shots_fired
		if shots > int(_heard_count.get(key, shots)) and e.global_position.distance_to(player.global_position) < HEAR_RANGE:
			if not seen:
				_known[key] = {"pos": e.global_position, "time": _t, "seen": false}
				_glance_target = e.global_position + Vector3(0.0, 1.2, 0.0)
				_glance_until = _t + 1.4
				_decide = 0.0
		_heard_count[key] = shots
		# Nearby reloading/healing audio cues on normal/hard.
		if not seen and _skill.push_vuln and _enemy_vulnerable(e) and e.global_position.distance_to(player.global_position) < 12.0:
			_known[key] = {"pos": e.global_position, "time": _t, "seen": false}
			_glance_target = e.global_position + Vector3(0.0, 1.1, 0.0)
			_glance_until = maxf(_glance_until, _t + 0.9)
	for key in _known.keys():
		if _t - float(_known[key].time) > MEMORY:
			_known.erase(key)


func _visible_enemies() -> Array[Player]:
	var out: Array[Player] = []
	for e in _enemies():
		var k: Dictionary = _known.get(str(e.name), {})
		if not k.is_empty() and k.seen and float(k.time) >= _t - 0.05:
			out.append(e)
	return out


func _closest(list: Array[Player]) -> Player:
	var best: Player = null
	var bd := INF
	for p in list:
		var d := p.global_position.distance_to(player.global_position)
		if d < bd:
			bd = d
			best = p
	return best


func _last_known() -> Vector3:
	var best := Vector3.INF
	var bt := -INF
	for k in _known.values():
		if float(k.time) > bt:
			bt = k.time
			best = k.pos
	return best


func _enemy_vulnerable(e: Player) -> bool:
	if not _skill.push_vuln or not _alive(e) or e.is_downed:
		return false
	if e.global_position.distance_to(player.global_position) > 15.0:
		return false
	return e.combat.is_reloading() or e.combat.is_healing()


func _find_frag_danger() -> Node3D:
	var tree := get_tree()
	if tree == null:
		return null
	var best: Node3D = null
	var best_d := INF
	for n in tree.get_nodes_in_group("frag_dangers"):
		if not (n is Node3D) or not is_instance_valid(n):
			continue
		var frag := n as Node3D
		var rad := float(frag.get("radius"))
		if rad <= 0.0:
			rad = 5.5
		var d := frag.global_position.distance_to(player.global_position)
		if d < rad + 1.5 and d < best_d:
			best_d = d
			best = frag
	return best


# --- decisions -----------------------------------------------------------------------

func _choose_mode() -> void:
	var c := player.combat
	var visible := _visible_enemies()
	var near: Array[Player] = []      # up, seen, and close enough to be worth a bullet
	var far_seen := false
	for e in visible:
		if e.is_downed:
			continue
		if e.global_position.distance_to(player.global_position) <= _skill.range:
			near.append(e)
		else:
			far_seen = true

	if player.is_downed:
		mode = Mode.DOWNED
		return
	if c.is_healing() and (near.is_empty() or _closest(near).global_position.distance_to(player.global_position) > 14.0):
		mode = Mode.HEAL
		return
	if not near.is_empty():
		var t := target if (target in near) else _closest(near)
		if t != target:
			_acquire(t)
		var vuln := _enemy_vulnerable(t)
		# Stuck trading looks with someone behind cover: move to a new angle.
		if _no_shot > 4.0 and c.mag() > 0:
			_no_shot = 0.0
			_flank_spot = Vector3.INF
			_reposition_until = _t + 6.0
		if _t < _reposition_until and player.health.hp >= 40.0 and not vuln:
			mode = Mode.FLANK
			return
		var out_of_ammo := c.mag() == 0
		var hurt := player.health.hp < 40.0
		var can_swap_cqb := _can_cqb_pistol_swap(t)
		if hurt and out_of_ammo:
			mode = Mode.COVER
		elif out_of_ammo and not can_swap_cqb:
			mode = Mode.COVER
		elif hurt and not vuln and _rng.randf() < 0.55:
			mode = Mode.COVER
		else:
			mode = Mode.ENGAGE
		return
	# Stay in cover briefly while reloading, peeking, or preparing to heal behind cover.
	if mode == Mode.COVER and _cover_spot != Vector3.INF and _t - _last_seen_enemy < 3.5:
		var at_cover := player.global_position.distance_to(_cover_spot) <= 1.2
		if at_cover and player.health.hp < 50.0 and c.kits > 0 and _spot_hides(player.global_position, 0.9):
			mode = Mode.HEAL
			return
		if c.is_reloading() or (c.mag() == 0 and c.reserve() > 0) or (at_cover and _t < _peek_duck_until):
			return
	var downed_mate := _downed_mate()
	if downed_mate:
		mode = Mode.REVIVE
		target = downed_mate
		return
	var downed_enemy := _known_downed_enemy()
	if downed_enemy:
		if downed_enemy != target:
			_acquire(downed_enemy)
		mode = Mode.FINISH
		return
	var safe_behind_cover := _spot_hides(player.global_position, 0.9) and player.health.hp < 50.0
	if player.health.hp < 60.0 and c.kits > 0 and not far_seen \
			and (_t - _last_seen_enemy > 2.5 or safe_behind_cover):
		mode = Mode.HEAL
		return
	var lk := _last_known()
	if lk != Vector3.INF:
		var mates_up := _mates().filter(func(m): return m.health.is_up()).size()
		mode = Mode.FLANK if (role == "flanker" and mates_up >= 1) else Mode.HUNT
		return
	mode = Mode.ADVANCE


## A downed enemy we know about (seen or heard recently) and can reach in time.
func _known_downed_enemy() -> Player:
	var best: Player = null
	var bd := 45.0
	for e in _enemies():
		if not e.is_downed or not _known.has(str(e.name)):
			continue
		var d := e.global_position.distance_to(player.global_position)
		if d < bd:
			bd = d
			best = e
	return best


func _can_cqb_pistol_swap(e: Player = null) -> bool:
	if not _skill.pistol_swap:
		return false
	var c := player.combat
	if c.current != 0 or c.mag() > 0 or c.weapons.size() < 2 or c.mags[1] <= 0:
		return false
	var foe := e if _alive(e) else target
	if not _alive(foe) or foe.is_downed:
		return false
	return foe.global_position.distance_to(player.global_position) < CQB_SWAP_RANGE


func _should_return_to_primary() -> bool:
	var c := player.combat
	if c.current != 1 or c.action != PlayerCombat.Action.NONE or _swap_cd > 0.0:
		return false
	if c.mags[0] + c.reserves[0] <= 0:
		return false
	var vis := _visible_enemies()
	if vis.is_empty():
		return _t - _last_seen_enemy > 2.5
	var nearest := _closest(vis)
	return nearest != null and nearest.global_position.distance_to(player.global_position) > PRIMARY_RETURN_RANGE


## Reload when empty, or top up when nobody's been around for a bit.
func _wants_reload() -> bool:
	var c := player.combat
	if c.is_reloading() or c.reserve() <= 0 or c.mag() >= c.weapon().mag_size or mode == Mode.HEAL:
		return false
	if _find_frag_danger() != null:
		return false
	# Sprint to cover before reloading.
	if mode == Mode.COVER and _cover_spot != Vector3.INF \
			and player.global_position.distance_to(_cover_spot) > 2.0:
		return false
	# Close-quarters pistol swap beats sitting through a primary reload.
	if _can_cqb_pistol_swap() and player.health.hp >= 40.0 and mode == Mode.ENGAGE:
		return false
	return c.mag() == 0 or _t - _last_seen_enemy > 3.0


func _acquire(t: Player) -> void:
	target = t
	_reaction = _skill.reaction * _rng.randf_range(0.8, 1.25)
	var a := _rng.randf() * TAU
	_aim_err = Vector2(cos(a), sin(a) * 0.6) * deg_to_rad(_skill.aim_err) * _rng.randf_range(0.7, 1.3)
	_aim_head = _rng.randf() < _skill.head_chance


func _downed_mate() -> Player:
	for m in _mates():
		if m.is_downed:
			return m
	return null


# --- actions --------------------------------------------------------------------------

func _act(i: PlayerInput, delta: float) -> void:
	_fire_wait -= delta
	_crouch_cd -= delta
	_shoulder_cd -= delta
	_swap_cd -= delta
	_throw_cd -= delta
	_recoil_lag_t = maxf(_recoil_lag_t - delta, 0.0)
	_suppress_wait -= delta
	var c := player.combat

	# Evade active frag grenades immediately before anything else (when up).
	if not player.is_downed:
		var frag := _find_frag_danger()
		if frag != null:
			var rad := maxf(float(frag.get("radius")), 5.5)
			var away := player.global_position - frag.global_position
			away.y = 0.0
			if away.length_squared() < 0.01:
				away = Vector3(-sin(player.look_yaw), 0.0, -cos(player.look_yaw))
			var escape := player.global_position + away.normalized() * (rad + 4.0)
			if map:
				escape.x = clampf(escape.x, -map.half_extents.x, map.half_extents.x)
				escape.z = clampf(escape.z, -map.half_extents.y, map.half_extents.y)
			_want_crouch(i, false)
			_move_to(i, _nav_point(escape), delta, true)
			return

	# Close-quarters pistol swap when primary goes dry with an enemy within 15 m.
	var swapped := false
	if _swap_cd <= 0.0 and _can_cqb_pistol_swap() and player.health.hp >= 40.0 \
			and mode == Mode.ENGAGE and c.action in [PlayerCombat.Action.NONE, PlayerCombat.Action.RELOAD]:
		i.swap_weapon_pressed = true
		_swap_cd = 0.6
		swapped = true
	elif _should_return_to_primary():
		i.swap_weapon_pressed = true
		_swap_cd = 0.6
		swapped = true
	else:
		# This gun is completely empty: switch to the other one if it has anything left.
		var other := (c.current + 1) % c.weapons.size()
		if c.mag() == 0 and c.reserve() == 0 and c.mags[other] + c.reserves[other] > 0 \
				and c.action == PlayerCombat.Action.NONE:
			i.swap_weapon_pressed = true
			_swap_cd = 0.6
			swapped = true

	if not swapped and _wants_reload():
		i.reload_pressed = true

	# Handle tactical throwables (smoke before risky revive, frag at stalled hidden enemies).
	if not player.is_downed and _try_tactical(i, delta):
		return

	match mode:
		Mode.DOWNED:
			var mate := _closest(_mates().filter(func(m): return m.health.is_up()))
			if mate:
				if mate.global_position.distance_to(player.global_position) > 1.5:
					_move_to(i, mate.global_position, delta, false)
				else:
					i.move = Vector2.ZERO
			else:
				var lk := _last_known()
				if lk != Vector3.INF:
					_move_to(i, player.global_position + (player.global_position - lk).normalized() * 5.0, delta, false)
		Mode.HEAL:
			i.heal = true
			_want_crouch(i, true)
			var lk := _last_known()
			_look_toward(i, lk if lk != Vector3.INF else _enemy_side(), delta, 90.0)
		Mode.ENGAGE:
			_engage(i, delta, false)
		Mode.COVER:
			_take_cover(i, delta)
		Mode.FINISH:
			if _alive(target) and target.is_downed:
				var d := target.global_position.distance_to(player.global_position)
				var chest := chest_of(target)
				var can_shoot_downed: bool = c.mag() >= 1 and d < _skill.range \
					and _clear_line(c.shot_origin(), chest) and not _smoke_blocks(c.shot_origin(), chest) \
					and _teammate_blocking_line(c.shot_origin(), chest) == null
				if can_shoot_downed:
					_engage(i, delta, true)
				elif d < 1.6:
					i.interact = true
					_look_toward(i, target.global_position, delta, 120.0)
				else:
					_move_to(i, target.global_position, delta, d > 12.0 and _t - _last_seen_enemy > 2.0)
					if d < 12.0:
						_look_toward(i, target.global_position, delta, 160.0)
			else:
				mode = Mode.HUNT
		Mode.REVIVE:
			if _alive(target) and target.is_downed:
				var d := target.global_position.distance_to(player.global_position)
				if d < 1.5:
					i.interact = true
					_want_crouch(i, true)
					var lk := _last_known()
					if lk != Vector3.INF:
						_look_toward(i, lk + Vector3(0.0, 1.2, 0.0), delta, 140.0)
				else:
					_move_to(i, target.global_position, delta, d > 10.0)
			else:
				mode = Mode.ADVANCE
		Mode.FLANK:
			_flank(i, delta)
		Mode.HUNT:
			var lk := _last_known()
			if lk != Vector3.INF:
				var close := lk.distance_to(player.global_position) < 22.0
				_move_to(i, lk, delta, not close and _t - _last_seen_enemy > 3.0)
				if close and _t >= _glance_until:
					i.aim = true
					_look_toward(i, lk + Vector3(0, 1.2, 0), delta, 160.0)
				if lk.distance_to(player.global_position) < 3.0 or _path_done(lk):
					_known.clear()  # nothing here any more (or we can't get there)
		Mode.ADVANCE:
			_advance(i, delta)
		_:
			pass

	# Opportunistic suppressing fire when enemy ducks behind cover while mate maneuvers.
	if mode in [Mode.HUNT, Mode.COVER] and not i.fire and not i.interact and not i.heal:
		_try_suppress(i, delta)

	# Snap look toward newly heard gunfire or incoming damage direction.
	if _t < _glance_until and _glance_target != Vector3.INF and not (mode in [Mode.ENGAGE, Mode.DOWNED, Mode.IDLE]):
		_look_toward(i, _glance_target, delta, maxf(_skill.turn, 260.0))
		var g_ang := _angles_to(player.camera.global_position, _glance_target)
		if absf(wrapf(g_ang.x - player.look_yaw, -PI, PI)) < 0.22:
			_glance_until = minf(_glance_until, _t + 0.12)


func _teammate_blocking_line(from: Vector3, to: Vector3) -> Player:
	var ab := to - from
	var ab_len := ab.length()
	if ab_len < 0.2:
		return null
	var ab_dir := ab / ab_len
	for m in _mates():
		if m.is_downed:
			continue
		var mc := chest_of(m)
		var proj := (mc - from).dot(ab_dir)
		if proj <= 0.2 or proj >= ab_len - 0.2:
			continue
		var closest := from + ab_dir * proj
		if closest.distance_to(mc) < 0.55:
			return m
	return null


func _align_shoulder_for_cover(i: PlayerInput, aim_point: Vector3) -> void:
	if not _skill.peek or _shoulder_cd > 0.0:
		return
	var right := Vector3(cos(player.look_yaw), 0.0, -sin(player.look_yaw))
	var base := _eye()
	var cur_side := player.shoulder_side
	var cur_clear := _clear_line(base + right * (0.45 * cur_side), aim_point)
	if not cur_clear:
		var alt_clear := _clear_line(base - right * (0.45 * cur_side), aim_point)
		if alt_clear:
			i.swap_shoulder_pressed = true
			_shoulder_cd = 1.2


func _engage(i: PlayerInput, delta: float, finishing: bool) -> void:
	if not _alive(target):
		return
	var c := player.combat
	var c0 := c.shot_origin()
	var aim_point := head_of(target) if (_aim_head and not target.is_downed) else chest_of(target)
	if finishing:
		aim_point = chest_of(target)
	# Only the head shows over their cover? Aim for that.
	if not _clear_line(c0, aim_point) and _clear_line(c0, head_of(target)):
		aim_point = head_of(target)
	# Human-ish aim: start off by some degrees, settle in toward a small shake that
	# never fully goes away; moving targets are harder.
	_floor_t -= delta
	if _floor_t <= 0.0:
		_floor_t = _rng.randf_range(0.25, 0.5)
		var fa := _rng.randf() * TAU
		_aim_floor = Vector2(cos(fa), sin(fa) * 0.7) * deg_to_rad(_skill.floor) * _rng.randf_range(0.2, 1.3)
	_aim_err = _aim_floor + (_aim_err - _aim_floor) * exp(-_skill.settle * delta)
	var lateral := Vector3(target.velocity.x, 0, target.velocity.z).length()
	var wobble := deg_to_rad(0.35) * lateral * delta * 8.0
	_aim_err += Vector2(_rng.randf_range(-wobble, wobble), _rng.randf_range(-wobble, wobble) * 0.5)
	var cam := player.camera.global_position
	var want := _angles_to(cam, aim_point) + _aim_err
	var turn_spd: float = _skill.turn * (_skill.recoil_comp if _recoil_lag_t > 0.0 else 1.0)
	_turn_to(i, want, delta, turn_spd)
	_reaction -= delta
	var dist := target.global_position.distance_to(player.global_position)
	i.aim = dist < 70.0

	_align_shoulder_for_cover(i, aim_point)

	# Position: stay low at range, hold still to settle, strafe up close, push vulnerable foes.
	var pushing_vuln := not finishing and _enemy_vulnerable(target) and dist > 4.5 and player.health.hp >= 35.0 and c.mag() > 0
	if mode != Mode.COVER:
		_want_crouch(i, dist > 25.0 and not pushing_vuln)
	if pushing_vuln:
		i.move = Vector2(_strafe_dir * 0.3, -0.85).normalized()
	elif dist < 14.0 and level != "easy" and mode != Mode.COVER:
		_strafe -= delta
		if _strafe <= 0.0:
			_strafe = _rng.randf_range(0.8, 1.8)
			_strafe_dir = -_strafe_dir if _rng.randf() < 0.7 else _strafe_dir
		i.move = Vector2(_strafe_dir * 0.6, 0)

	# Friendly-fire-lane check: hold fire and sidestep perpendicular if a teammate crosses.
	var blocker := _teammate_blocking_line(c0, aim_point)
	if blocker != null:
		var right := Vector3(cos(player.look_yaw), 0.0, -sin(player.look_yaw))
		var side_sign := 1.0 if (blocker.global_position - player.global_position).dot(right) >= 0.0 else -1.0
		i.move = Vector2(-side_sign * 0.85, 0.0)
		_fired_last = false
		return

	# Fire only when lined up, reaction spent, the gun has a clear line, and not too eager.
	var err := rad_to_deg(c.aim_direction().angle_to((aim_point - cam).normalized()))
	var gun_clear := _clear_line(c0, aim_point) and not _smoke_blocks(c0, aim_point)
	_no_shot = 0.0 if gun_clear else _no_shot + delta
	var ready := _reaction <= 0.0 and _fire_wait <= 0.0 and c.can_fire() and c.mag() > 0
	if ready and gun_clear and err < _skill.fire_cone and player.is_aiming and not _fired_last:
		i.fire = true
		stats.shots += 1
		_fire_wait = c.weapon().fire_interval + _rng.randf_range(0.0, _skill.extra_delay)
		_recoil_lag_t = float(_skill.recoil_lag)
		_aim_head = _rng.randf() < _skill.head_chance
	_fired_last = i.fire


func _try_suppress(i: PlayerInput, delta: float) -> void:
	if not _skill.suppress:
		return
	var c := player.combat
	if c.mag() < 3 or c.reserve() < 3 or not c.can_fire():
		return
	if not _mate_maneuvering():
		return
	# Find an enemy who ducked behind cover recently.
	var best_pos := Vector3.INF
	var best_age := INF
	for k in _known.values():
		var age := _t - float(k.time)
		if not bool(k.seen) and age > 0.25 and age < 2.8 and age < best_age:
			var p: Vector3 = k.pos
			var d := p.distance_to(player.global_position)
			if d > 6.0 and d < _skill.range:
				best_age = age
				best_pos = p
	if best_pos == Vector3.INF:
		return
	var edge := best_pos + Vector3(0.0, 1.15, 0.0)
	var c0 := c.shot_origin()
	var dir := (edge - c0).normalized()
	# Don't shoot into cover right in front of our own muzzle.
	if not _clear_line(c0, c0 + dir * 2.5) or _smoke_blocks(c0, edge):
		return
	if _teammate_blocking_line(c0, edge) != null:
		return
	if _t > _suppress_until:
		_suppress_until = _t + 2.0
		_suppress_shots = 0
		_suppress_pos = edge
	if _suppress_shots >= 2:
		return
	i.aim = true
	i.sprint = false
	_look_toward(i, edge, delta, _skill.turn * 0.9)
	var err := rad_to_deg(c.aim_direction().angle_to(dir))
	if _suppress_wait <= 0.0 and err < 5.0 and player.is_aiming and not _fired_last:
		i.fire = true
		stats.shots += 1
		_suppress_shots += 1
		_suppress_wait = _rng.randf_range(0.55, 0.85)
		_fired_last = true
	else:
		_fired_last = false


func _mate_maneuvering() -> bool:
	var tree := get_tree()
	if tree == null:
		return false
	for n in tree.get_nodes_in_group("bot_brains"):
		var b := n as BotBrain
		if b == null or b == self or b.player == null:
			continue
		if b.player.team == player.team and b.player.health.is_up():
			if b.mode in [Mode.FLANK, Mode.REVIVE, Mode.ADVANCE, Mode.HUNT]:
				return true
	# Human teammate moving also counts.
	for m in _mates():
		if not m.is_bot and m.health.is_up():
			if Vector2(m.velocity.x, m.velocity.z).length() > 1.2 or m.interact_progress > 0.0:
				return true
	return false


func _try_tactical(i: PlayerInput, delta: float) -> bool:
	if not _skill.tactical or _throw_cd > 0.0:
		return false
	var c := player.combat
	var charges := int(c.get("tactical_charges"))
	if charges <= 0 or c.action != PlayerCombat.Action.NONE:
		_tactical_aim_until = -1.0
		return false
	var tact_id := StringName(c.get("tactical_id"))

	# Already aiming a tactical throw: finish lining up and release.
	if _t < _tactical_aim_until and _tactical_target != Vector3.INF:
		i.sprint = false
		i.aim = false
		_look_toward(i, _tactical_target, delta, 320.0)
		var want := _angles_to(player.camera.global_position, _tactical_target)
		var yaw_err := absf(wrapf(want.x - player.look_yaw, -PI, PI))
		var pitch_err := absf(want.y - player.look_pitch)
		if yaw_err < 0.22 and pitch_err < 0.25 and not player.is_sprinting:
			i.tactical_released = true
			_tactical_aim_until = -1.0
			_tactical_target = Vector3.INF
			_throw_cd = 3.5
		return true

	# Case 1: Smoke on a downed teammate before reviving under threat.
	if tact_id == &"smoke" and mode == Mode.REVIVE and _alive(target) and target.is_downed:
		var d := target.global_position.distance_to(player.global_position)
		var threatened := _t - _last_seen_enemy < 6.0 or _t < _under_fire_until or not _known.is_empty()
		if threatened and d >= 2.0 and d <= 14.0 and not _smoke_near(target.global_position, 6.0):
			var aim_pt := target.global_position + Vector3(0.0, 0.5 + d * 0.06, 0.0)
			if _clear_line(_eye(), _eye() + (aim_pt - _eye()).normalized() * minf(d, 2.5)):
				_tactical_target = aim_pt
				_tactical_aim_until = _t + 0.45
				i.sprint = false
				_look_toward(i, aim_pt, delta, 320.0)
				return true

	# Case 2: Frag toward a stalled enemy behind cover.
	if tact_id == &"frag" and (_t - _last_seen_enemy < 5.0 or _no_shot > 1.2) \
			and mode in [Mode.ENGAGE, Mode.COVER, Mode.HUNT, Mode.FLANK]:
		var lk := _last_known()
		if lk != Vector3.INF and _visible_enemies().is_empty():
			var d := lk.distance_to(player.global_position)
			if d >= 7.0 and d <= 20.0 and not _mate_near(lk, 7.0):
				var aim_pt := lk + Vector3(0.0, 0.8 + d * 0.08, 0.0)
				if _clear_line(_eye(), _eye() + (aim_pt - _eye()).normalized() * 3.0):
					_tactical_target = aim_pt
					_tactical_aim_until = _t + 0.45
					i.sprint = false
					_look_toward(i, aim_pt, delta, 320.0)
					return true
	return false


func _smoke_near(pos: Vector3, radius: float) -> bool:
	var tree := get_tree()
	if tree == null:
		return false
	for n in tree.get_nodes_in_group("smoke_volumes"):
		if n is Node3D and is_instance_valid(n) and bool(n.get("active")):
			if (n as Node3D).global_position.distance_to(pos) <= radius:
				return true
	return false


func _mate_near(pos: Vector3, radius: float) -> bool:
	for m in _mates():
		if m.global_position.distance_to(pos) <= radius:
			return true
	return false


func _take_cover(i: PlayerInput, delta: float) -> void:
	if _cover_spot == Vector3.INF or (_t - _known_time() < 0.05 and not _spot_hides(_cover_spot)):
		_cover_spot = _find_cover()
	if _cover_spot == Vector3.INF:
		# Nowhere to hide: crouch and keep fighting.
		_want_crouch(i, true)
		if _alive(target):
			_engage(i, delta, false)
		return
	var d := player.global_position.distance_to(_cover_spot)
	if d > 0.7:
		# Sprint-first retreat to cover before reloading.
		var do_sprint := d > 2.0
		_move_to(i, _cover_spot, delta, do_sprint)
		if not do_sprint and _alive(target):
			var want := _angles_to(player.camera.global_position, chest_of(target))
			_turn_to(i, want, delta, _skill.turn * 0.6)
		return

	# Safely behind cover.
	_want_crouch(i, true)
	var c := player.combat
	if player.health.hp < 50.0 and c.kits > 0 and _visible_enemies().is_empty():
		mode = Mode.HEAL
		return
	if c.is_reloading() or c.mag() == 0:
		i.aim = false
		if _alive(target):
			_turn_to(i, _angles_to(player.camera.global_position, chest_of(target)), delta, _skill.turn * 0.5)
		return
	if player.health.hp >= 40.0 and c.mag() > 0:
		# Low-cover crouch-aim peeking on normal/hard when target is across the cover.
		var low_peek: bool = _skill.peek and _alive(target) and not target.is_downed \
			and _spot_hides(player.global_position, 0.9) and not _spot_hides(player.global_position, 1.25) \
			and _clear_line(player.global_position + Vector3(0.0, 1.25, 0.0), chest_of(target)) \
			and not _smoke_blocks(player.global_position + Vector3(0.0, 1.25, 0.0), chest_of(target))
		if low_peek:
			if _t >= _peek_duck_until:
				_peek_until = _t + _rng.randf_range(0.7, 1.2)
				_peek_duck_until = _peek_until + _rng.randf_range(0.55, 0.95)
			if _t < _peek_until:
				_engage(i, delta, false)
			else:
				i.aim = false
				_turn_to(i, _angles_to(player.camera.global_position, chest_of(target)), delta, _skill.turn * 0.5)
			return
		mode = Mode.ENGAGE


func _known_time() -> float:
	var bt := -INF
	for k in _known.values():
		bt = maxf(bt, float(k.time))
	return bt


func _spot_hides(spot: Vector3, height := 0.9) -> bool:
	for k in _known.values():
		var from: Vector3 = k.pos + Vector3(0, 1.55, 0)
		if _clear_line(from, spot + Vector3(0, height, 0)):
			return false
	return true


func _find_cover() -> Vector3:
	if map == null:
		return Vector3.INF
	var best := Vector3.INF
	var best_score := INF
	for spot in map.cover_points:
		var d := spot.distance_to(player.global_position)
		if d > 14.0:
			continue
		if not _spot_hides(spot):
			continue
		var score := d
		if not _spot_hides(spot, 1.2):
			score += 6.0  # low cover: the top of your head still shows
		for m in _mates():
			if m.global_position.distance_to(spot) < 1.5:
				score += 5.0  # don't stack on a teammate
		if score < best_score:
			best_score = score
			best = spot
	return best


func _flank(i: PlayerInput, delta: float) -> void:
	var lk := _last_known()
	if lk == Vector3.INF:
		mode = Mode.ADVANCE
		return
	if _flank_spot == Vector3.INF or _flank_spot.distance_to(lk) > 25.0:
		var away := player.global_position - lk
		away.y = 0
		if away.length_squared() < 0.01:
			away = Vector3.FORWARD
		var side := Vector3(-away.z, 0, away.x).normalized() * _flank_sign
		var spot := lk + side * 11.0 + away.normalized() * 7.0
		var ext := map.half_extents if map else Vector2(27, 27)
		spot.x = clampf(spot.x, -ext.x, ext.x)
		spot.z = clampf(spot.z, -ext.y, ext.y)
		_flank_spot = _nav_point(spot)
	var d := _flank_spot.distance_to(player.global_position)
	if d < 2.0:
		_flank_spot = Vector3.INF
		mode = Mode.HUNT
		return
	_move_to(i, _flank_spot, delta, d > 15.0)


func _advance(i: PlayerInput, delta: float) -> void:
	var side := _enemy_side()
	var quiet := _t - _last_seen_enemy > 6.0
	# Made it to the enemy's area and found nobody: search it, spot by spot.
	if _roam == Vector3.INF and Vector2(player.global_position.x - side.x, player.global_position.z - side.z).length() < ARRIVE_RADIUS:
		_roam = _random_spot_near(side, 18.0)
	if _roam != Vector3.INF:
		var d := Vector2(_roam.x - player.global_position.x, _roam.z - player.global_position.z).length()
		if d < 1.2 or _path_done(_roam):
			_roam = _random_spot_near(side, 18.0)
		_move_to(i, _roam, delta, quiet)
		return
	# On the way there: the anchor matches an advancing teammate, but never pulls back to AFK spawn.
	var goal := side
	var mates := _mates().filter(func(m): return m.health.is_up())
	if role != "flanker" and not mates.is_empty():
		var lead: Player = _closest(mates)
		var own_spawn := map.team_area(player.team) if map else (Vector3(0, 0, 20.0) if player.team == 0 else Vector3(0, 0, -20.0))
		var left_spawn := Vector2(lead.global_position.x - own_spawn.x, lead.global_position.z - own_spawn.z).length() > 8.0
		var moving_forward := lead.global_position.distance_to(side) < player.global_position.distance_to(side) + 6.0
		if left_spawn and moving_forward and lead.global_position.distance_to(player.global_position) > 10.0:
			goal = lead.global_position
	_move_to(i, goal, delta, quiet)


func _random_spot_near(center: Vector3, radius: float) -> Vector3:
	if map and not map.cover_points.is_empty():
		var near := map.cover_points.filter(func(p): return p.distance_to(center) < radius)
		if not near.is_empty():
			return near[_rng.randi() % near.size()]
	return _nav_point(center + Vector3(_rng.randf_range(-radius, radius), 0, _rng.randf_range(-radius, radius)))


## True once we've walked to the end of the path toward goal (it may stop short
## if goal can't be reached).
func _path_done(goal: Vector3) -> bool:
	if _path_goal == Vector3.INF or _path_i < _path.size() or _repath <= 0.0:
		return false
	return Vector2(_path_goal.x - goal.x, _path_goal.z - goal.z).length() < 1.5 \
		and absf(_path_goal.y - goal.y) < 1.5


func _enemy_side() -> Vector3:
	if map:
		return map.team_area(1 - player.team)
	return Vector3(0, 0, -20.0) if player.team == 0 else Vector3(0, 0, 20.0)


# --- movement helpers ---------------------------------------------------------------------

func _nav_point(p: Vector3) -> Vector3:
	var rid := player.get_world_3d().navigation_map
	if NavigationServer3D.map_get_iteration_id(rid) == 0:
		return p
	return NavigationServer3D.map_get_closest_point(rid, p)


func _steer_clearance(dir: Vector3) -> Vector3:
	var out := dir
	# 3 short forward feeler rays for smooth doorway and corner clearance.
	if not player.is_downed:
		var origin := player.global_position + Vector3(0.0, 0.9, 0.0)
		var space := player.get_world_3d().direct_space_state
		var side := Vector3(-dir.z, 0.0, dir.x)
		var d_left := dir.rotated(Vector3.UP, deg_to_rad(32.0))
		var d_right := dir.rotated(Vector3.UP, deg_to_rad(-32.0))
		var hit_c := not space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, origin + dir * 0.85, Hitbox.LAYER_WORLD)).is_empty()
		var hit_l := not space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, origin + d_left * 0.85, Hitbox.LAYER_WORLD)).is_empty()
		var hit_r := not space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, origin + d_right * 0.85, Hitbox.LAYER_WORLD)).is_empty()
		if hit_l and not hit_r:
			out += side * 0.65
		elif hit_r and not hit_l:
			out -= side * 0.65
		elif hit_c:
			out += side * (0.9 if _flank_sign >= 0.0 else -0.9)
	# Soft teammate capsule separation (1.0 m) so bots don't block doorways or revives.
	if not player.is_downed:
		for m in _mates():
			if mode == Mode.REVIVE and m == target:
				continue
			if absf(player.global_position.y - m.global_position.y) > 1.5:
				continue
			var away := Vector3(player.global_position.x - m.global_position.x, 0.0, player.global_position.z - m.global_position.z)
			var dist := away.length()
			if dist < 1.0:
				var push := away / dist if dist > 0.01 else Vector3(-dir.z, 0.0, dir.x)
				out += push * ((1.0 - dist) * 0.85)
	out.y = 0.0
	return out.normalized() if out.length_squared() > 0.0001 else dir


func _move_to(i: PlayerInput, goal: Vector3, delta: float, sprint: bool) -> void:
	_repath -= delta
	if _path_goal == Vector3.INF or _path_goal.distance_to(goal) > 1.5 or _repath <= 0.0 or _path_i >= _path.size():
		var rid := player.get_world_3d().navigation_map
		if NavigationServer3D.map_get_iteration_id(rid) > 0:
			var nav_goal := NavigationServer3D.map_get_closest_point(rid, goal)
			_path = NavigationServer3D.map_get_path(rid, player.global_position, nav_goal, true)
		else:
			_path = PackedVector3Array([goal])
		_path_i = 0
		_path_goal = goal
		_repath = 0.6
	# Next waypoint we haven't reached yet.
	while _path_i < _path.size():
		var wp := _path[_path_i]
		var horiz := Vector2(wp.x - player.global_position.x, wp.z - player.global_position.z).length()
		if horiz > 0.45 or absf(wp.y - player.global_position.y) > 1.4:
			break
		_path_i += 1
	if _path_i >= _path.size():
		return
	var wp := _path[_path_i]
	var raw := Vector3(wp.x - player.global_position.x, 0.0, wp.z - player.global_position.z)
	if raw.length_squared() < 0.0001:
		return
	var dir := _steer_clearance(raw.normalized())
	var cover_sprint := mode == Mode.COVER and sprint
	var engaged := (mode == Mode.ENGAGE) or i.aim or (_t < _glance_until) or (mode == Mode.COVER and not cover_sprint)
	if not engaged:
		# Face where we're going; sprint on long, quiet stretches or retreating to cover.
		var yaw := atan2(-dir.x, -dir.z)
		_turn_to(i, Vector2(yaw, 0.0), delta, 260.0 if cover_sprint else 240.0)
		var action := player.combat.action
		var busy := (action != PlayerCombat.Action.NONE and not (cover_sprint and action == PlayerCombat.Action.RELOAD)) or _wants_reload()
		if sprint and not busy and player.stance == Player.Stance.STAND and absf(wrapf(yaw - player.look_yaw, -PI, PI)) < 0.6:
			i.sprint = true
		elif sprint and player.stance == Player.Stance.CROUCH:
			_want_crouch(i, false)
	var local := Basis(Vector3.UP, player.look_yaw).inverse() * dir
	i.move = Vector2(local.x, local.z).limit_length(1.0)


func _angles_to(from: Vector3, to: Vector3) -> Vector2:
	var d := to - from
	return Vector2(atan2(-d.x, -d.z), atan2(d.y, Vector2(d.x, d.z).length()))


## Turn the view toward (yaw, pitch) at a limited speed, through the same look input a stick uses.
func _turn_to(i: PlayerInput, want: Vector2, delta: float, deg_per_sec: float) -> void:
	var max_step := deg_to_rad(deg_per_sec) * delta
	var dyaw := clampf(wrapf(want.x - player.look_yaw, -PI, PI), -max_step, max_step)
	var dpitch := clampf(want.y - player.look_pitch, -max_step, max_step)
	i.look = Vector2(-dyaw, -dpitch)


func _look_toward(i: PlayerInput, point: Vector3, delta: float, deg_per_sec: float) -> void:
	var a := _angles_to(player.camera.global_position, point)
	if point.y < 0.5:
		a.y = 0.0
	_turn_to(i, a, delta, deg_per_sec)


func _want_crouch(i: PlayerInput, crouch: bool) -> void:
	if _crouch_cd > 0.0 or player.is_downed:
		return
	var is_crouched := player.stance == Player.Stance.CROUCH
	if crouch != is_crouched:
		i.crouch_pressed = true
		_crouch_cd = 0.4


func _unstick(i: PlayerInput, delta: float) -> void:
	var moved := Vector2(player.global_position.x - _last_pos.x, player.global_position.z - _last_pos.z).length()
	_last_pos = player.global_position
	if _t < _unstick_until:
		i.move = _unstick_dir
		i.sprint = false
		return
	if i.move.length() > 0.3 and moved < 0.25 * delta and not player.is_downed and not i.interact:
		_stuck += delta
	else:
		_stuck = maxf(_stuck - delta * 1.5, 0.0)
	if _stuck > 0.75:
		_stuck = 0.0
		_repath = 0.0
		_path_goal = Vector3.INF
		_unstick_until = _t + 0.45
		# Pick the unobstructed side for a committed lateral + back step.
		var origin := player.global_position + Vector3(0.0, 0.9, 0.0)
		var right := Vector3(cos(player.look_yaw), 0.0, -sin(player.look_yaw))
		var space := player.get_world_3d().direct_space_state
		var r_blocked := not space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, origin + right * 1.1, Hitbox.LAYER_WORLD)).is_empty()
		var l_blocked := not space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, origin - right * 1.1, Hitbox.LAYER_WORLD)).is_empty()
		var lat := 1.0 if (l_blocked and not r_blocked) else (-1.0 if (r_blocked and not l_blocked) else (1.0 if _rng.randf() < 0.5 else -1.0))
		_unstick_dir = Vector2(lat * 0.85, 0.45).normalized()
		i.move = _unstick_dir
		i.sprint = false
