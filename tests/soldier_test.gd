extends Node3D
## Checks the soldier model lines up with the hit areas in every pose.
## Run headless:  Godot_console.exe --headless --path . res://tests/soldier_test.tscn
## Screenshots (needs a window):  ... res://tests/soldier_test.tscn -- --shots
## saves docs/soldiers.png (both teams, every pose).

const PLAYER_SCENE := preload("res://player/player.tscn")

## name, crouch, aim, sprint, move, downed, dead, action
const CASES := [
	["standing", false, false, false, Vector2.ZERO, false, false, 0],
	["walking", false, false, false, Vector2(0, -1), false, false, 0],
	["running", false, false, true, Vector2(0, -1), false, false, 0],
	["aiming", false, true, false, Vector2.ZERO, false, false, 0],
	["crouched", true, false, false, Vector2.ZERO, false, false, 0],
	["crouch-aim", true, true, false, Vector2.ZERO, false, false, 0],
	["reloading", false, false, false, Vector2.ZERO, false, false, PlayerCombat.Action.RELOAD],
	["healing", false, false, false, Vector2.ZERO, false, false, PlayerCombat.Action.HEAL],
	["downed", false, false, false, Vector2.ZERO, true, false, 0],
	["dead", false, false, false, Vector2.ZERO, false, true, 0],
]

var failures := 0
var _anchors := {}
var _cases := {}


func _check(name: String, ok: bool, detail := "") -> void:
	print(("PASS  " if ok else "FAIL  ") + name + ("  (" + detail + ")" if detail != "" else ""))
	if not ok:
		failures += 1


func _ready() -> void:
	process_physics_priority = 100
	var floor := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = Vector3(160, 1, 160)
	cs.shape = sh
	floor.add_child(cs)
	floor.position.y = -0.5
	add_child(floor)
	await get_tree().physics_frame
	if "--shots" in OS.get_cmdline_user_args():
		await _shots()
		get_tree().quit()
		return
	await _run_checks()
	print("\nRESULT: %s (%d failure(s))" % ["ALL PASS" if failures == 0 else "FAIL", failures])
	get_tree().quit(failures)


func _spawn(pos: Vector3, yaw: float, team: int, c: Array) -> Player:
	var p: Player = PLAYER_SCENE.instantiate()
	p.is_local = false
	p.position = pos
	p.rotation.y = yaw
	add_child(p)
	p.set_team(team)
	_anchors[p] = pos
	_cases[p] = c
	return p


func _drive(p: Player) -> void:
	var c: Array = _cases[p]
	var inp := PlayerInput.new()
	inp.aim = c[2]
	inp.sprint = c[3]
	inp.move = c[4]
	p.input = inp
	if c[1] and p.stance != Player.Stance.CROUCH:
		p._set_stance(Player.Stance.CROUCH)
	p.is_downed = c[5]
	p.is_dead = c[6]
	if c[7] != 0:
		p.combat.action = c[7]
		p.combat.action_time = 1.0


func _physics_process(_delta: float) -> void:
	# Treadmill: walkers keep their walk but stay on their spot.
	for p in _anchors:
		if is_instance_valid(p):
			_drive(p)
			var a: Vector3 = _anchors[p]
			p.global_position = Vector3(a.x, p.global_position.y, a.z)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _run_checks() -> void:
	var players: Array[Player] = []
	var x := 0.0
	for c in CASES:
		for yaw in [0.0, 2.2]:
			players.append(_spawn(Vector3(x, 0.05, 0), yaw, int(yaw > 0), c))
			x += 2.5
	await _frames(90)
	for p in players:
		var c: Array = _cases[p]
		var label := "%s, facing %.1f" % [c[0], p.body.rotation.y]
		if c[6]:
			_check(label + ": dead body is lying on the ground", p.soldier.head_center().y < 0.45,
				"head at %.2f m" % p.soldier.head_center().y)
			continue
		var head: Vector3 = p.soldier.head_center()
		var hb: Vector3 = p.hitboxes[1].global_position
		var d := head.distance_to(hb)
		_check(label + ": head inside the head hit area", d < 0.12, "%.2f m off" % d)
		var body_ok := true
		var body_q := PhysicsShapeQueryParameters3D.new()
		var probe := SphereShape3D.new()
		probe.radius = 0.05
		body_q.shape = probe
		body_q.collide_with_areas = true
		body_q.collide_with_bodies = true
		body_q.collision_mask = Hitbox.LAYER_HITBOX
		# Chest: the middle of the torso must be inside the body hit area.
		var chest: Vector3 = p.soldier._spine.global_transform * Vector3(0, 0.25, 0)
		body_q.transform = Transform3D(Basis(), chest)
		var hits := get_world_3d().direct_space_state.intersect_shape(body_q, 8)
		body_ok = hits.any(func(h): return h.collider == p.hitboxes[0])
		_check(label + ": chest inside the body hit area", body_ok)
		var fwd := -p.body.global_basis.z
		var m := p.muzzle_position() - p.global_position
		m.y = 0
		if not c[5]:
			_check(label + ": gun points forward", m.dot(fwd) > 0.2, "muzzle %.2f m ahead" % m.dot(fwd))


func _shots() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.36, 0.38, 0.4)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.55, 0.56, 0.58)
	e.ambient_light_energy = 0.7
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(-0.8, 0.6, 0)
	sun.light_energy = 1.3
	sun.shadow_enabled = true
	add_child(sun)
	var cam := Camera3D.new()
	add_child(cam)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(200, 200)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.3, 0.29, 0.26)
	gm.roughness = 1.0
	ground.material_override = gm
	add_child(ground)
	get_viewport().size = Vector2i(1920, 900)
	DisplayServer.window_set_size(Vector2i(1920, 900))
	# One picture per team: two rows of five poses, turned three-quarters to the camera.
	var shooter: Player = null
	for t in 2:
		var base := Vector3(t * 40.0, 0.05, 0)
		for i in CASES.size():
			var col := i % 5
			var row := i / 5
			var p := _spawn(base + Vector3((col - 2) * 1.7 + row * 0.5, 0, -row * 2.6), PI - 0.45, t, CASES[i])
			if t == 0 and CASES[i][0] == "aiming":
				shooter = p
	# Over the shoulder, as you see yourself in game (with an enemy downrange).
	var me := _spawn(Vector3(80, 0.05, 0), 0.0, 0, CASES[3])
	_spawn(Vector3(81.5, 0.05, -9), PI + 0.3, 1, CASES[1])
	await _frames(100)
	for t in 2:
		var base := Vector3(t * 40.0, 0, 0)
		cam.position = base + Vector3(-0.8, 2.6, 8.5)
		cam.look_at(base + Vector3(0.1, 0.55, -1.2))
		cam.fov = 36
		cam.current = true
		await _frames(30)
		var path := "res://docs/soldiers_%s.png" % ["ash", "rust"][t]
		get_viewport().get_texture().get_image().save_png(path)
		print("saved " + path)
	cam.global_position = me.global_position + Vector3(0.95, 1.65, 1.8)
	cam.look_at(me.global_position + Vector3(0.6, 1.3, -10.0))
	cam.fov = 44
	await _frames(30)
	get_viewport().get_texture().get_image().save_png("res://docs/soldier_shoulder.png")
	print("saved docs/soldier_shoulder.png")
