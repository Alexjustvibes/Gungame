extends Node3D
## Headless gunplay checks. Run with:
##   Godot_console.exe --headless --path . res://tests/gunplay_test.tscn
## Builds a tiny firing lane (floor, a full wall, waist-high cover, dummies)
## and drives a Player with scripted input, the same way bots will.

const PLAYER_SCENE := preload("res://player/player.tscn")

var player: Player
var failures := 0
var _ground: StaticBody3D


func _ready() -> void:
	_box(Vector3(0, -0.5, 0), Vector3(80, 1, 80))
	_box(Vector3(10, 1.3, -10), Vector3(4, 2.6, 0.4))     # full wall in front of dummy W
	_box(Vector3(-10, 0.5, -6), Vector3(2.4, 1.0, 0.5))    # waist-high cover
	await get_tree().physics_frame
	await _run()
	print("\nRESULT: %s (%d failure(s))" % ["ALL PASS" if failures == 0 else "FAIL", failures])
	get_tree().quit(failures)


func _box(pos: Vector3, size: Vector3) -> void:
	var b := StaticBody3D.new()
	b.position = pos
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = size
	cs.shape = sh
	b.add_child(cs)
	add_child(b)


func _dummy(pos: Vector3, crouched := false) -> TargetDummy:
	var d := TargetDummy.new()
	d.position = pos
	d.crouched = crouched
	d.respawn_time = 999.0
	add_child(d)
	return d


func _spawn(pos: Vector3) -> void:
	if player:
		player.queue_free()
		await get_tree().physics_frame
	player = PLAYER_SCENE.instantiate()
	player.is_local = false
	player.position = pos
	add_child(player)
	player.combat.precision_test = true
	await _ticks(10)


func _ticks(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func _press(i: PlayerInput, n := 1) -> void:
	## Hold an input for n ticks; edge buttons fire only on the first.
	for t in n:
		player.input = i
		await get_tree().physics_frame
		i.reload_pressed = false
		i.swap_weapon_pressed = false
		i.crouch_pressed = false


func _aim_at(point: Vector3) -> void:
	# The camera moves as it turns, so settle in a few passes.
	for k in 6:
		await get_tree().process_frame
		var cam := player.camera.global_position
		var d := point - cam
		player.look_yaw = atan2(-d.x, -d.z)
		player.look_pitch = atan2(d.y, Vector2(d.x, d.z).length())
	await get_tree().physics_frame


func _shoot_at(point: Vector3, aim := true) -> void:
	await _aim_at(point)
	var i := PlayerInput.new()
	i.aim = aim
	i.fire = true
	await _press(i, 1)
	var rel := PlayerInput.new()
	rel.aim = aim
	await _press(rel, int(ceil(player.combat.weapon().fire_interval * 60.0)) + 1)


func _check(name: String, ok: bool, detail: String) -> void:
	print("%s  %s  (%s)" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _run() -> void:
	var chest := Vector3(0, 1.0, 0)
	var head := Vector3(0, 1.6, 0)

	# --- damage model --------------------------------------------------------
	await _spawn(Vector3(0, 0.1, 10))
	var a := _dummy(Vector3(0, 0, 0))
	await _ticks(3)
	await _shoot_at(a.position + chest)
	await _shoot_at(a.position + chest)
	_check("carbine: 2 body shots don't kill", not a.health.dead and is_equal_approx(a.health.hp, 20.0),
		"hp %.0f" % a.health.hp)
	await _shoot_at(a.position + chest)
	_check("carbine: 3rd body shot kills", a.health.dead, "hp %.0f" % a.health.hp)
	a.queue_free()

	var b := _dummy(Vector3(1.5, 0, 0))
	await _ticks(3)
	await _shoot_at(b.position + head)
	_check("headshot does double", is_equal_approx(b.health.hp, 20.0) and player.combat.last_shot.head,
		"hp %.0f" % b.health.hp)
	await _shoot_at(b.position + chest)
	_check("headshot + body shot kills", b.health.dead, "hp %.0f" % b.health.hp)
	b.queue_free()

	var w := WeaponData.carbine()
	_check("damage falls off at range", w.damage_at(10.0) == 40.0 and w.damage_at(80.0) < 30.0,
		"10m %.0f, 80m %.0f" % [w.damage_at(10.0), w.damage_at(80.0)])

	# --- semi-auto and fire rate ---------------------------------------------
	await _spawn(Vector3(0, 0.1, 10))
	var hold := PlayerInput.new()
	hold.aim = true
	hold.fire = true
	await _press(hold, 90)
	_check("holding fire = one shot (semi-auto)", player.combat.mag() == 4, "mag %d" % player.combat.mag())

	var shots := 0
	var t0 := player.combat.mag()
	for k in 60:  # mash fire every other tick for 1 second
		var m := PlayerInput.new()
		m.aim = true
		m.fire = k % 2 == 0
		await _press(m, 1)
	shots = t0 - player.combat.mag()
	_check("fire rate capped (~2.2 shots/s)", shots >= 2 and shots <= 3, "%d shots in 1 s of mashing" % shots)

	# --- ammo and reloads ------------------------------------------------------
	await _spawn(Vector3(0, 0.1, 10))
	for k in 5:
		var f := PlayerInput.new()
		f.fire = true
		await _press(f, 1)
		await _press(PlayerInput.new(), 30)
	_check("mag empties after 5", player.combat.mag() == 0, "mag %d" % player.combat.mag())
	var dry := PlayerInput.new()
	dry.fire = true
	await _press(dry, 1)
	_check("empty trigger pull starts reload", player.combat.is_reloading(), "action %d" % player.combat.action)
	await _press(PlayerInput.new(), 120)
	_check("reload not instant (still going at 2.0 s)", player.combat.is_reloading(), "")
	await _press(PlayerInput.new(), 25)
	_check("reload done ~2.3 s: 5 in mag, 5 in reserve",
		player.combat.mag() == 5 and player.combat.reserve() == 5,
		"%d / %d" % [player.combat.mag(), player.combat.reserve()])

	await _spawn(Vector3(0, 0.1, 10))
	var f1 := PlayerInput.new()
	f1.fire = true
	await _press(f1, 1)
	var r := PlayerInput.new()
	r.reload_pressed = true
	await _press(r, 1)
	var run := PlayerInput.new()
	run.move = Vector2(0, -1)
	run.sprint = true
	await _press(run, 40)
	_check("sprinting cancels reload", not player.combat.is_reloading() and player.combat.mag() == 4,
		"mag %d" % player.combat.mag())
	var run_fire := PlayerInput.new()
	run_fire.move = Vector2(0, -1)
	run_fire.sprint = true
	run_fire.fire = true
	await _press(run_fire, 1)
	_check("can't fire while sprinting", player.combat.mag() == 4, "mag %d" % player.combat.mag())

	# --- weapon switch ---------------------------------------------------------
	await _spawn(Vector3(0, 0.1, 10))
	var sw := PlayerInput.new()
	sw.swap_weapon_pressed = true
	await _press(sw, 1)
	await _press(PlayerInput.new(), 20)
	_check("switch takes time", player.combat.current == 0, "still carbine at 0.33 s")
	await _press(PlayerInput.new(), 40)
	_check("switched to pistol", player.combat.weapon().display_name == "Tally Pistol", player.combat.weapon().display_name)

	# --- healing ---------------------------------------------------------------
	await _spawn(Vector3(0, 0.1, 10))
	player.health.take_damage(70.0)
	var heal := PlayerInput.new()
	heal.heal = true
	await _press(heal, 120)
	await _press(PlayerInput.new(), 2)
	_check("letting go early cancels heal (kit kept)", player.health.hp == 30.0 and player.combat.kits == 1,
		"hp %.0f kits %d" % [player.health.hp, player.combat.kits])
	var heal_move := PlayerInput.new()
	heal_move.heal = true
	heal_move.move = Vector2(0, -1)
	heal_move.sprint = true
	await _press(heal_move, 120)
	var heal_speed := Vector3(player.velocity.x, 0, player.velocity.z).length()
	_check("healing slows you to a crawl, no sprint", heal_speed < player.crouch_speed, "%.2f m/s" % heal_speed)
	heal_move.aim = true
	heal_move.fire = true
	await _press(heal_move, 1)
	_check("can't aim or shoot while healing", not player.is_aiming and player.combat.mag() == 5, "")
	heal_move.fire = false
	await _press(heal_move, 125)
	_check("full 4 s heal: +60 HP, kit used", player.health.hp == 90.0 and player.combat.kits == 0,
		"hp %.0f kits %d" % [player.health.hp, player.combat.kits])
	await _press(PlayerInput.new(), 300)
	_check("no health regen after 5 s", player.health.hp == 90.0, "hp %.0f" % player.health.hp)

	# --- cover -----------------------------------------------------------------
	await _spawn(Vector3(10, 0.1, -4))
	var walled := _dummy(Vector3(10, 0, -16))
	await _ticks(3)
	await _shoot_at(walled.position + chest)
	_check("full wall blocks bullets", walled.health.hp == 100.0, "hp %.0f" % walled.health.hp)
	walled.queue_free()

	# Crouched right behind waist-high cover: hip fire hits the cover, crouch-aim pops over it.
	await _spawn(Vector3(-10, 0.1, -5.2))
	var crouch := PlayerInput.new()
	crouch.crouch_pressed = true
	await _press(crouch, 20)
	var over := _dummy(Vector3(-10, 0, -20))
	await _ticks(3)
	await _shoot_at(over.position + chest, false)
	var hip_hp := over.health.hp
	await _shoot_at(over.position + chest, true)
	_check("crouched hip fire hits the cover", hip_hp == 100.0, "hp %.0f" % hip_hp)
	_check("crouch-aim pops up and shoots over cover", over.health.hp < 100.0, "hp %.0f" % over.health.hp)
	over.queue_free()

	# --- recoil, sway and spread (real values, no precision mode) -------------
	await _spawn(Vector3(0, 0.1, 10))
	player.combat.precision_test = false
	var aimed := PlayerInput.new()
	aimed.aim = true
	await _press(aimed, 120)
	var still_sway := player.combat.sway_degrees()
	var pitch_before := player.look_pitch
	aimed.fire = true
	await _press(aimed, 1)
	aimed.fire = false
	var kept := rad_to_deg(player.look_pitch - pitch_before)
	_check("recoil climbs (part stays for you to pull down)", kept > 0.8 and kept < 2.0, "%.2f° kept" % kept)

	var walk := PlayerInput.new()
	walk.aim = true
	walk.move = Vector2(1, 0)
	await _press(walk, 60)
	var moving_sway := player.combat.sway_degrees()
	_check("moving sways more than standing still", moving_sway > still_sway * 2.0,
		"still %.2f°, moving %.2f°" % [still_sway, moving_sway])
	await _press(aimed, 30)
	var half := player.combat.sway_degrees()
	_check("sway settles slowly (still shaky 0.5 s after stopping)", half > still_sway * 1.4,
		"%.2f° after 0.5 s" % half)
	await _press(aimed, 180)
	_check("sway settles after holding still", player.combat.sway_degrees() < still_sway * 1.2,
		"%.2f° after 3.5 s" % player.combat.sway_degrees())

	var aimed_spread := player.combat.spread_degrees()
	var hip := PlayerInput.new()
	await _press(hip, 5)
	var hip_spread := player.combat.spread_degrees()
	_check("hip fire is far less accurate than aiming", hip_spread > aimed_spread * 10.0,
		"aimed %.2f°, hip %.2f°" % [aimed_spread, hip_spread])
