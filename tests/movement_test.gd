extends Node3D
## Headless movement checks. Run with:
##   Godot_console.exe --headless --path . res://tests/movement_test.tscn
## Drives a Player through scripted inputs (the same way bots/network will)
## and prints PASS/FAIL for each feel rule.

const RANGE := preload("res://levels/test_range.gd")
const PLAYER_SCENE := preload("res://player/player.tscn")

var player: Player
var failures := 0


func _ready() -> void:
	var level := Node3D.new()
	level.set_script(RANGE)
	# Build only the geometry, not the level's own player/HUD.
	add_child(level)
	for c in level.get_children():
		if c is Player or c is CanvasLayer:
			c.queue_free()
	await get_tree().process_frame
	await _run()
	print("\nRESULT: %s (%d failure(s))" % ["ALL PASS" if failures == 0 else "FAIL", failures])
	get_tree().quit(failures)


func _spawn(pos: Vector3) -> void:
	if player:
		player.queue_free()
		await get_tree().physics_frame
	player = PLAYER_SCENE.instantiate()
	player.is_local = false
	player.position = pos
	add_child(player)
	await _ticks(10)


func _ticks(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func _hold(i: PlayerInput, n: int) -> void:
	for t in n:
		player.input = i
		await get_tree().physics_frame
		# Edge-triggered buttons only fire on the first tick.
		i.crouch_pressed = false
		i.swap_shoulder_pressed = false


func _speed() -> float:
	return Vector3(player.velocity.x, 0, player.velocity.z).length()


func _check(name: String, ok: bool, detail: String) -> void:
	print("%s  %s  (%s)" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _fwd(sprint := false, aim := false) -> PlayerInput:
	var i := PlayerInput.new()
	i.move = Vector2(0, -1)
	i.sprint = sprint
	i.aim = aim
	return i


func _run() -> void:
	# Open ground near the spawn, facing -Z down the range.
	await _spawn(Vector3(0, 0.1, 22))
	await _hold(_fwd(), 6)
	var early := _speed()
	_check("walk builds up (not instant)", early < player.walk_speed * 0.95, "%.2f m/s after 0.1 s" % early)
	await _spawn(Vector3(0, 0.1, 22))
	await _hold(_fwd(), 60)
	_check("walk speed reached", absf(_speed() - player.walk_speed) < 0.15, "%.2f m/s" % _speed())

	await _spawn(Vector3(0, 0.1, 22))
	await _hold(_fwd(true), 90)
	_check("sprint speed reached", absf(_speed() - player.sprint_speed) < 0.15, "%.2f m/s" % _speed())

	await _spawn(Vector3(0, 0.1, 22))
	await _hold(_fwd(true, true), 60)
	_check("aiming blocks sprint", _speed() <= player.aim_walk_speed + 0.05, "%.2f m/s" % _speed())

	var stop := PlayerInput.new()
	await _hold(_fwd(), 60)
	await _hold(stop, 18)
	_check("stops within 0.3 s", _speed() < 0.05, "%.2f m/s" % _speed())

	var c := _fwd()
	c.crouch_pressed = true
	await _spawn(Vector3(0, 0.1, 22))
	await _hold(c, 60)
	_check("crouch speed", absf(_speed() - player.crouch_speed) < 0.1 and player.stance == Player.Stance.CROUCH,
		"%.2f m/s, stance %d" % [_speed(), player.stance])

	# Sideways sprint doesn't count as sprinting.
	await _spawn(Vector3(0, 0.1, 22))
	var side := PlayerInput.new()
	side.move = Vector2(1, 0)
	side.sprint = true
	await _hold(side, 60)
	_check("no sideways sprint", _speed() <= player.walk_speed + 0.05, "%.2f m/s" % _speed())

	# Crawl tunnel: crouch, walk in, try to stand -> must stay crouched.
	await _spawn(Vector3(-18.8, 0.1, 3.5))
	var into := PlayerInput.new()
	into.move = Vector2(0, -1)
	into.crouch_pressed = true
	await _hold(into, 130)
	var inside := player.global_position
	var stand := PlayerInput.new()
	stand.crouch_pressed = true
	await _hold(stand, 10)
	_check("entered tunnel crouched", inside.z < 1.0, "z=%.2f" % inside.z)
	_check("can't stand under low ceiling", player.stance == Player.Stance.CROUCH, "stance %d" % player.stance)

	# Walking into a wall doesn't climb it.
	await _spawn(Vector3(-10, 0.1, -4))
	await _hold(_fwd(), 120)
	_check("blocked by full wall", player.global_position.z > -6.0 and player.global_position.y < 0.3,
		"pos %s" % player.global_position)

	# Ramp onto the raised platform.
	await _spawn(Vector3(18, 0.1, 11))
	await _hold(_fwd(), 220)
	_check("walks up ramp", player.global_position.y > 1.3, "y=%.2f" % player.global_position.y)

	# Look clamps.
	var up := PlayerInput.new()
	up.look = Vector2(0, -0.2)
	await _hold(up, 40)
	_check("pitch clamped", rad_to_deg(player.look_pitch) <= player.pitch_max_deg + 0.01,
		"%.1f°" % rad_to_deg(player.look_pitch))
