class_name PlayerCombat
extends Node
## Everything about shooting and staying alive for one player:
## weapons, ammo, reloads, sway, recoil, spread, hit detection and healing.
## Reads the same PlayerInput as movement, so bots and network players use it too.
##
## Feel rules:
##  - Aim sway drifts slowly and only settles if you stay still (crouch settles it more).
##  - Recoil kicks hard. Part of it recovers on its own, the rest you pull down.
##  - Semi-auto only: one press = one shot.
##  - Tiny ammo pools and slow reloads. Sprinting or swapping cancels a reload.
##  - Healing takes 4 seconds, slows you to a crawl and blocks aiming and shooting.

signal fired(weapon: WeaponData)
signal hit_confirmed(is_head: bool, killed: bool)
signal ammo_changed
signal dry_fired

enum Action { NONE, RELOAD, SWAP, HEAL }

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

var action: int = Action.NONE
var action_time := 0.0          ## time left on the current reload/swap/heal
var view_offset := Vector2.ZERO ## sway + recoil, radians (x = yaw, y = pitch)
var reticle_on_target := false  ## used for controller aim-slowdown
var last_shot := {}             ## debug / tests: details of the most recent shot
var precision_test := false     ## tests only: removes sway and spread for exact aiming
var shots_fired := 0             ## bots "hear" gunfire by watching this go up

var _cooldown := 0.0
var _fire_was_down := false
var _sway_amp := 0.0            ## current sway size, degrees
var _sway_time := 0.0
var _recoil := Vector2.ZERO     ## recovering part of recoil, radians
var _noise := FastNoiseLite.new()
var _rng := RandomNumberGenerator.new()
var _swap_target := 0


func setup(p: Player, h: Health) -> void:
	player = p
	health = h
	weapons = [WeaponData.carbine(), WeaponData.pistol()]
	for w in weapons:
		mags.append(w.mag_size)
		reserves.append(w.start_reserve)
	kits = start_kits
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise.frequency = 0.35
	_noise.seed = randi()
	_rng.randomize()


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
	## 0..1 progress of the current reload/swap/heal (for the HUD).
	var total := _action_total()
	if action == Action.NONE or total <= 0.0:
		return 0.0
	return 1.0 - action_time / total


## Called by Player every physics tick, after look and before movement.
func tick(delta: float) -> void:
	if health.dead or player.is_downed:
		action = Action.NONE
		_fire_was_down = player.input.fire
		_update_sway(delta)
		return
	var input := player.input
	_cooldown = maxf(_cooldown - delta, 0.0)

	_update_action(delta, input)
	_update_sway(delta)
	_update_recoil(delta)

	var fire_pressed := input.fire and not _fire_was_down
	_fire_was_down = input.fire
	if fire_pressed:
		_try_fire()

	reticle_on_target = false
	if player.is_aiming:
		var hit := _ray(_camera_origin(), aim_direction(), 120.0)
		reticle_on_target = hit.has("collider") and hit.collider is Hitbox


func _update_action(delta: float, input: PlayerInput) -> void:
	# Start new actions.
	if action == Action.NONE:
		if player.interact_progress > 0.0:
			pass  # hands busy reviving / finishing
		elif input.heal and kits > 0 and health.hp < health.max_hp and not player.is_sprinting:
			_start(Action.HEAL, heal_time)
		elif input.swap_weapon_pressed and weapons.size() > 1:
			_swap_target = (current + 1) % weapons.size()
			_start(Action.SWAP, weapons[_swap_target].equip_time)
		elif input.reload_pressed and mag() < weapon().mag_size and reserve() > 0:
			_start(Action.RELOAD, weapon().reload_time)
	elif action == Action.RELOAD:
		if player.is_sprinting:
			action = Action.NONE  # sprinting drops the reload: commit or don't
		elif input.swap_weapon_pressed and weapons.size() > 1:
			_swap_target = (current + 1) % weapons.size()
			_start(Action.SWAP, weapons[_swap_target].equip_time)
	elif action == Action.HEAL:
		if not input.heal:
			action = Action.NONE  # let go = start over

	if action == Action.NONE:
		return
	action_time -= delta
	if action_time > 0.0:
		return
	match action:
		Action.RELOAD:
			var take := mini(weapon().mag_size - mag(), reserve())
			mags[current] += take
			reserves[current] -= take
			Fx.play_reload_done(player.global_position)
		Action.SWAP:
			current = _swap_target
		Action.HEAL:
			kits -= 1
			if multiplayer.is_server():
				health.heal(heal_amount)
			else:
				player.rpc_id(1, "_rpc_request_heal", heal_amount)
	action = Action.NONE
	ammo_changed.emit()


func _start(a: int, t: float) -> void:
	action = a
	action_time = t
	if a == Action.RELOAD:
		Fx.play_reload_start(player.global_position)


func _action_total() -> float:
	match action:
		Action.RELOAD: return weapon().reload_time
		Action.SWAP: return weapons[_swap_target].equip_time
		Action.HEAL: return heal_time
	return 0.0


func can_fire() -> bool:
	return action == Action.NONE and _cooldown <= 0.0 and not player.is_sprinting and health.is_up() \
		and player.interact_progress <= 0.0


func _try_fire() -> void:
	if not can_fire():
		return
	if mag() <= 0:
		dry_fired.emit()
		Fx.play_click(player.global_position)
		if reserve() > 0:
			_start(Action.RELOAD, weapon().reload_time)
		return
	var w := weapon()
	mags[current] -= 1
	shots_fired += 1
	_cooldown = w.fire_interval

	var dir := _apply_spread(aim_direction(), 0.0 if precision_test else _spread_deg())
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
		var hit := _ray(origin, shot_dir, 300.0)
		var end: Vector3 = hit.get("position", origin + shot_dir * 300.0)
		Fx.shot(player.muzzle_position(), end, Fx.impact_of(hit), w.loudness)
		player.rpc_id(1, "_rpc_request_shot", origin, shot_dir, current)

	# Recoil: a share is permanent (you pull it down), the rest recovers by itself.
	var kick := Vector2(
		deg_to_rad(_rng.randf_range(-w.recoil_yaw_deg, w.recoil_yaw_deg)),
		deg_to_rad(w.recoil_pitch_deg * _rng.randf_range(0.85, 1.15)))
	if player.stance == Player.Stance.CROUCH:
		kick *= 0.8
	player.look_yaw -= kick.x * w.recoil_kept
	player.look_pitch = clampf(player.look_pitch + kick.y * w.recoil_kept,
		deg_to_rad(player.pitch_min_deg), deg_to_rad(player.pitch_max_deg))
	_recoil += Vector2(-kick.x, kick.y) * (1.0 - w.recoil_kept)
	_sway_amp += 0.5 * w.sway_scale  # shots unsettle your aim

	fired.emit(w)
	ammo_changed.emit()


## Host only: trace a shot, apply damage, tell the shooter if they hit, and
## show the shot to everyone else.
func server_resolve_shot(origin: Vector3, shot_dir: Vector3, weapon_index: int) -> void:
	var w := weapons[clampi(weapon_index, 0, weapons.size() - 1)]
	if player.get_multiplayer_authority() != multiplayer.get_unique_id():
		shots_fired += 1  # a client's shot: count it here so the host's bots hear it
	var hit := _ray(origin, shot_dir, 300.0)
	var end: Vector3 = hit.get("position", origin + shot_dir * 300.0)
	var killed := false
	var is_head := false
	var dealt := 0.0
	var landed := false
	if hit.has("collider") and hit.collider is Hitbox:
		var hb: Hitbox = hit.collider
		var victim := hb.entity as Player
		var friendly := victim != null and player.team >= 0 and victim.team == player.team
		if not hb.health.dead and not friendly:  # no friendly fire
			landed = true
			is_head = hb.is_head()
			dealt = w.damage_at(origin.distance_to(end)) * (w.head_multiplier if is_head else 1.0)
			var was_downed := hb.health.downed
			hb.health.take_damage(dealt, is_head, player)
			killed = hb.health.dead or (hb.health.downed and not was_downed)
			if victim:
				_report_hit(victim, was_downed)
	last_shot = {"origin": origin, "end": end, "hit": hit, "damage": dealt, "head": is_head}

	var shooter := player.get_multiplayer_authority()
	var impact := Fx.impact_of(hit)
	Fx.shot(player.muzzle_position(), end, impact, w.loudness)  # the host's own screen
	if landed:
		if shooter == multiplayer.get_unique_id():
			hit_confirmed.emit(is_head, killed)
		else:
			player.rpc_id(shooter, "_rpc_hit_confirm", is_head, killed)
	# Other clients see it now (a client shooter already drew its own shot).
	if Net.is_online():
		for peer in multiplayer.get_peers():
			if peer != shooter:
				player.rpc_id(peer, "_rpc_shot_fx", end, impact, weapon_index)


func spread_degrees() -> float:
	return _spread_deg()


func _spread_deg() -> float:
	var w := weapon()
	var speed_frac := clampf(Vector3(player.velocity.x, 0, player.velocity.z).length() / player.walk_speed, 0.0, 1.5)
	var s := w.aim_spread_deg if player.is_aiming else w.hip_spread_deg
	s += w.move_spread_deg * speed_frac * (1.0 if player.is_aiming else 2.0)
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
	var sway := Vector2(
		_noise.get_noise_2d(_sway_time * 10.0, 0.0),
		_noise.get_noise_2d(0.0, _sway_time * 10.0) * 0.7 + sin(_sway_time * 1.6) * 0.25)
	var sway_rad := Vector2.ZERO if precision_test else sway * deg_to_rad(_sway_amp)
	view_offset = sway_rad + _recoil


func _update_recoil(delta: float) -> void:
	_recoil = _recoil.lerp(Vector2.ZERO, 1.0 - exp(-7.0 * delta))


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


func _report_hit(victim: Player, was_downed: bool) -> void:
	var m := player.get_tree().get_first_node_in_group("match")
	if m == null:
		return
	if victim.health.dead and was_downed:
		m.call("announce_event", "%s finished %s" % [player.display_name, victim.display_name])
	elif victim.health.dead:
		m.call("announce_event", "%s killed %s" % [player.display_name, victim.display_name])
	elif victim.health.downed and not was_downed:
		m.call("announce_event", "%s downed %s" % [player.display_name, victim.display_name])


func add_ammo(amount: int) -> void:
	reserves[current] = mini(reserves[current] + amount, weapon().max_reserve)
	ammo_changed.emit()


func refill() -> void:
	for i in weapons.size():
		mags[i] = weapons[i].mag_size
		reserves[i] = weapons[i].start_reserve
	kits = start_kits
	action = Action.NONE
	_recoil = Vector2.ZERO
	ammo_changed.emit()
