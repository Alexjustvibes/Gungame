extends Node3D
## Headless verification for weapons roster, penetration, throwables, melee,
## supply drops, pings, directional damage cues, match edge cases, settings & net.
## Run with:
##   Godot_console.exe --headless --path . res://tests/new_systems_test.tscn --fixed-fps 60

const PLAYER_SCENE := preload("res://player/player.tscn")
const ThrowableRef := preload("res://combat/throwable.gd")

var failures := 0
var _arena: Node3D
var _saved_settings := {}


func _ready() -> void:
	for entry in Settings.SCHEMA:
		_saved_settings[entry[0]] = Settings.get(entry[0])
	await _run()
	for k in _saved_settings:
		Settings.set(k, _saved_settings[k])
	Settings.apply_all()
	print("\nRESULT: %s (%d failure(s))" % ["ALL PASS" if failures == 0 else "FAIL", failures])
	get_tree().quit(failures)


func _check(test_name: String, ok: bool, detail := "") -> void:
	print("%s  %s%s" % ["PASS" if ok else "FAIL", test_name, "" if detail == "" else "  (" + detail + ")"])
	if not ok:
		failures += 1


func _ticks(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func _secs(s: float) -> void:
	await _ticks(int(ceil(s * 60.0)))


func _press(p: Player, inp: PlayerInput, n := 1) -> void:
	for i in n:
		p.input = inp
		await get_tree().physics_frame
		inp.reload_pressed = false
		inp.swap_weapon_pressed = false
		inp.crouch_pressed = false
		inp.melee_pressed = false
		inp.ping_pressed = false
		inp.tactical_released = false
		inp.weapon_slot = -1


func _box(parent: Node, pos: Vector3, size: Vector3, surface: StringName = &"") -> StaticBody3D:
	var b := StaticBody3D.new()
	b.position = pos
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = size
	cs.shape = sh
	b.add_child(cs)
	if surface != &"":
		b.set_meta("surface", surface)
	parent.add_child(b)
	return b


func _dummy(parent: Node, pos: Vector3) -> TargetDummy:
	var d := TargetDummy.new()
	d.position = pos
	d.respawn_time = 999.0
	parent.add_child(d)
	return d


func _spawn_player(parent: Node, pos: Vector3, p_name: String, team := -1, precision := true) -> Player:
	var p: Player = PLAYER_SCENE.instantiate()
	p.name = p_name
	p.display_name = p_name
	p.is_local = false
	p.position = pos
	parent.add_child(p)
	if team >= 0:
		p.set_team(team)
	p.combat.precision_test = precision
	return p


func _aim_at(p: Player, point: Vector3) -> void:
	for k in 6:
		await get_tree().process_frame
		var cam := p.camera.global_position
		var d := point - cam
		p.look_yaw = atan2(-d.x, -d.z)
		p.look_pitch = atan2(d.y, Vector2(d.x, d.z).length())
	await get_tree().physics_frame


func _shoot_at(p: Player, point: Vector3, aim := true) -> void:
	await _aim_at(p, point)
	var i := PlayerInput.new()
	i.aim = aim
	i.fire = true
	await _press(p, i, 2)
	var rel := PlayerInput.new()
	rel.aim = aim
	await _press(p, rel, int(ceil(p.combat.weapon().fire_interval * 60.0)) + 2)
	p.input = PlayerInput.new()


func _reset_arena() -> void:
	ThrowableRef.clear_all(get_tree())
	if is_instance_valid(_arena):
		_arena.queue_free()
		await _ticks(3)
	_arena = Node3D.new()
	_arena.name = "Arena"
	add_child(_arena)
	_box(_arena, Vector3(0, -0.5, 0), Vector3(120, 1, 120))
	await _ticks(2)


func _run() -> void:
	await _test_weapons_and_penetration()
	await _test_throwables_melee_supply()
	await _test_ping_and_damage_cue()
	await _test_match_edge_cases()
	_test_settings_controls_net()


# --- 1. Weapon Roster & Mechanics --------------------------------------------

func _test_weapons_and_penetration() -> void:
	await _reset_arena()
	var chest := Vector3(0, 1.0, 0)
	var head := Vector3(0, 1.6, 0)

	# All 6 weapons instantiate via WeaponData.by_id() with distinct profiles.
	var ids: Array[StringName] = [&"carbine", &"pistol", &"shotgun", &"smg", &"marksman", &"revolver"]
	var all_valid := true
	var profiles := {}
	for id in ids:
		var w := WeaponData.by_id(id)
		if w == null or w.id != id or w.display_name.is_empty():
			all_valid = false
		else:
			var sig := "%.1f|%d|%.1f|%.1f|%d" % [w.damage, w.mag_size, w.falloff_start, w.falloff_end, w.pellets]
			profiles[sig] = id
	_check("all 6 weapons instantiate cleanly via WeaponData.by_id()", all_valid, "%d weapons" % ids.size())
	_check("all 6 weapons have distinct damage/mag/range profiles", profiles.size() == 6,
		"%d distinct" % profiles.size())

	var shooter := _spawn_player(_arena, Vector3(0, 0.1, 4.5), "Shooter", 0)
	await _ticks(8)

	# set_loadout equips every primary/secondary/tactical cleanly.
	var loadout_ok := true
	for pair in [
		[&"shotgun", &"revolver", &"frag"],
		[&"smg", &"pistol", &"smoke"],
		[&"marksman", &"revolver", &"smoke"],
		[&"carbine", &"pistol", &"frag"],
	]:
		shooter.combat.set_loadout(pair[0], pair[1], pair[2])
		if shooter.combat.weapons[0].id != pair[0] or shooter.combat.weapons[1].id != pair[1] \
				or shooter.combat.tactical_id != pair[2] \
				or shooter.combat.mags[0] != shooter.combat.weapons[0].mag_size \
				or shooter.combat.mags[1] != shooter.combat.weapons[1].mag_size:
			loadout_ok = false
	_check("set_loadout() equips all primaries, secondaries, and throwables cleanly", loadout_ok)

	# Player.set_loadout() (NetGame / TestRange string call path) + wheel & 1/2 switching.
	var has_p_loadout := shooter.has_method(&"set_loadout")
	if has_p_loadout:
		shooter.call(&"set_loadout", "shotgun", "revolver", "frag")
	_check("Player.set_loadout() accepts String args and equips weapons + throwable",
		has_p_loadout and shooter.combat.weapons[0].id == &"shotgun"
		and shooter.combat.weapons[1].id == &"revolver"
		and shooter.combat.tactical_id == &"frag",
		"has=%s p=%s s=%s t=%s" % [has_p_loadout, shooter.combat.weapons[0].id, shooter.combat.weapons[1].id, shooter.combat.tactical_id])

	var local_p := _spawn_player(_arena, Vector3(4.0, 0.1, 4.5), "LocalSwap", 0)
	local_p.is_local = true
	await _ticks(4)
	var wheel_down := InputEventMouseButton.new()
	wheel_down.button_index = MOUSE_BUTTON_WHEEL_DOWN
	wheel_down.pressed = true
	local_p._unhandled_input(wheel_down)
	await _ticks(int(ceil(local_p.combat.weapons[1].equip_time * 60.0)) + 4)
	var swapped_wheel_1 := local_p.combat.current == 1
	var wheel_up := InputEventMouseButton.new()
	wheel_up.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel_up.pressed = true
	local_p._unhandled_input(wheel_up)
	await _ticks(int(ceil(local_p.combat.weapons[0].equip_time * 60.0)) + 4)
	var swapped_wheel_0 := local_p.combat.current == 0
	_check("mouse wheel switches primary <-> secondary via _unhandled_input",
		swapped_wheel_1 and swapped_wheel_0, "to1=%s to0=%s" % [swapped_wheel_1, swapped_wheel_0])

	var key2 := InputEventKey.new()
	key2.physical_keycode = KEY_2
	key2.pressed = true
	local_p._unhandled_input(key2)
	await _ticks(int(ceil(local_p.combat.weapons[1].equip_time * 60.0)) + 4)
	var swapped_key2 := local_p.combat.current == 1
	var key1 := InputEventKey.new()
	key1.physical_keycode = KEY_1
	key1.pressed = true
	local_p._unhandled_input(key1)
	await _ticks(int(ceil(local_p.combat.weapons[0].equip_time * 60.0)) + 4)
	var swapped_key1 := local_p.combat.current == 0
	_check("keys 1 and 2 switch directly between primary and secondary",
		swapped_key2 and swapped_key1, "k2=%s k1=%s" % [swapped_key2, swapped_key1])
	local_p.queue_free()
	await _ticks(2)

	# Shotgun (Barrow Pump): > 50 close body damage in 1 trigger pull + shell_reload & interrupt.
	var sg := WeaponData.by_id(&"shotgun")
	shooter.combat.set_loadout(&"shotgun", &"pistol")
	var d_sg := _dummy(_arena, Vector3(0, 0, 0))
	await _ticks(4)
	await _shoot_at(shooter, d_sg.position + chest)
	var sg_dmg := 100.0 - d_sg.health.hp
	_check("shotgun (Barrow Pump): 1 close body shot deals > 50 dmg",
		sg.display_name == "Barrow Pump" and sg.pellets > 1 and sg_dmg > 50.0 and shooter.combat.mag() == 4,
		"dmg=%.1f mag=%d" % [sg_dmg, shooter.combat.mag()])
	d_sg.queue_free()

	# Shell reload: empty mag -> reload loads 1 shell per cycle, interruptible by fire once mag >= 1.
	shooter.combat.mags[0] = 0
	var rel_in := PlayerInput.new()
	rel_in.reload_pressed = true
	await _press(shooter, rel_in, 1)
	await _press(shooter, PlayerInput.new(), 36)  # ~0.60 s (> 0.55 s 1-shell cycle, < 1.10 s 2nd shell)
	var loaded_one := shooter.combat.mag() == 1 and shooter.combat.is_reloading()
	_check("shotgun shell_reload loads 1 shell per cycle", loaded_one,
		"mag=%d reloading=%s" % [shooter.combat.mag(), str(shooter.combat.is_reloading())])
	var shots_before_int := shooter.combat.shots_fired
	var int_fire := PlayerInput.new()
	int_fire.aim = true
	int_fire.fire = true
	await _press(shooter, int_fire, 2)
	await _press(shooter, PlayerInput.new(), 2)
	_check("shotgun shell_reload interrupted by firing when mag >= 1",
		not shooter.combat.is_reloading() and shooter.combat.shots_fired == shots_before_int + 1 and shooter.combat.mag() == 0,
		"shots_delta=%d mag=%d reloading=%s" % [
			shooter.combat.shots_fired - shots_before_int, shooter.combat.mag(), str(shooter.combat.is_reloading())])

	# SMG (Kestrel 9mm): AUTO mode fires multiple rounds while holding input.fire continuously.
	var smg := WeaponData.by_id(&"smg")
	shooter.combat.set_loadout(&"smg", &"pistol")
	await _ticks(3)
	var smg_mag0 := shooter.combat.mag()
	var smg_shots0 := shooter.combat.shots_fired
	var hold_fire := PlayerInput.new()
	hold_fire.aim = true
	hold_fire.fire = true
	await _press(shooter, hold_fire, 38)  # ~0.63 s at 0.11 s interval -> ~5-6 rounds
	await _press(shooter, PlayerInput.new(), 2)
	var smg_fired := shooter.combat.shots_fired - smg_shots0
	_check("SMG (Kestrel 9mm): AUTO fires multiple rounds while holding fire",
		smg.display_name == "Kestrel 9mm" and smg.fire_mode == WeaponData.FireMode.AUTO \
		and smg_fired >= 4 and (smg_mag0 - shooter.combat.mag()) == smg_fired,
		"%d rounds fired in 0.63 s" % smg_fired)

	# Marksman (Vesper .308): aim_fov < 40 deg + 1-shot headshot >= 100 dmg (instant kill & down).
	var mm := WeaponData.by_id(&"marksman")
	_check("Marksman (Vesper .308): deep aim_fov zoom (< 40 deg)",
		mm.display_name == "Vesper .308" and mm.aim_fov < 40.0,
		"aim_fov=%.1f deg" % mm.aim_fov)
	shooter.combat.set_loadout(&"marksman", &"pistol")
	shooter.global_position = Vector3(0, 0.1, 10.0)
	shooter.velocity = Vector3.ZERO
	var d_mm := _dummy(_arena, Vector3(0, 0, 0))
	await _ticks(5)
	await _shoot_at(shooter, d_mm.position + head)
	_check("Marksman: 1-shot headshot deals >= 100 dmg and kills dummy",
		bool(shooter.combat.last_shot.get("head", false)) \
		and float(shooter.combat.last_shot.get("damage", 0.0)) >= 100.0 and d_mm.health.dead,
		"dmg=%.1f head=%s dead=%s" % [
			float(shooter.combat.last_shot.get("damage", 0.0)),
			str(shooter.combat.last_shot.get("head", false)),
			str(d_mm.health.dead)])
	d_mm.queue_free()

	var p_mm_victim := _spawn_player(_arena, Vector3(2.0, 0.1, 0), "MMVictim", 1)
	p_mm_victim.health.allow_downed = true
	await _ticks(6)
	await _shoot_at(shooter, p_mm_victim.global_position + head)
	_check("Marksman: 1-shot headshot instantly downs enemy player",
		p_mm_victim.is_downed and not p_mm_victim.is_dead,
		"downed=%s dead=%s" % [str(p_mm_victim.is_downed), str(p_mm_victim.is_dead)])
	p_mm_victim.queue_free()

	# Revolver (Anvil .357): secondary slot, 6-round mag, > 35 body dmg.
	var rev := WeaponData.by_id(&"revolver")
	shooter.combat.set_loadout(&"carbine", &"revolver")
	var sw := PlayerInput.new()
	sw.weapon_slot = 1
	await _press(shooter, sw, 1)
	await _press(shooter, PlayerInput.new(), 36)  # equip_time = 0.5 s
	var d_rev := _dummy(_arena, Vector3(0, 0, 0))
	await _ticks(4)
	await _shoot_at(shooter, d_rev.position + chest)
	var rev_dmg := 100.0 - d_rev.health.hp
	_check("Revolver (Anvil .357): secondary slot, 6-round mag, > 35 body dmg",
		rev.display_name == "Anvil .357" and rev.slot_type == 1 and rev.mag_size == 6 \
		and shooter.combat.weapon().id == &"revolver" and rev_dmg > 35.0,
		"slot=%d mag=%d dmg=%.1f" % [rev.slot_type, rev.mag_size, rev_dmg])
	d_rev.queue_free()

	# Selective cover penetration: 0.3m wood wall allows Marksman & Carbine with attenuation;
	# untagged/concrete 0.4m wall blocks cleanly.
	_box(_arena, Vector3(20, 1.3, -1.5), Vector3(4.0, 2.6, 0.3), &"wood")
	_box(_arena, Vector3(32, 1.3, -1.5), Vector3(4.0, 2.6, 0.4))
	await _ticks(3)

	var d_wood_mm := _dummy(_arena, Vector3(20, 0, -2.2))
	shooter.global_position = Vector3(20, 0.1, 5.0)
	shooter.velocity = Vector3.ZERO
	shooter.combat.set_loadout(&"marksman", &"pistol")
	await _ticks(5)
	await _shoot_at(shooter, d_wood_mm.position + chest)
	var wood_mm_dmg := 100.0 - d_wood_mm.health.hp
	_check("penetration: Marksman pierces 0.3m wood wall with attenuated damage",
		wood_mm_dmg > 0.0 and wood_mm_dmg < mm.damage,
		"dmg=%.1f (base %.1f)" % [wood_mm_dmg, mm.damage])
	d_wood_mm.queue_free()

	var d_wood_cb := _dummy(_arena, Vector3(20, 0, -2.2))
	var cb := WeaponData.by_id(&"carbine")
	shooter.combat.set_loadout(&"carbine", &"pistol")
	await _ticks(4)
	await _shoot_at(shooter, d_wood_cb.position + chest)
	var wood_cb_dmg := 100.0 - d_wood_cb.health.hp
	_check("penetration: Carbine pierces 0.3m wood wall with attenuated damage",
		wood_cb_dmg > 0.0 and wood_cb_dmg < cb.damage,
		"dmg=%.1f (base %.1f)" % [wood_cb_dmg, cb.damage])
	d_wood_cb.queue_free()

	var d_conc := _dummy(_arena, Vector3(32, 0, -2.2))
	shooter.global_position = Vector3(32, 0.1, 5.0)
	shooter.velocity = Vector3.ZERO
	shooter.combat.set_loadout(&"marksman", &"pistol")
	await _ticks(5)
	await _shoot_at(shooter, d_conc.position + chest)
	_check("penetration: untagged 0.4m concrete wall blocks Marksman cleanly",
		is_equal_approx(d_conc.health.hp, 100.0),
		"hp=%.1f" % d_conc.health.hp)
	d_conc.queue_free()


# --- 2. Throwables, Melee & Supply Drop --------------------------------------

func _test_throwables_melee_supply() -> void:
	await _reset_arena()

	# Smoke canister: pops into "smoke_volumes" (active == true) and blocks BotBrain.can_see().
	var obs := _spawn_player(_arena, Vector3(-20, 0.1, 6.0), "SmokeObs", 0)
	var tgt := _spawn_player(_arena, Vector3(-20, 0.1, -6.0), "SmokeTgt", 1)
	obs.look_yaw = 0.0
	tgt.look_yaw = PI
	var brain := BotBrain.new()
	obs.add_child(brain)
	brain.setup(obs, null, "normal")
	brain.set_physics_process(false)
	await _ticks(6)
	var saw_before := brain.can_see(tgt)
	var smoke := ThrowableRef.spawn(_arena, &"smoke", Vector3(-20, 0.2, 0.0), Vector3.ZERO, obs, true)
	await _ticks(75)  # > 1.1 s smoke fuse
	var in_smoke_grp := is_instance_valid(smoke) and smoke.is_in_group("smoke_volumes") and bool(smoke.get("active"))
	var saw_after := brain.can_see(tgt)
	_check("smoke canister pops into smoke_volumes (active == true) and blocks BotBrain.can_see()",
		saw_before and in_smoke_grp and not saw_after,
		"before=%s in_group_active=%s after=%s" % [str(saw_before), str(in_smoke_grp), str(saw_after)])
	ThrowableRef.clear_all(get_tree())
	await _ticks(2)

	# Frag grenade: enters "frag_dangers", detonates after fuse, damages exposed enemy < 5.5m,
	# and is blocked by solid concrete wall.
	_box(_arena, Vector3(-35, 1.5, 0.0), Vector3(6.0, 3.0, 0.5))
	var frag_thrower := _spawn_player(_arena, Vector3(-35, 0.1, 12.0), "FragThrower", 0)
	var frag_exposed := _spawn_player(_arena, Vector3(-35, 0.1, 3.0), "FragExposed", 1)
	var frag_walled := _spawn_player(_arena, Vector3(-35, 0.1, -1.5), "FragWalled", 1)
	await _ticks(6)
	var frag := ThrowableRef.spawn(_arena, &"frag", Vector3(-35, 0.2, 1.5), Vector3.ZERO, frag_thrower, true)
	var in_frag_grp := is_instance_valid(frag) and frag.is_in_group("frag_dangers")
	await _ticks(142)  # > 2.2 s fuse
	_check("frag grenade enters frag_dangers, detonates, damages exposed (< 5.5m), blocked by wall",
		in_frag_grp and not is_instance_valid(frag) and frag_exposed.health.hp < 100.0 \
		and is_equal_approx(frag_walled.health.hp, 100.0),
		"in_grp=%s freed=%s exposed_hp=%.1f walled_hp=%.1f" % [
			str(in_frag_grp), str(not is_instance_valid(frag)), frag_exposed.health.hp, frag_walled.health.hp])

	# Melee bash: close-range (< 1.4m) deals 55 damage and instantly finishes downed enemy.
	var basher := _spawn_player(_arena, Vector3(0, 0.1, 20.0), "Basher", 0)
	var bashed := _spawn_player(_arena, Vector3(0, 0.1, 18.9), "Bashed", 1)
	bashed.health.allow_downed = true
	basher.look_yaw = 0.0
	basher.look_pitch = 0.0
	await _ticks(8)
	var m_in := PlayerInput.new()
	m_in.melee_pressed = true
	await _press(basher, m_in, 1)
	await _press(basher, PlayerInput.new(), 2)
	_check("melee bash (< 1.4m) deals 55 damage to standing enemy",
		is_equal_approx(bashed.health.hp, 45.0),
		"hp=%.1f" % bashed.health.hp)
	bashed.health.take_damage(45.0, false, basher)
	await _ticks(34)  # wait out MELEE_TIME (0.45 s) so basher can melee again
	var was_downed := bashed.is_downed and not bashed.is_dead
	await _aim_at(basher, bashed.global_position + Vector3(0, 0.4, 0))
	var m_fin := PlayerInput.new()
	m_fin.melee_pressed = true
	await _press(basher, m_fin, 1)
	await _press(basher, PlayerInput.new(), 2)
	_check("melee bash instantly finishes downed enemy",
		was_downed and bashed.is_dead and bashed.health.dead,
		"was_downed=%s dead=%s" % [str(was_downed), str(bashed.is_dead)])

	# Supply drop: grants reserve ammo / kit when alive player walks into PICKUP_RADIUS and frees cleanly.
	var picker := _spawn_player(_arena, Vector3(15, 0.1, 20.0), "Picker", 0)
	picker.look_yaw = 0.0
	await _ticks(6)
	picker.combat.reserves[0] = 2
	picker.combat.reserves[1] = 2
	picker.combat.kits = 0
	var drop := ThrowableRef.spawn_supply(_arena, Vector3(15, 0.1, 17.5), "TestSupply", true)
	await _ticks(22)  # past 0.25 s arm delay while still 2.5 m away
	var armed_not_picked := is_instance_valid(drop) and drop.is_in_group("supply_drops") and picker.combat.kits == 0
	var walk := PlayerInput.new()
	walk.move = Vector2(0, -1)
	for step in 80:
		if not is_instance_valid(drop):
			break
		await _press(picker, walk, 1)
	await _press(picker, PlayerInput.new(), 2)
	_check("supply drop grants reserve ammo + kit inside PICKUP_RADIUS and frees cleanly",
		armed_not_picked and not is_instance_valid(drop) \
		and picker.combat.reserves[0] == 5 and picker.combat.reserves[1] == 6 and picker.combat.kits == 1,
		"freed=%s res0=%d res1=%d kits=%d" % [
			str(not is_instance_valid(drop)), picker.combat.reserves[0], picker.combat.reserves[1], picker.combat.kits])


# --- 3. Team Ping & Directional Damage Cue -----------------------------------

func _test_ping_and_damage_cue() -> void:
	await _reset_arena()
	var p1 := _spawn_player(_arena, Vector3(0, 0.1, 10.0), "Pinger", 0)
	var p2 := _spawn_player(_arena, Vector3(0, 0.1, 0.0), "TargetCue", 1)
	await _ticks(8)

	# server_ping(pos, 1) emits player.team_ping.
	var ping_got := {}
	p1.team_ping.connect(func(sender_name: String, pos: Vector3, kind: int, team_id: int):
		ping_got["sender"] = sender_name
		ping_got["pos"] = pos
		ping_got["kind"] = kind
		ping_got["team"] = team_id)
	var want_pos := Vector3(12.5, 1.0, -7.25)
	p1.server_ping(want_pos, 1)
	_check("player.server_ping(pos, 1) emits player.team_ping",
		not ping_got.is_empty() and ping_got.sender == "Pinger" \
		and (ping_got.pos as Vector3).is_equal_approx(want_pos) \
		and int(ping_got.kind) == 1 and int(ping_got.team) == 0,
		str(ping_got))

	# Taking damage emits health.damage_cue(from_pos, amount, is_head) with accurate attacker position.
	var cues: Array[Dictionary] = []
	p2.health.damage_cue.connect(func(from_pos: Vector3, amount: float, is_head: bool):
		cues.append({"from": from_pos, "amount": amount, "head": is_head}))
	var expected_origin := p1.combat.shot_origin()
	await _shoot_at(p1, p2.global_position + Vector3(0, 1.0, 0))
	var body_ok := cues.size() == 1 \
		and (cues[0].from as Vector3).distance_to(expected_origin) < 0.25 \
		and is_equal_approx(float(cues[0].amount), 40.0) and not bool(cues[0].head)

	await _shoot_at(p1, p2.global_position + Vector3(0, 1.6, 0))
	var head_ok := cues.size() == 2 \
		and (cues[1].from as Vector3).distance_to(expected_origin) < 0.25 \
		and is_equal_approx(float(cues[1].amount), 80.0) and bool(cues[1].head)
	_check("taking damage emits health.damage_cue(from_pos, amount, is_head) accurately",
		body_ok and head_ok,
		"cues=%d body_ok=%s head_ok=%s" % [cues.size(), str(body_ok), str(head_ok)])


# --- 4. Match Edge Cases -----------------------------------------------------

func _add_match_player(m: Match, root: Node, p_name: String, team: int) -> Player:
	var p: Player = PLAYER_SCENE.instantiate()
	p.name = p_name
	p.display_name = p_name
	p.is_local = false
	p.set_meta("team", team)
	var slot := clampi(m.team_count(team), 0, 1)
	p.position = RangeMap.SPAWNS[team * 2 + slot][0]
	root.add_child(p)
	p.combat.precision_test = true
	m.server_add_player(p)
	return p


func _shoot_match_player(shooter: Player, target: Player, aim_y := 1.0) -> void:
	var tpos := target.global_position
	var spot := tpos + Vector3(0, 0, -6.0 if tpos.z > 0.0 else 6.0)
	shooter.global_position = spot
	shooter.velocity = Vector3.ZERO
	await _ticks(2)
	await _shoot_at(shooter, tpos + Vector3(0, aim_y, 0))


func _test_match_edge_cases() -> void:
	# Clean out all prior arena nodes so only this Match + RangeMap + Players exist.
	ThrowableRef.clear_all(get_tree())
	if is_instance_valid(_arena):
		_arena.queue_free()
		await _ticks(4)

	var box := Node3D.new()
	box.name = "MatchArena"
	add_child(box)
	_arena = box

	box.add_child(RangeMap.new())
	var players_root := Node3D.new()
	players_root.name = "Players"
	box.add_child(players_root)

	var m := Match.new()
	m.players_root = players_root
	m.countdown_time = 0.3
	m.round_over_time = 1.4
	m.match_over_time = 0.5
	m.lobby_respawn_time = 0.5
	box.add_child(m)
	await _ticks(3)

	# 4a: Empty team blocks server_start_match().
	var a1 := _add_match_player(m, players_root, "A1", 0)
	await _ticks(4)
	var blocked_can_start := not m.can_start()
	m.server_start_match()
	await _ticks(2)
	_check("match: empty team blocks server_start_match() (can_start == false)",
		blocked_can_start and m.phase == Match.Phase.LOBBY and m.round_num == 0,
		"can_start=%s phase=%d round=%d" % [str(m.can_start()), m.phase, m.round_num])

	# 4b: LOBBY damage is ignored by Match.stats.
	var b1 := _add_match_player(m, players_root, "B1", 1)
	var b2 := _add_match_player(m, players_root, "B2", 1)
	await _ticks(6)
	await _shoot_match_player(a1, b1, 1.0)
	var lobby_dmg := float(m.stats.get("A1", {}).get("damage", 0.0))
	var lobby_downs := int(m.stats.get("A1", {}).get("downs", 0))
	_check("match: stats ignore LOBBY damage",
		is_equal_approx(lobby_dmg, 0.0) and lobby_downs == 0,
		"lobby_dmg=%.1f downs=%d" % [lobby_dmg, lobby_downs])

	# 4c: Mid-round joiner during LIVE is immediately dead/spectating (no 0.5s alive race).
	m.server_start_match()
	await _secs(0.45)  # past 0.3 s countdown -> LIVE
	var is_live := m.phase == Match.Phase.LIVE
	var a2 := _add_match_player(m, players_root, "A2", 0)
	var immediate_dead := a2.health.dead and a2.is_dead
	a2.add_to_group("local_player")
	var spectating_a1 := m.spectate_target() == a1
	a2.remove_from_group("local_player")
	_check("match: mid-round joiner during LIVE is immediately dead & spectating",
		is_live and immediate_dead and spectating_a1,
		"live=%s immediate_dead=%s spectating_a1=%s" % [str(is_live), str(immediate_dead), str(spectating_a1)])

	# 4d: LIVE stats accumulate downs, damage, headshots, and revives.
	await _shoot_match_player(a1, b1, 1.6)  # 80 dmg headshot
	await _shoot_match_player(a1, b1, 1.0)  # 40 dmg -> downs b1
	b2.global_position = b1.global_position + Vector3(0.9, 0, 0)
	b2.velocity = Vector3.ZERO
	await _ticks(2)
	b2.server_interact(b1, "revive")
	await _ticks(2)
	var st_a1: Dictionary = m.stats.get("A1", {})
	var st_b2: Dictionary = m.stats.get("B2", {})
	_check("match: stats accumulate damage, headshots, downs, and revives in LIVE",
		float(st_a1.get("damage", 0.0)) >= 119.0 and int(st_a1.get("headshots", 0)) == 1 \
		and int(st_a1.get("downs", 0)) == 1 and int(st_b2.get("revives", 0)) == 1,
		"A1=%s B2=%s" % [str(st_a1), str(st_b2)])

	# 4e: server_end_match() resets stats cleanly.
	m.server_end_match()
	await _ticks(3)
	var end_a1: Dictionary = m.stats.get("A1", {})
	var end_b2: Dictionary = m.stats.get("B2", {})
	_check("match: server_end_match() returns to LOBBY and resets stats",
		m.phase == Match.Phase.LOBBY and is_equal_approx(float(end_a1.get("damage", -1.0)), 0.0) \
		and int(end_a1.get("downs", -1)) == 0 and int(end_a1.get("headshots", -1)) == 0 \
		and int(end_b2.get("revives", -1)) == 0,
		"phase=%d A1=%s" % [m.phase, str(end_a1)])

	# 4f: Start new 2v2 match -> stats reset & timeout tiebreaker (equal living, higher total HP wins).
	m.stats["A1"]["downs"] = 9
	m.server_start_match()
	var reset_on_start := int(m.stats.get("A1", {}).get("downs", -1)) == 0
	await _secs(0.45)  # LIVE (round 1)
	b1.health.take_damage(40.0, false, a1)  # ASH 200 HP vs RUST 160 HP (2v2 living)
	m.time_left = 0.02
	await _ticks(6)
	_check("match: new match resets stats; timeout tiebreaker awards higher total HP",
		reset_on_start and m.phase == Match.Phase.ROUND_OVER \
		and m.round_winner == 0 and m.round_end_reason == "timeout",
		"reset=%s phase=%d winner=%d reason=%s" % [
			str(reset_on_start), m.phase, m.round_winner, m.round_end_reason])

	# 4g: ROUND_OVER blocks further gun damage.
	var b2_hp_before := b2.health.hp
	await _shoot_match_player(a1, b2, 1.0)
	_check("match: ROUND_OVER blocks further gun damage",
		m.phase == Match.Phase.ROUND_OVER and is_equal_approx(b2.health.hp, b2_hp_before),
		"phase=%d hp=%.1f (before %.1f)" % [m.phase, b2.health.hp, b2_hp_before])

	# 4h: Wait for Round 2 LIVE -> timeout tiebreaker with equal HP -> DRAW.
	for wait_i in 150:
		if m.round_num == 2 and m.phase == Match.Phase.LIVE:
			break
		await _ticks(1)
	m.time_left = 0.02
	await _ticks(6)
	_check("match: timeout tiebreaker with equal HP ends in DRAW",
		m.phase == Match.Phase.ROUND_OVER and m.round_winner == -1 and m.round_end_reason == "draw",
		"phase=%d winner=%d reason=%s" % [m.phase, m.round_winner, m.round_end_reason])

	# 4i: Wait for Round 3 LIVE -> removing last player on a team forfeits immediately.
	for wait_i in 150:
		if m.round_num == 3 and m.phase == Match.Phase.LIVE:
			break
		await _ticks(1)
	m.server_remove_player("B1")
	b1.queue_free()
	await _ticks(3)
	var still_live_one_left := m.phase == Match.Phase.LIVE
	m.server_remove_player("B2")
	b2.queue_free()
	await _ticks(4)
	_check("match: removing last player on a team during LIVE forfeits immediately",
		still_live_one_left and m.phase == Match.Phase.ROUND_OVER \
		and m.round_winner == 0 and m.round_end_reason == "forfeit" and m.time_left > 100.0,
		"still_live=%s phase=%d winner=%d reason=%s time=%.1f" % [
			str(still_live_one_left), m.phase, m.round_winner, m.round_end_reason, m.time_left])


# --- 5. Settings, Controls & Net ---------------------------------------------

func _test_settings_controls_net() -> void:
	# Controls.prompt_for_style for ps / xbox / kbm.
	var p_ps := Controls.prompt_for_style("interact", "ps")
	var p_xbox := Controls.prompt_for_style("interact", "xbox")
	var p_kbm := Controls.prompt_for_style("interact", "kbm")
	_check("Controls.prompt_for_style('interact') matches ps/xbox/kbm glyphs",
		p_ps == "△" and p_xbox == "Y" and p_kbm == "E",
		"ps='%s' xbox='%s' kbm='%s'" % [p_ps, p_xbox, p_kbm])

	# Settings.reset_defaults() restores clean defaults.
	Settings.mouse_sensitivity = 0.01
	Settings.fov_normal = 85.0
	Settings.prompt_style = "xbox"
	Settings.master_vol = 0.25
	Settings.loadout_primary = "marksman"
	Settings.invert_y = true
	Settings.apply_all()
	Settings.reset_defaults()
	var defaults_ok := is_equal_approx(Settings.mouse_sensitivity, float(Settings.DEFAULTS["mouse_sensitivity"])) \
		and is_equal_approx(Settings.fov_normal, float(Settings.DEFAULTS["fov_normal"])) \
		and Settings.prompt_style == str(Settings.DEFAULTS["prompt_style"]) \
		and is_equal_approx(Settings.master_vol, float(Settings.DEFAULTS["master_vol"])) \
		and Settings.loadout_primary == str(Settings.DEFAULTS["loadout_primary"]) \
		and Settings.invert_y == bool(Settings.DEFAULTS["invert_y"]) \
		and Controls.invert_y == false \
		and is_equal_approx(Controls.mouse_sensitivity, float(Settings.DEFAULTS["mouse_sensitivity"]))
	_check("Settings.reset_defaults() restores clean defaults and pushes to Controls", defaults_ok,
		"sens=%.4f fov=%.1f prompt=%s invert=%s" % [
			Settings.mouse_sensitivity, Settings.fov_normal, Settings.prompt_style, str(Settings.invert_y)])

	# Net._is_172_private RFC1918 boundaries.
	var b15: bool = Net._is_172_private("172.15.0.1")
	var b16: bool = Net._is_172_private("172.16.0.1")
	var b31: bool = Net._is_172_private("172.31.255.254")
	var b32: bool = Net._is_172_private("172.32.0.1")
	_check("Net._is_172_private enforces 172.16.0.0/12 boundaries",
		(not b15) and b16 and b31 and (not b32),
		"172.15=%s 172.16=%s 172.31=%s 172.32=%s" % [str(b15), str(b16), str(b31), str(b32)])
