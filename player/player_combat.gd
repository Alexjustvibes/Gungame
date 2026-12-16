class_name PlayerCombat
extends Node
## Everything about shooting and staying alive for one player:
## weapons, ammo, reloads, sway, recoil, spread, bloom, penetration, melee,
## tactical throwables, hit detection and healing.
## Reads the same PlayerInput as movement, so bots and network players use it too.

signal fired(weapon: WeaponData)
signal hit_confirmed(is_head: bool, killed: bool)
signal ammo_changed
signal dry_fired

enum Action { NONE, RELOAD, SWAP, HEAL, THROW, MELEE }

const ThrowableRef := preload("res://combat/throwable.gd")
const TRIGGER_BUFFER_TIME := 0.065
const MELEE_RANGE := 1.4
const MELEE_DAMAGE := 55.0
const MELEE_TIME := 0.45
const THROW_RECOVERY_TIME := 0.25
const PING_COOLDOWN_TIME := 1.0

@export var heal_time := 4.0
@export var heal_amount := 60.0
@export var start_kits := 1
@export var max_kits := 2

var player: Player
var health: Health
var weapons: Array[WeaponData] = []
var mags: Array[int] = []
var reserves: Array[int] = []
var current := 0
var kits := 1
var tactical_id: StringName = &"smoke"
var tactical_charges := 1

var action: int = Action.NONE
var action_time := 0.0          ## time left on the current reload/swap/heal/throw/melee
var view_offset := Vector2.ZERO ## sway + recoil, radians (x = yaw, y = pitch)
var reticle_on_target := false  ## used for controller aim-slowdown
var muzzle_blocked := false     ## true when cover blocks shot_origin -> aim_point
var ping_cooldown := 0.0
var last_shot := {}             ## debug / tests: details of the most recent shot
var precision_test := false     ## tests only: removes sway and spread for exact aiming
var shots_fired := 0            ## bots "hear" gunfire by watching this go up

var _cooldown := 0.0
var _fire_was_down := false
var _fire_buffer := 0.0
var _burst_left := 0
var _burst_timer := 0.0
var _bloom := 0.0
var _sway_amp := 0.0            ## current sway size, degrees
var _sway_time := 0.0
var _sway_vec := Vector2.ZERO
var _recoil := Vector2.ZERO     ## recovering part of recoil, radians
var _noise := FastNoiseLite.new()
var _rng := RandomNumberGenerator.new()
var _swap_target := 0
var _action_duration := 0.0
var _throw_priming := false


func setup(p: Player, h: Health) -> void:
	player = p
	health = h
	weapons = [WeaponData.carbine(), WeaponData.pistol()]
	mags.clear()
	reserves.clear()
	for w in weapons:
		mags.append(w.mag_size)
		reserves.append(w.start_reserve)
	current = 0
	kits = start_kits
	tactical_id = &"smoke"
	tactical_charges = 1
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise.frequency = 0.35
	_noise.seed = randi()
	_rng.randomize()
	if player and not player.is_puppet():
		player.sync_net_loadout()


func set_loadout(primary_id: StringName, secondary_id: StringName, tact_id: StringName = &"smoke") -> void:
	var pw := WeaponData.by_id(primary_id)
	if pw.slot_type != 0:
		pw = WeaponData.carbine()
	var sw := WeaponData.by_id(secondary_id)
	if sw.slot_type != 1:
		sw = WeaponData.pistol()
	weapons = [pw, sw]
	mags.clear()
	reserves.clear()
	for w in weapons:
		mags.append(w.mag_size)
		reserves.append(w.start_reserve)
	current = 0
	tactical_id = tact_id if tact_id in [&"smoke", &"frag"] else &"smoke"
	tactical_charges = 1
	action = Action.NONE
	action_time = 0.0
	_action_duration = 0.0
	_throw_priming = false
	_cooldown = 0.0
	_fire_buffer = 0.0
	_burst_left = 0
	_bloom = 0.0
	_recoil = Vector2.ZERO
	if player and not player.is_puppet():
		player.sync_net_loadout()
	ammo_changed.emit()


func weapon() -> WeaponData:
	return weapons[current]


func mag() -> int:
	return mags[current]


func reserve() -> int:
	return reserves[current]


func is_reloading() -> bool:
	return action == Action.RELOAD


func is_healing() -> bool:
	return action == Action.HEAL


func busy_fraction() -> float:
	## 0..1 progress of the current reload/swap/heal/melee (for the HUD).
	if action == Action.NONE or _throw_priming:
		return 0.0
	var total := _action_total()
	if total <= 0.0:
		return 0.0
	return 1.0 - action_time / total


## Called by Player every physics tick, after look and before movement.
func tick(delta: float) -> void:
	ping_cooldown = maxf(ping_cooldown - delta, 0.0)
	if health.dead or player.is_downed:
		action = Action.NONE
		_throw_priming = false
		_burst_left = 0
		_fire_buffer = 0.0
		muzzle_blocked = false
		reticle_on_target = false
		_fire_was_down = player.input.fire
		_update_sway(delta)
		if player.is_downed and player.input.ping_pressed and ping_cooldown <= 0.0:
			_try_ping()
		return

	var input := player.input
	_cooldown = maxf(_cooldown - delta, 0.0)
	_fire_buffer = maxf(_fire_buffer - delta, 0.0)
	_bloom = maxf(_bloom - weapon().bloom_decay * delta, 0.0)

	_update_action(delta, input)
	_update_sway(delta)
	_update_recoil(delta)

	var fire_pressed := input.fire and not _fire_was_down
	_fire_was_down = input.fire
	var w := weapon()

	# Interrupt shell-by-shell reload when fire is pressed with >= 1 round chambered.
	if action == Action.RELOAD and w.shell_reload and mag() >= 1 and fire_pressed \
			and not player.is_sprinting and player.interact_progress <= 0.0:
		action = Action.NONE
		action_time = 0.0

	if _burst_left > 0:
		_tick_burst(delta)
	elif w.fire_mode == WeaponData.FireMode.AUTO:
		if input.fire and can_fire():
			_try_fire(fire_pressed)
	elif w.fire_mode == WeaponData.FireMode.BURST:
		if fire_pressed and can_fire():
			_try_fire(true)
	else:
		if fire_pressed:
			if can_fire() or (action == Action.NONE and _cooldown > 0.0 \
					and not player.is_sprinting and player.interact_progress <= 0.0):
				_fire_buffer = TRIGGER_BUFFER_TIME
		if _fire_buffer > 0.0 and can_fire():
			_fire_buffer = 0.0
			_try_fire(true)

	if input.ping_pressed and ping_cooldown <= 0.0:
		_try_ping()

	reticle_on_target = false
	muzzle_blocked = false
	if player.is_aiming and (player.is_local or not player.is_bot):
		var cam_origin := _camera_origin()
		var cam_dir := aim_direction()
		var cam_hit := _ray(cam_origin, cam_dir, 120.0)
		if player.is_local:
			reticle_on_target = cam_hit.has("collider") and cam_hit.collider is Hitbox
		var aim_point: Vector3 = cam_hit.get("position", cam_origin + cam_dir * 120.0)
		var origin := shot_origin()
		var to_aim := aim_point - origin
		var dist_to_aim := to_aim.length()
		if dist_to_aim > 0.5:
			var block := _world_ray(origin, to_aim / dist_to_aim, dist_to_aim)
			if block.has("position"):
				muzzle_blocked = (dist_to_aim - origin.distance_to(block.position)) > 0.35


func _tick_burst(delta: float) -> void:
	var w := weapon()
	if action != Action.NONE or player.is_sprinting or player.interact_progress > 0.0 or mag() <= 0:
		_burst_left = 0
		return
	_burst_timer -= delta
	if _burst_timer > 0.0:
		return
	_burst_left -= 1
	_fire_single(w)
	if _burst_left > 0 and mag() > 0:
		_burst_timer = w.burst_interval
	else:
		_burst_left = 0
		_cooldown = w.fire_interval


func _update_action(delta: float, input: PlayerInput) -> void:
	var want_slot := -1
	if input.weapon_slot >= 0 and input.weapon_slot < weapons.size():
		want_slot = input.weapon_slot
	elif input.swap_weapon_pressed and weapons.size() > 1:
		want_slot = (current + 1) % weapons.size()

	# Start new actions or handle interruptions.
	if action == Action.NONE:
		if player.interact_progress > 0.0:
			pass  # hands busy reviving / finishing
		elif input.melee_pressed and not player.is_sprinting:
			_perform_melee()
		elif input.tactical_released and tactical_charges > 0 and not player.is_sprinting:
			_execute_throw()
		elif input.tactical_held and tactical_charges > 0 and not player.is_sprinting:
			action = Action.THROW
			_throw_priming = true
			action_time = 0.0
			_action_duration = 0.0
		elif input.heal and kits > 0 and health.hp < health.max_hp and not player.is_sprinting:
			_start(Action.HEAL, heal_time)
		elif want_slot >= 0 and want_slot != current:
			_swap_target = want_slot
			_start(Action.SWAP, weapons[_swap_target].equip_time)
		elif input.reload_pressed and mag() < weapon().mag_size and reserve() > 0:
			_start(Action.RELOAD, weapon().reload_time)
	elif action == Action.RELOAD:
		if player.is_sprinting:
			action = Action.NONE  # sprinting drops the reload: commit or don't
		elif input.melee_pressed:
			_perform_melee()
		elif want_slot >= 0 and want_slot != current:
			_swap_target = want_slot
			_start(Action.SWAP, weapons[_swap_target].equip_time)
	elif action == Action.SWAP:
		if want_slot >= 0:
			if want_slot == current:
				action = Action.NONE
			elif want_slot != _swap_target:
				_swap_target = want_slot
				_start(Action.SWAP, weapons[_swap_target].equip_time)
	elif action == Action.HEAL:
		if not input.heal:
			action = Action.NONE  # let go = start over
	elif action == Action.THROW and _throw_priming:
		if player.is_sprinting or player.interact_progress > 0.0:
			action = Action.NONE
			_throw_priming = false
		elif input.tactical_released:
			_execute_throw()
		return

	if action == Action.NONE:
		return
	action_time -= delta
	if action_time > 0.0:
		return
	match action:
		Action.RELOAD:
			var w := weapon()
			if w.shell_reload:
				if mag() < w.mag_size and reserve() > 0:
					mags[current] += 1
					reserves[current] -= 1
					ammo_changed.emit()
				if mag() < w.mag_size and reserve() > 0:
					_play_reload_fx(&"shell", w.id)
					action = Action.RELOAD
					action_time = w.reload_time
					_action_duration = w.reload_time
					return
				_play_reload_fx(&"end", w.id)
			else:
				var take := mini(w.mag_size - mag(), reserve())
				mags[current] += take
				reserves[current] -= take
				_play_reload_fx(&"end", w.id)
		Action.SWAP:
			current = _swap_target
			_bloom = 0.0
			_burst_left = 0
			_call_audio(&"play_swap", [player.global_position, weapon().id, false])
		Action.HEAL:
			kits -= 1
			_call_audio(&"play_heal", [player.global_position, &"done"])
			if multiplayer.is_server():
				health.heal(heal_amount)
			else:
				player.rpc_id(1, "_rpc_request_heal", heal_amount)
		Action.THROW, Action.MELEE:
			pass
	action = Action.NONE
	ammo_changed.emit()


func _start(a: int, t: float) -> void:
	action = a
	action_time = t
	_action_duration = t
	_throw_priming = false
	_burst_left = 0
	if a == Action.RELOAD:
		_play_reload_fx(&"start", weapon().id)
	elif a == Action.SWAP:
		_call_audio(&"play_swap", [player.global_position, weapons[_swap_target].id, true])
	elif a == Action.HEAL:
		_call_audio(&"play_heal", [player.global_position, &"start"])


func _action_total() -> float:
	if _action_duration > 0.0:
		return _action_duration
	match action:
		Action.RELOAD: return weapon().reload_time
		Action.SWAP: return weapons[_swap_target].equip_time
		Action.HEAL: return heal_time
		Action.THROW: return THROW_RECOVERY_TIME
		Action.MELEE: return MELEE_TIME
	return 0.0


func can_fire() -> bool:
	return action == Action.NONE and _cooldown <= 0.0 and not player.is_sprinting and health.is_up() \
		and player.interact_progress <= 0.0


func _try_fire(allow_dry := true) -> void:
	if not can_fire():
		return
	if mag() <= 0:
		if allow_dry:
			dry_fired.emit()
			_play_dry_fire_fx(weapon().id)
			_fire_buffer = 0.0
			if reserve() > 0:
				_start(Action.RELOAD, weapon().reload_time)
		return
	var w := weapon()
	if w.fire_mode == WeaponData.FireMode.BURST:
		_burst_left = maxi(w.burst_count - 1, 0)
		_burst_timer = w.burst_interval
	_fire_single(w)


func _fire_single(w: WeaponData) -> void:
	mags[current] -= 1
	shots_fired += 1
	if w.fire_mode == WeaponData.FireMode.BURST and _burst_left > 0:
		_cooldown = w.burst_interval
	else:
		_cooldown = w.fire_interval

	var spread := 0.0 if precision_test else _spread_deg()
	var dir := _apply_spread(aim_direction(), spread)
	_bloom = minf(_bloom + w.bloom_per_shot_deg, w.max_bloom_deg)
	var cam_origin := _camera_origin()
	# 1) Find what the reticle is pointing at from the camera.
	var cam_hit := _ray(cam_origin, dir, 300.0)
	var aim_point: Vector3 = cam_hit.get("position", cam_origin + dir * 300.0)
	# 2) The bullet actually leaves from the gun, so cover between you and the
	#    target still blocks it even if the over-the-shoulder camera can see past.
	var origin := shot_origin()
	var to_target := aim_point - origin
	var shot_dir := to_target.normalized() if to_target.length() > 0.5 else dir
	# 3) The host decides what got hit. On the host (or offline) that happens
	#    right here; a client shows its own shot instantly and asks the host.
	if multiplayer.is_server():
		server_resolve_shot(origin, shot_dir, current)
	else:
		for pdir in _pellet_dirs(shot_dir, w):
			var res := _trace_bullet(origin, pdir, w)
			var impact := Fx.impact_of(res.hit)
			_fx_shot(player.muzzle_position(), res.end, res.normal, impact, w, false, res.surface, res.exit_pos)
		player.rpc_id(1, "_rpc_request_shot", origin, shot_dir, current)

	# Recoil: a share is permanent (you pull it down), the rest recovers by itself.
	var kick := Vector2(
		deg_to_rad(_rng.randf_range(-w.recoil_yaw_deg, w.recoil_yaw_deg)),
		deg_to_rad(w.recoil_pitch_deg * _rng.randf_range(0.85, 1.15)))
	var crouch_mul := 0.8 if player.stance == Player.Stance.CROUCH else 1.0
	kick *= crouch_mul
	player.look_yaw -= kick.x * w.recoil_kept
	player.look_pitch = clampf(player.look_pitch + kick.y * w.recoil_kept,
		deg_to_rad(player.pitch_min_deg), deg_to_rad(player.pitch_max_deg))
	_recoil += Vector2(-kick.x, kick.y) * (1.0 - w.recoil_kept)
	_sway_amp += 0.5 * w.sway_scale  # shots unsettle your aim
	view_offset = _sway_rad() + _recoil  # zero 1-tick recoil lag
	player.add_camera_kick(
		0.65 * w.cam_kick * crouch_mul,
		_rng.randf_range(-0.35, 0.35) * w.cam_kick * crouch_mul,
		_rng.randf_range(-0.9, 0.9) * w.cam_kick * crouch_mul,
		1.4 * w.cam_kick * crouch_mul)

	fired.emit(w)
	ammo_changed.emit()


## Host only: trace a shot (including pellets & cover penetration), apply damage,
## tell the shooter if they hit, and show the shot to everyone else.
func server_resolve_shot(origin: Vector3, shot_dir: Vector3, weapon_index: int) -> void:
	if player.is_dead or player.is_downed or player.frozen:
		return
	var m := player.get_tree().get_first_node_in_group("match") as Match
	if m != null and m.phase in [Match.Phase.ROUND_OVER, Match.Phase.MATCH_OVER]:
		return
	var w := weapons[clampi(weapon_index, 0, weapons.size() - 1)]
	if player.get_multiplayer_authority() != multiplayer.get_unique_id():
		shots_fired += 1  # a client's shot: count it here so the host's bots hear it

	var any_landed := false
	var any_head := false
	var any_killed := false
	var total_dealt := 0.0
	var last_trace := {}
	var per_victim := {}  # Player -> {dmg, head, was_downed, killed}

	for pdir in _pellet_dirs(shot_dir, w):
		var res := _trace_bullet(origin, pdir, w)
		last_trace = res
		var hit: Dictionary = res.hit
		var end: Vector3 = res.end
		var normal: Vector3 = res.normal
		var surface: StringName = res.surface
		var exit_pos: Vector3 = res.exit_pos
		var is_head := false
		if hit.has("collider") and hit.collider is Hitbox:
			var hb: Hitbox = hit.collider
			var victim := hb.entity as Player
			var friendly := victim != null and player.team >= 0 and victim.team == player.team
			if not hb.health.dead and not friendly:  # no friendly fire
				any_landed = true
				is_head = hb.is_head()
				any_head = any_head or is_head
				var dealt := w.damage_at(origin.distance_to(end)) * (w.head_multiplier if is_head else 1.0) * float(res.atten)
				total_dealt += dealt
				var pre_downed := hb.health.downed
				if victim != null and not per_victim.has(victim):
					per_victim[victim] = {"dmg": 0.0, "head": false, "was_downed": pre_downed, "killed": false}
					victim._suppress_health_broadcast = true
				hb.health.take_damage(dealt, is_head, player)
				var killed := hb.health.dead or (hb.health.downed and not pre_downed)
				any_killed = any_killed or killed
				if victim != null:
					var pv: Dictionary = per_victim[victim]
					pv.dmg += dealt
					pv.head = pv.head or is_head
					pv.killed = pv.killed or killed
		var impact := Fx.impact_of(hit)
		_fx_shot(player.muzzle_position(), end, normal, impact, w, is_head, surface, exit_pos)
		if Net.is_online():
			var shooter := player.get_multiplayer_authority()
			for peer in multiplayer.get_peers():
				if peer != shooter:
					player.rpc_id(peer, "_rpc_shot_fx", end, normal, impact, weapon_index, is_head, surface, exit_pos)

	# Send hitmarker BEFORE victim health broadcast so clients never see HP drop ahead of hit confirm,
	# and multi-pellet shotgun hits coalesce into a single health RPC per victim.
	var shooter_id := player.get_multiplayer_authority()
	if any_landed:
		if shooter_id == multiplayer.get_unique_id():
			hit_confirmed.emit(any_head, any_killed)
		else:
			player.rpc_id(shooter_id, "_rpc_hit_confirm", any_head, any_killed)

	for victim in per_victim:
		victim._suppress_health_broadcast = false
		victim._broadcast_health()
		var pv: Dictionary = per_victim[victim]
		_report_hit(victim, pv.was_downed, pv.dmg, pv.head, pv.killed, w.id)
		victim.send_damage_cue(origin, pv.dmg, pv.head)

	last_shot = {
		"origin": origin,
		"end": last_trace.get("end", origin + shot_dir * 300.0),
		"hit": last_trace.get("hit", {}),
		"damage": total_dealt,
		"head": any_head,
		"exit_pos": last_trace.get("exit_pos", Vector3.INF),
	}


func play_remote_shot_fx(end: Vector3, normal: Vector3, impact: int, weapon_index: int,
		is_head: bool, surface: StringName, exit_pos: Vector3) -> void:
	var w := weapons[clampi(weapon_index, 0, weapons.size() - 1)]
	_fx_shot(player.muzzle_position(), end, normal, impact, w, is_head, surface, exit_pos)


func _pellet_dirs(shot_dir: Vector3, w: WeaponData) -> Array[Vector3]:
	var out: Array[Vector3] = []
	if w.pellets <= 1:
		out.append(shot_dir)
		return out
	var spread := 0.0 if precision_test else w.pellet_spread_deg
	for i in w.pellets:
		out.append(_apply_spread(shot_dir, spread))
	return out


func _trace_bullet(origin: Vector3, dir: Vector3, w: WeaponData) -> Dictionary:
	var hit := _ray(origin, dir, 300.0)
	var end: Vector3 = hit.get("position", origin + dir * 300.0)
	var normal: Vector3 = hit.get("normal", Vector3.UP)
	var surface: StringName = _impact_surface(hit)
	var exit_pos := Vector3.INF
	var atten := 1.0

	if hit.has("collider") and not (hit.collider is Hitbox) and w.penetration_power > 0.0 \
			and surface in [&"wood", &"metal"]:
		var entry: Vector3 = hit.position
		var probe_len := w.penetration_power + 0.04
		var space := player.get_world_3d().direct_space_state
		# Find if another world collider sits inside probe_len behind entry so reverse ray stays outside it.
		var fwd_q := PhysicsRayQueryParameters3D.create(entry + dir * 0.005, entry + dir * probe_len, Hitbox.LAYER_WORLD)
		if hit.collider is CollisionObject3D:
			fwd_q.exclude = [(hit.collider as CollisionObject3D).get_rid()]
		var next_hit := space.intersect_ray(fwd_q)
		var probe_start := entry + dir * probe_len
		if next_hit.has("position"):
			probe_start = next_hit.position - dir * 0.005
		if probe_start.distance_to(entry) > 0.01:
			var rev_q := PhysicsRayQueryParameters3D.create(probe_start, entry + dir * 0.002, Hitbox.LAYER_WORLD)
			rev_q.hit_from_inside = true
			var rev_hit := space.intersect_ray(rev_q)
			if rev_hit.has("position") and rev_hit.position.distance_to(probe_start) > 0.01:
				var candidate_exit: Vector3 = rev_hit.position
				var thickness := entry.distance_to(candidate_exit)
				if thickness <= w.penetration_power:
					exit_pos = candidate_exit
					atten = clampf(1.0 - 0.5 * (thickness / maxf(w.penetration_power, 0.01)), 0.35, 0.85)
					if surface == &"metal":
						atten *= 0.8
					var cont_origin := exit_pos + dir * 0.02
					var used := origin.distance_to(cont_origin)
					if used < 300.0:
						var hit2 := _ray(cont_origin, dir, 300.0 - used)
						if hit2.has("position"):
							hit = hit2
							end = hit2.position
							normal = hit2.get("normal", Vector3.UP)
							surface = _impact_surface(hit2)
						else:
							hit = {}
							end = cont_origin + dir * (300.0 - used)
							normal = Vector3.UP
							surface = &""
	return {
		"hit": hit,
		"end": end,
		"normal": normal,
		"surface": surface,
		"exit_pos": exit_pos,
		"atten": atten,
	}


func _impact_surface(hit: Dictionary) -> StringName:
	if not hit.has("collider"):
		return &""
	if Fx.has_method("impact_surface"):
		return StringName(Fx.call("impact_surface", hit))
	var col: Object = hit.collider
	if col != null:
		if col.has_meta("surface"):
			return StringName(str(col.get_meta("surface")))
		if col is Node:
			if (col as Node).is_in_group("wood"):
				return &"wood"
			if (col as Node).is_in_group("metal"):
				return &"metal"
	return &"concrete"


# --- melee, throwables, supply & ping --------------------------------------------

func _perform_melee() -> void:
	_start(Action.MELEE, MELEE_TIME)
	if player.soldier and player.soldier.has_method("on_melee"):
		player.soldier.call("on_melee")
	_call_audio(&"play_melee", [player.global_position, false])
	var origin := shot_origin()
	var dir := aim_direction()
	if multiplayer.is_server():
		server_resolve_melee(origin, dir)
	else:
		player.rpc_id(1, "_rpc_request_melee", origin, dir)


func server_resolve_melee(origin: Vector3, dir: Vector3) -> void:
	if player.is_dead or player.is_downed or player.frozen:
		return
	var m := player.get_tree().get_first_node_in_group("match") as Match
	if m != null and m.phase in [Match.Phase.ROUND_OVER, Match.Phase.MATCH_OVER]:
		return

	var target_hb: Hitbox = null
	var hit := _ray(origin, dir, MELEE_RANGE)
	if hit.has("collider") and hit.collider is Hitbox:
		var cand := hit.collider as Hitbox
		var vic := cand.entity as Player
		var friendly := vic != null and player.team >= 0 and vic.team == player.team
		if not cand.health.dead and not friendly:
			target_hb = cand
	if target_hb == null:
		target_hb = _find_melee_hitbox(origin, dir)
	if target_hb == null:
		return

	_call_audio(&"play_melee", [target_hb.global_position, true])
	var victim := target_hb.entity as Player
	var was_downed := target_hb.health.downed
	target_hb.health.take_damage(MELEE_DAMAGE, false, player)
	var killed := target_hb.health.dead or (target_hb.health.downed and not was_downed)
	if victim:
		_report_hit(victim, was_downed, MELEE_DAMAGE, false, killed, &"melee")
		victim.send_damage_cue(player.global_position, MELEE_DAMAGE, false)
	var shooter := player.get_multiplayer_authority()
	if shooter == multiplayer.get_unique_id():
		hit_confirmed.emit(false, killed)
	else:
		player.rpc_id(shooter, "_rpc_hit_confirm", false, killed)


func _find_melee_hitbox(origin: Vector3, dir: Vector3) -> Hitbox:
	var space := player.get_world_3d().direct_space_state
	var flat_fwd := Vector3(dir.x, 0.0, dir.z)
	flat_fwd = flat_fwd.normalized() if flat_fwd.length_squared() > 0.001 else -player.body.global_basis.z
	var probes := [
		origin + dir * 0.75,
		player.global_position + Vector3(0, 0.55, 0) + flat_fwd * 0.7,
	]
	var q := PhysicsShapeQueryParameters3D.new()
	var sph := SphereShape3D.new()
	sph.radius = 0.45
	q.shape = sph
	q.collision_mask = Hitbox.LAYER_HITBOX
	q.collide_with_areas = true
	q.collide_with_bodies = false
	q.exclude = player.own_rids()
	var best: Hitbox = null
	var best_dist := INF
	for probe_pos in probes:
		q.transform = Transform3D(Basis(), probe_pos)
		for entry in space.intersect_shape(q, 16):
			var hb := entry.get("collider") as Hitbox
			if hb == null or hb.health == null or hb.health.dead:
				continue
			var victim := hb.entity as Player
			if victim != null and player.team >= 0 and victim.team == player.team:
				continue
			var to_hb := hb.global_position - player.global_position
			var flat_to := Vector3(to_hb.x, 0.0, to_hb.z)
			if flat_to.length() > MELEE_RANGE + 0.2:
				continue
			if flat_to.length() > 0.25 and flat_to.normalized().dot(flat_fwd) < 0.2:
				continue
			var dist := origin.distance_to(hb.global_position)
			if dist > MELEE_RANGE + 0.35 or dist >= best_dist:
				continue
			var los := _world_ray(origin, (hb.global_position - origin).normalized(), dist)
			if los.is_empty():
				best = hb
				best_dist = dist
	return best


func _execute_throw() -> void:
	if tactical_charges <= 0:
		action = Action.NONE
		_throw_priming = false
		return
	_throw_priming = false
	tactical_charges -= 1
	action = Action.THROW
	action_time = THROW_RECOVERY_TIME
	_action_duration = THROW_RECOVERY_TIME
	var dir := aim_direction()
	var base := shot_origin()
	var probe := _world_ray(base, dir, 0.5)
	var origin: Vector3 = probe.position - dir * 0.12 if probe.has("position") else base + dir * 0.4
	var vel := dir * 16.5 + Vector3(0, 3.2, 0)
	_call_audio(&"play_throwable", [origin, tactical_id, &"throw"])
	if player.soldier and player.soldier.has_method("on_throw"):
		player.soldier.call("on_throw")
	ammo_changed.emit()
	if multiplayer.is_server():
		server_spawn_throwable(origin, vel, tactical_id)
	else:
		ThrowableRef.spawn(world_parent(), tactical_id, origin, vel, player, false)
		player.rpc_id(1, "_rpc_request_throw", origin, vel, tactical_id)


func server_spawn_throwable(origin: Vector3, vel: Vector3, kind: StringName) -> void:
	if player.is_dead or player.is_downed or player.frozen:
		return
	var valid_kind := kind if kind in [&"smoke", &"frag"] else &"smoke"
	var clamped_vel := vel.normalized() * minf(vel.length(), 30.0) if vel.length_squared() > 0.001 else Vector3.ZERO
	var shooter := player.get_multiplayer_authority()
	if shooter != multiplayer.get_unique_id():
		tactical_charges = maxi(tactical_charges - 1, 0)
	ThrowableRef.spawn(world_parent(), valid_kind, origin, clamped_vel, player, true)
	if Net.is_online():
		for peer in multiplayer.get_peers():
			if peer != shooter:
				player.rpc_id(peer, "_rpc_spawn_throwable", origin, clamped_vel, valid_kind)


func apply_supply_drop(play_audio := true) -> void:
	if weapons.size() > 0:
		reserves[0] = mini(reserves[0] + 3, weapons[0].max_reserve)
	if weapons.size() > 1:
		reserves[1] = mini(reserves[1] + 4, weapons[1].max_reserve)
	if kits == 0:
		kits = mini(kits + 1, max_kits)
	if play_audio:
		_call_audio(&"play_pickup", [player.global_position])
	ammo_changed.emit()


func _try_ping() -> void:
	ping_cooldown = PING_COOLDOWN_TIME
	var origin := _camera_origin()
	var dir := aim_direction()
	var hit := _ray(origin, dir, 150.0)
	if not hit.has("position"):
		return
	var pos: Vector3 = hit.position
	var kind := 0
	if hit.has("collider") and hit.collider is Hitbox:
		var vic := (hit.collider as Hitbox).entity as Player
		if vic != null and (player.team < 0 or vic.team != player.team):
			kind = 1
	if multiplayer.is_server():
		player.server_ping(pos, kind)
	else:
		player.rpc_id(1, "_rpc_request_ping", pos, kind)


func world_parent() -> Node:
	var scene := player.get_tree().current_scene
	return scene if scene else player.get_parent()


# --- spread, sway, recoil & ray helpers ----------------------------------------

func spread_degrees() -> float:
	return _spread_deg()


func _spread_deg() -> float:
	var w := weapon()
	var speed_frac := clampf(Vector3(player.velocity.x, 0, player.velocity.z).length() / player.walk_speed, 0.0, 1.5)
	var s := w.aim_spread_deg if player.is_aiming else w.hip_spread_deg
	s += w.move_spread_deg * speed_frac * (1.0 if player.is_aiming else 2.0)
	s += _bloom
	if player.stance == Player.Stance.CROUCH:
		s *= 0.8
	return s


func _update_sway(delta: float) -> void:
	var w := weapon()
	var speed_frac := clampf(Vector3(player.velocity.x, 0, player.velocity.z).length() / player.walk_speed, 0.0, 1.7)
	# Target sway in degrees: a little even when still (breathing), a lot when moving.
	var target := 0.35 + 1.4 * speed_frac
	if player.is_sprinting:
		target += 1.0
	if player.stance == Player.Stance.CROUCH:
		target *= 0.6
	target *= w.sway_scale
	if not player.is_aiming:
		target *= 0.5  # hip view sways less visibly; hip spread does the work
	# Gets shaky fast, settles slowly: you have to stop and breathe to be accurate.
	var rate := 6.0 if target > _sway_amp else 1.4
	_sway_amp = lerpf(_sway_amp, target, 1.0 - exp(-rate * delta))
	_sway_time += delta
	_sway_vec = Vector2(
		_noise.get_noise_2d(_sway_time * 10.0, 0.0),
		_noise.get_noise_2d(0.0, _sway_time * 10.0) * 0.7 + sin(_sway_time * 1.6) * 0.25)
	view_offset = _sway_rad() + _recoil


func _sway_rad() -> Vector2:
	return Vector2.ZERO if precision_test else _sway_vec * deg_to_rad(_sway_amp)


func _update_recoil(delta: float) -> void:
	_recoil = _recoil.lerp(Vector2.ZERO, 1.0 - exp(-7.0 * delta))
	view_offset = _sway_rad() + _recoil


func sway_degrees() -> float:
	return _sway_amp


## Where the crosshair points, including sway and recoil.
func aim_direction() -> Vector3:
	var yaw := player.look_yaw + view_offset.x
	var pitch := player.look_pitch + view_offset.y
	return (Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch) * Vector3.FORWARD).normalized()


func shot_origin() -> Vector3:
	var h := 1.5
	if player.stance == Player.Stance.CROUCH:
		h = 1.2 if player.is_aiming else 0.9  # crouch-aim pops you up over low cover
	return player.global_position + Vector3(0, h, 0)


func _camera_origin() -> Vector3:
	# Start the camera ray level with the player, so nothing between the camera
	# and your own back can be hit.
	var cam := player.camera.global_position
	var dir := aim_direction()
	var along := (player.global_position + Vector3.UP * 1.4 - cam).dot(dir)
	return cam + dir * maxf(along, 0.0)


func _apply_spread(dir: Vector3, deg: float) -> Vector3:
	if deg <= 0.0:
		return dir
	var angle := deg_to_rad(deg) * sqrt(_rng.randf())
	var spin := _rng.randf() * TAU
	var side := dir.cross(Vector3.UP).normalized()
	if side.length() < 0.1:
		side = Vector3.RIGHT
	var up := side.cross(dir).normalized()
	var offset := (side * cos(spin) + up * sin(spin)) * tan(angle)
	return (dir + offset).normalized()


func _ray(from: Vector3, dir: Vector3, length: float) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, from + dir * length, Hitbox.SHOT_MASK)
	q.collide_with_areas = true
	q.exclude = player.own_rids()
	return player.get_world_3d().direct_space_state.intersect_ray(q)


func _world_ray(from: Vector3, dir: Vector3, length: float) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, from + dir * length, Hitbox.LAYER_WORLD)
	q.exclude = player.own_rids()
	return player.get_world_3d().direct_space_state.intersect_ray(q)


func _report_hit(victim: Player, was_downed: bool, dealt := 0.0, is_head := false,
		killed := false, weapon_id: StringName = &"carbine") -> void:
	var m := player.get_tree().get_first_node_in_group("match")
	if m == null:
		return
	if m.has_method("record_damage"):
		m.call("record_damage", player, victim, dealt, is_head)
	var text := ""
	if victim.health.dead and was_downed:
		text = "%s finished %s" % [player.display_name, victim.display_name]
	elif victim.health.dead:
		text = "%s killed %s" % [player.display_name, victim.display_name]
	elif victim.health.downed and not was_downed:
		text = "%s downed %s" % [player.display_name, victim.display_name]
	if text == "":
		return
	if m.has_method("record_hit_event"):
		m.call("record_hit_event", player, victim, was_downed, String(weapon_id), is_head)
	elif m.has_method("announce_feed"):
		var kind := "finish" if (victim.health.dead and was_downed) else ("kill" if victim.health.dead else "down")
		m.call("announce_feed", kind, player, victim, String(weapon_id), is_head)
	m.call("announce_event", text)


func _fx_shot(muzzle: Vector3, end: Vector3, normal: Vector3, impact: int, w: WeaponData,
		is_head: bool, surface: StringName, exit_pos: Vector3) -> void:
	var argc := 4
	for info in Fx.get_method_list():
		if info.name == "shot":
			argc = info.args.size()
			break
	if argc >= 11:
		var eject := Transform3D()
		if player.soldier and player.soldier.has_method("eject_xform"):
			eject = player.soldier.call("eject_xform")
		Fx.call("shot", muzzle, end, impact, w.loudness, normal, w.id, is_head, surface, eject, player, exit_pos)
	else:
		Fx.shot(muzzle, end, impact, w.loudness)


func _play_dry_fire_fx(weapon_id: StringName) -> void:
	var audio := get_node_or_null("/root/Audio")
	if audio and audio.has_method("play_click"):
		_call_audio(&"play_click", [player.global_position, weapon_id])
	else:
		Fx.play_click(player.global_position)


func _play_reload_fx(stage: StringName, weapon_id: StringName) -> void:
	var audio := get_node_or_null("/root/Audio")
	if audio and audio.has_method("play_reload_stage"):
		_call_audio(&"play_reload_stage", [player.global_position, weapon_id, stage])
		return
	if stage == &"start":
		Fx.play_reload_start(player.global_position)
	else:
		Fx.play_reload_done(player.global_position)


func _call_audio(method: StringName, args: Array) -> void:
	var audio := get_node_or_null("/root/Audio")
	if audio == null or not audio.has_method(method):
		return
	var argc := args.size()
	for info in audio.get_method_list():
		if info.name == String(method):
			argc = mini(args.size(), info.args.size())
			break
	audio.callv(method, args.slice(0, argc))


func add_ammo(amount: int) -> void:
	reserves[current] = mini(reserves[current] + amount, weapon().max_reserve)
	ammo_changed.emit()


func refill() -> void:
	for i in weapons.size():
		mags[i] = weapons[i].mag_size
		reserves[i] = weapons[i].start_reserve
	kits = start_kits
	tactical_charges = 1
	action = Action.NONE
	action_time = 0.0
	_action_duration = 0.0
	_throw_priming = false
	_cooldown = 0.0
	_fire_buffer = 0.0
	_burst_left = 0
	_bloom = 0.0
	_recoil = Vector2.ZERO
	ammo_changed.emit()
