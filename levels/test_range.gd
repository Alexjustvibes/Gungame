extends Node3D
## Movement test range: greybox geometry built in code so it's easy to change.
## Has waist-high cover, shoulder-high cover, full walls, a crawl tunnel
## (to test "can't stand up here"), a ramp and a long sightline lane.

const PLAYER_SCENE := preload("res://player/player.tscn")
const HUD_SCRIPT := preload("res://ui/hud.gd")
const SPAWN := Vector3(0, 0.1, 18)

var player: Player

var _mat_ground: StandardMaterial3D
var _mat_concrete: StandardMaterial3D
var _mat_wood: StandardMaterial3D
var _mat_metal: StandardMaterial3D


func _ready() -> void:
	_make_materials()
	_make_environment()
	_make_geometry()

	player = PLAYER_SCENE.instantiate()
	player.position = SPAWN
	player.rotation.y = 0.0
	add_child(player)
	player.health.died.connect(_on_player_died)
	_make_dummies()

	var hud := CanvasLayer.new()
	hud.set_script(HUD_SCRIPT)
	hud.set("player", player)
	add_child(hud)


func _make_materials() -> void:
	_mat_ground = _mat(Color(0.22, 0.21, 0.18), 1.0)
	_mat_concrete = _mat(Color(0.46, 0.45, 0.42), 0.95)
	_mat_wood = _mat(Color(0.33, 0.25, 0.17), 0.9)
	_mat_metal = _mat(Color(0.28, 0.31, 0.3), 0.55)
	_mat_metal.metallic = 0.4


func _mat(color: Color, roughness: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = roughness
	m.uv1_triplanar = true
	return m


func _make_environment() -> void:
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.38, 0.42, 0.45)
	sky_mat.sky_horizon_color = Color(0.62, 0.63, 0.6)
	sky_mat.ground_horizon_color = Color(0.4, 0.39, 0.35)
	sky_mat.ground_bottom_color = Color(0.15, 0.14, 0.12)
	var sky := Sky.new()
	sky.sky_material = sky_mat

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.7
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.ssao_enabled = true
	env.fog_enabled = true
	env.fog_light_color = Color(0.55, 0.57, 0.55)
	env.fog_density = 0.012
	env.adjustment_enabled = true
	env.adjustment_saturation = 0.72
	env.adjustment_contrast = 1.08

	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-38, -30, 0)
	sun.light_color = Color(1.0, 0.95, 0.85)
	sun.light_energy = 0.9
	sun.shadow_enabled = true
	add_child(sun)


func _make_geometry() -> void:
	# Ground and perimeter.
	_box(Vector3(0, -0.5, 0), Vector3(60, 1, 60), _mat_ground)
	for s in [-1, 1]:
		_box(Vector3(30 * s, 1.75, 0), Vector3(1, 3.5, 60), _mat_concrete)
		_box(Vector3(0, 1.75, 30 * s), Vector3(60, 3.5, 1), _mat_concrete)

	# Waist-high cover lane (crouch behind these).
	for i in 5:
		_box(Vector3(-8 + i * 4, 0.5, 10), Vector3(2.2, 1.0, 0.5), _mat_concrete)
	# Shoulder-high cover (standing peek / crouch hides fully).
	for i in 3:
		_box(Vector3(-6 + i * 6, 0.7, 2), Vector3(1.6, 1.4, 1.6), _mat_wood)
	# Full-height walls with gaps.
	_box(Vector3(-10, 1.3, -6), Vector3(8, 2.6, 0.4), _mat_concrete)
	_box(Vector3(10, 1.3, -6), Vector3(8, 2.6, 0.4), _mat_concrete)
	_box(Vector3(0, 1.3, -12), Vector3(0.4, 2.6, 8), _mat_concrete)

	# Crawl tunnel: ceiling at 1.5 m, too low to stand (tests auto-stay-crouched).
	_box(Vector3(-20, 0.75, -2), Vector3(0.4, 1.5, 8), _mat_metal)
	_box(Vector3(-17.6, 0.75, -2), Vector3(0.4, 1.5, 8), _mat_metal)
	_box(Vector3(-18.8, 1.65, -2), Vector3(2.8, 0.3, 8), _mat_metal)

	# Ramp up to a raised platform.
	var ramp := _box(Vector3(18, 0.6, 6), Vector3(3, 0.3, 7), _mat_wood)
	ramp.rotation_degrees.x = 12.0
	_box(Vector3(18, 0.75, -2), Vector3(5, 1.5, 9), _mat_concrete)

	# Scattered crates along the long lane.
	for p in [Vector3(-14, 0.4, 16), Vector3(14, 0.4, 14), Vector3(-4, 0.4, -20), Vector3(6, 0.4, -22)]:
		_box(p, Vector3(0.8, 0.8, 0.8), _mat_wood)


func _box(pos: Vector3, size: Vector3, mat: Material) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.position = pos
	var mesh := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	bm.material = mat
	mesh.mesh = bm
	body.add_child(mesh)
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	col.shape = shape
	body.add_child(col)
	add_child(body)
	return body


func _make_dummies() -> void:
	# [position, strafe metres, crouched behind cover]
	var setups := [
		[Vector3(-3, 0, 6), 0.0, false],     # close, behind the low-cover line
		[Vector3(4, 0, 8.9), 0.0, true],     # crouched behind waist-high cover (head shot only)
		[Vector3(0, 0, -2), 2.5, false],     # mid-range, strafing
		[Vector3(-8, 0, -14), 0.0, false],   # long range past the wall gap
		[Vector3(8, 0, -24), 3.0, false],    # far, strafing (damage falloff)
		[Vector3(18, 1.5, -4), 0.0, false],  # up on the platform
	]
	for d in setups:
		var dummy := TargetDummy.new()
		dummy.position = d[0]
		dummy.strafe_distance = d[1]
		dummy.crouched = d[2]
		add_child(dummy)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_K:
		player.health.take_damage(25.0)


func _on_player_died(_from: Node) -> void:
	await get_tree().create_timer(2.5).timeout
	player.global_position = SPAWN
	player.velocity = Vector3.ZERO
	player.revive_full()
