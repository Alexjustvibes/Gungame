class_name BotBrain
extends Node
## Drives a bot player. Runs on the host only and fills in a PlayerInput every
## physics tick, exactly like a human's controller, so bots obey all the same
## rules: sway, recoil, spread, tiny mags, slow reloads, slow heals, downed.
##
## What a bot does, most urgent first:
##   down      -> crawl toward a teammate / away from enemies
##   healing   -> keep holding heal (unless an enemy is right on top of it)
##   enemy seen in range -> fight: aim (with human-like error that settles), crouch
##                or hold cover, fire only with a clear line; reload behind cover.
##                Out of range: don't waste scarce ammo, close the distance instead.
##   teammate down and no enemy close -> go revive
##   hurt and nobody in sight -> heal
##   enemy downed nearby -> finish them
##   enemy last seen/heard somewhere -> push there, or flank wide (2nd bot)
##   otherwise -> advance with the team toward the enemy side

enum Mode { IDLE, ADVANCE, HUNT, FLANK, ENGAGE, COVER, HEAL, REVIVE, FINISH, DOWNED }

const PROFILES := {
	# reaction: s before the first shot at a new target; aim_err: how far off (deg) the
	# first aim is; settle: how fast that closes; floor: the shake that never goes away.
	"easy": {"reaction": 0.9, "aim_err": 7.0, "settle": 2.5, "floor": 2.4, "turn": 150.0,
		"fire_cone": 3.0, "extra_delay": 0.7, "head_chance": 0.0, "view": 50.0, "range": 28.0},
	"normal": {"reaction": 0.65, "aim_err": 5.0, "settle": 3.2, "floor": 1.6, "turn": 210.0,
		"fire_cone": 2.2, "extra_delay": 0.35, "head_chance": 0.1, "view": 62.0, "range": 36.0},
	"hard": {"reaction": 0.4, "aim_err": 3.0, "settle": 4.5, "floor": 0.9, "turn": 300.0,
		"fire_cone": 1.5, "extra_delay": 0.15, "head_chance": 0.25, "view": 72.0, "range": 46.0},
}
const HEAR_RANGE := 45.0
const MEMORY := 12.0          ## seconds a last-known position stays useful
## Within this of the enemy area, stop heading for it and start searching it.
const ARRIVE_RADIUS := 6.0
const CLOSE_AWARENESS := 6.0  ## notices you this close even from behind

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
var _stuck := 0.0
var _last_pos := Vector3.ZERO
var _strafe := 0.0
var _strafe_dir := 1.0
var _crouch_cd := 0.0
var _flank_spot := Vector3.INF
var _cover_spot := Vector3.INF
var _decide := 0.0
var _last_seen_enemy := -99.0
var _no_shot := 0.0             ## how long we've had a target but no clear line to it
var _reposition_until := -1.0   ## committed to moving to a new angle until then
var _roam := Vector3.INF
var _flank_sign := 1.0          ## which way this bot swings round when flanking (re-rolled each round)
var _rng := RandomNumberGenerator.new()


func setup(p: Player, m: Match, difficulty: String) -> void:
	player = p
	match_node = m
	level = difficulty if PROFILES.has(difficulty) else "normal"
	_skill = PROFILES[level]
	_rng.randomize()
	process_physics_priority = -10  # think before the player moves this tick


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
	_flank_sign = 1.0 if _rng.randf() < 0.5 else -1.0
	_roam = Vector3.INF
	_reposition_until = -1.0
	_no_shot = 0.0
	target = null
	_path = PackedVector3Array()
	_path_goal = Vector3.INF
	_flank_spot = Vector3.INF
	_cover_spot = Vector3.INF
	_last_seen_enemy = -99.0


# --- perception ---------------------------------------------------------------------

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
	return _clear_line(eye, head_of(e)) or _clear_line(eye, chest_of(e))


func _perceive() -> void:
	for e in _enemies():
		var key := str(e.name)
		var seen := can_see(e)
		if seen:
			_known[key] = {"pos": e.global_position, "time": _t, "seen": true}
			_last_seen_enemy = _t
		# Gunfire gives away your position.
		var shots: int = e.combat.shots_fired
		if shots > int(_heard_count.get(key, shots)) and e.global_position.distance_to(player.global_position) < HEAR_RANGE:
			if not seen:
				_known[key] = {"pos": e.global_position, "time": _t, "seen": false}
		_heard_count[key] = shots
	# Getting shot tells you roughly where from.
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
		# Stuck trading looks with someone behind cover: move to a new angle.
		if _no_shot > 4.0 and c.mag() > 0:
			_no_shot = 0.0
			_flank_spot = Vector3.INF
			_reposition_until = _t + 6.0
		if _t < _reposition_until and player.health.hp >= 40.0:
			mode = Mode.FLANK
			return
		var out_of_ammo := c.mag() == 0
		var hurt := player.health.hp < 40.0
		mode = Mode.COVER if (out_of_ammo or (hurt and _rng.randf() < 0.5)) else Mode.ENGAGE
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
	if player.health.hp < 60.0 and c.kits > 0 and _t - _last_seen_enemy > 2.5 and not far_seen:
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


## Reload when empty, or top up when nobody's been around for a bit.
func _wants_reload() -> bool:
	var c := player.combat
	if c.is_reloading() or c.reserve() <= 0 or c.mag() >= c.weapon().mag_size or mode == Mode.HEAL:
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
	var c := player.combat
	if _wants_reload():
		i.reload_pressed = true
	# This gun is completely empty: switch to the other one if it has anything left.
	var other := (c.current + 1) % c.weapons.size()
	if c.mag() == 0 and c.reserve() == 0 and c.mags[other] + c.reserves[other] > 0 \
			and c.action == PlayerCombat.Action.NONE:
		i.swap_weapon_pressed = true

	match mode:
		Mode.DOWNED:
			var mate := _closest(_mates().filter(func(m): return m.health.is_up()))
			if mate:
				_move_to(i, mate.global_position, delta, false)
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
				if d < 1.6:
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
					_want_crouch(i, false)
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
				if close:
					i.aim = true
					_look_toward(i, lk + Vector3(0, 1.2, 0), delta, 160.0)
				if lk.distance_to(player.global_position) < 3.0 or _path_done(lk):
					_known.clear()  # nothing here any more (or we can't get there)
		Mode.ADVANCE:
			_advance(i, delta)
		_:
			pass


func _engage(i: PlayerInput, delta: float, finishing: bool) -> void:
	if not _alive(target):
		return
	var c := player.combat
	var c0 := player.combat.shot_origin()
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
	_turn_to(i, want, delta, _skill.turn)
	_reaction -= delta
	var dist := target.global_position.distance_to(player.global_position)
	i.aim = dist < 70.0

	# Position: stay low at range, hold still to settle, strafe a little up close.
	_want_crouch(i, dist > 25.0)
	if dist < 14.0 and level != "easy":
		_strafe -= delta
		if _strafe <= 0.0:
			_strafe = _rng.randf_range(0.8, 1.8)
			_strafe_dir = -_strafe_dir if _rng.randf() < 0.7 else _strafe_dir
		i.move = Vector2(_strafe_dir * 0.6, 0)

	# Fire only when lined up, reaction spent, the gun has a clear line, and not too eager.
	var err := rad_to_deg(c.aim_direction().angle_to((aim_point - cam).normalized()))
	var gun_clear := _clear_line(c.shot_origin(), aim_point)
	_no_shot = 0.0 if gun_clear else _no_shot + delta
	var ready := _reaction <= 0.0 and _fire_wait <= 0.0 and c.can_fire() and c.mag() > 0
	if ready and gun_clear and err < _skill.fire_cone and player.is_aiming and not _fired_last:
		i.fire = true
		stats.shots += 1
		_fire_wait = c.weapon().fire_interval + _rng.randf_range(0.0, _skill.extra_delay)
		_aim_head = _rng.randf() < _skill.head_chance
	_fired_last = i.fire


func _take_cover(i: PlayerInput, delta: float) -> void:
	if _cover_spot == Vector3.INF or _t - _known_time() < 0.05 and not _spot_hides(_cover_spot):
		_cover_spot = _find_cover()
	if _cover_spot == Vector3.INF:
		# Nowhere to hide: crouch and keep fighting.
		_want_crouch(i, true)
		if _alive(target):
			_engage(i, delta, false)
		return
	var d := Vector2(_cover_spot.x - player.global_position.x, _cover_spot.z - player.global_position.z).length()
	if d > 0.6:
		_move_to(i, _cover_spot, delta, d > 8.0)
		if _alive(target):
			var want := _angles_to(player.camera.global_position, chest_of(target))
			_turn_to(i, want, delta, _skill.turn * 0.6)
	else:
		_want_crouch(i, true)
		if _alive(target):
			_turn_to(i, _angles_to(player.camera.global_position, chest_of(target)), delta, _skill.turn * 0.5)
		# Topped up and healthy enough: back to the fight.
		if player.combat.mag() > 0 and not player.combat.is_reloading() and player.health.hp >= 40.0:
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
	# On the way there: the anchor doesn't run off without its teammate.
	var goal := side
	var mates := _mates().filter(func(m): return m.health.is_up())
	if role != "flanker" and not mates.is_empty():
		var lead: Player = _closest(mates)
		if lead.global_position.distance_to(player.global_position) > 10.0:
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
	return _path_goal != Vector3.INF and _path_goal.distance_to(Vector3(goal.x, 0, goal.z)) < 1.5 \
		and _path_i >= _path.size() and _repath > 0.0


func _enemy_side() -> Vector3:
	if map:
		return map.team_area(1 - player.team)
	return Vector3(0, 0, -20.0) if player.team == 0 else Vector3(0, 0, 20.0)


# --- movement helpers ---------------------------------------------------------------------

func _nav_point(p: Vector3) -> Vector3:
	var rid := player.get_world_3d().navigation_map
	if NavigationServer3D.map_get_iteration_id(rid) == 0:
		return p
	var q := NavigationServer3D.map_get_closest_point(rid, p)
	return Vector3(q.x, 0.0, q.z)


func _move_to(i: PlayerInput, goal: Vector3, delta: float, sprint: bool) -> void:
	goal.y = 0.0
	_repath -= delta
	if _path_goal == Vector3.INF or _path_goal.distance_to(goal) > 1.5 or _repath <= 0.0 or _path_i >= _path.size():
		var rid := player.get_world_3d().navigation_map
		if NavigationServer3D.map_get_iteration_id(rid) > 0:
			_path = NavigationServer3D.map_get_path(rid, player.global_position, goal, true)
		else:
			_path = PackedVector3Array([goal])
		_path_i = 0
		_path_goal = goal
		_repath = 0.6
	# Next waypoint we haven't reached yet.
	while _path_i < _path.size():
		var wp := _path[_path_i]
		if Vector2(wp.x - player.global_position.x, wp.z - player.global_position.z).length() > 0.45:
			break
		_path_i += 1
	if _path_i >= _path.size():
		return
	var wp := _path[_path_i]
	var dir := Vector3(wp.x - player.global_position.x, 0, wp.z - player.global_position.z).normalized()
	var engaged := mode in [Mode.ENGAGE, Mode.COVER] or i.aim
	if not engaged:
		# Face where we're going; sprint on long, quiet stretches.
		var yaw := atan2(-dir.x, -dir.z)
		_turn_to(i, Vector2(yaw, 0.0), delta, 240.0)
		var busy := player.combat.action != PlayerCombat.Action.NONE or _wants_reload()  # sprinting drops reloads
		if sprint and not busy and player.stance == Player.Stance.STAND and absf(wrapf(yaw - player.look_yaw, -PI, PI)) < 0.5:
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
	if i.move.length() > 0.3 and moved < 0.25 * delta and not player.is_downed and i.interact == false:
		_stuck += delta
	else:
		_stuck = maxf(_stuck - delta, 0.0)
	if _stuck > 1.0:
		_stuck = 0.0
		_repath = 0.0
		_path_goal = Vector3.INF
		# Sidestep to break free.
		i.move = Vector2(_rng.randf_range(-1, 1), _rng.randf_range(-1, 1)).normalized()
