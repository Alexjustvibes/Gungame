extends Node
## Fx (autoload): pooled, purely visual VFX engine (tracers, muzzle flashes,
## brass casings, directional impacts, ring-buffered decals, explosions, smoke,
## footsteps, blood drips). Audio is decoupled to /root/Audio with full shims.

enum Impact { NONE, WORLD, FLESH }

const TRACER_SHADER := preload("res://rendering/shaders/tracer_streak.gdshader")

const MAX_TRACERS := 32
const MAX_FLASHES := 12
const MAX_CASINGS := 24
const MAX_SPARKS := 80
const MAX_PUFFS := 48
const MAX_DECALS := 64
const MAX_SHOCKWAVES := 4

const TRACER_SPECS := {
	&"carbine":  {"speed": 235.0, "len": 3.4, "width": 1.00, "core": Color(1.0, 0.90, 0.56), "trail": Color(1.0, 0.46, 0.12), "hdr": 5.2},
	&"marksman": {"speed": 295.0, "len": 4.8, "width": 1.25, "core": Color(1.0, 0.95, 0.72), "trail": Color(1.0, 0.58, 0.20), "hdr": 6.8},
	&"pistol":   {"speed": 185.0, "len": 1.8, "width": 0.72, "core": Color(1.0, 0.78, 0.42), "trail": Color(0.95, 0.36, 0.10), "hdr": 3.4},
	&"revolver": {"speed": 215.0, "len": 2.5, "width": 0.95, "core": Color(1.0, 0.85, 0.48), "trail": Color(1.0, 0.44, 0.12), "hdr": 4.8},
	&"smg":      {"speed": 195.0, "len": 1.75, "width": 0.65, "core": Color(1.0, 0.76, 0.40), "trail": Color(0.92, 0.35, 0.10), "hdr": 3.1},
	&"shotgun":  {"speed": 205.0, "len": 1.7, "width": 0.65, "core": Color(1.0, 0.82, 0.46), "trail": Color(1.0, 0.40, 0.10), "hdr": 4.2},
}

var _rng := RandomNumberGenerator.new()
var _headless := false
var _ready_visuals := false
var _last_scene_id := 0

var _pool_root: Node3D
var _tex_crater: ImageTexture
var _tex_blood: ImageTexture
var _tex_scorch: ImageTexture
var _tex_puff: ImageTexture
var _tex_flash: ImageTexture
var _tex_ring: ImageTexture

var _tracer_mesh: ArrayMesh
var _tracer_mats := {}
var _tracers: Array[Dictionary] = []
var _tracer_head := 0
var _last_flash_pos := Vector3.INF
var _last_flash_ms := -1000

var _flashes: Array[Dictionary] = []
var _flash_head := 0

var _casing_mesh: CylinderMesh
var _casing_mat: StandardMaterial3D
var _casings: Array[Dictionary] = []
var _casing_head := 0

var _spark_mesh: BoxMesh
var _spark_mats := {}
var _sparks: Array[Dictionary] = []
var _spark_head := 0

var _puff_mesh: QuadMesh
var _puffs: Array[Dictionary] = []
var _puff_head := 0

var _decals: Array[Decal] = []
var _decal_head := 0

var _shockwaves: Array[Dictionary] = []
var _shockwave_head := 0

var _smoke_clouds: Array[Dictionary] = []


func _ready() -> void:
	_rng.seed = 1337
	_headless = DisplayServer.get_name() == "headless"
	if not _headless:
		_init_visuals()


func _is_headless() -> bool:
	return _headless


func _audio() -> Node:
	return get_node_or_null("/root/Audio")


static func impact_of(hit: Dictionary) -> int:
	if not hit.has("position"):
		return Impact.NONE
	return Impact.FLESH if hit.has("collider") and hit.collider is Hitbox else Impact.WORLD


static func impact_surface(hit: Dictionary) -> StringName:
	if not hit.has("collider") or hit.collider == null:
		return &"concrete"
	if hit.collider is Hitbox:
		return &"flesh"
	var col: Object = hit.collider
	if col.has_method("get_meta"):
		return StringName(col.get_meta("surface", &"concrete"))
	return &"concrete"


# --- public VFX API ----------------------------------------------------------------

func shot(muzzle: Vector3, end: Vector3, impact: int, loudness: float,
		normal: Vector3 = Vector3.UP, weapon_id: StringName = &"carbine",
		is_head: bool = false, surface: StringName = &"concrete",
		eject_xform: Transform3D = Transform3D(), shooter: Node = null,
		exit_pos: Vector3 = Vector3.INF) -> void:
	var audio := _audio()
	if audio and audio.has_method("play_shot"):
		audio.play_shot(muzzle, end, impact, weapon_id, loudness, shooter, surface)
	if _is_headless():
		return
	_ensure_scene_sync()

	var delta_vec := end - muzzle
	var dist := delta_vec.length()
	var dir := delta_vec / dist if dist > 0.001 else Vector3.FORWARD
	var now_ms := Time.get_ticks_msec()
	var burst_dup := muzzle.distance_squared_to(_last_flash_pos) < 0.04 and (now_ms - _last_flash_ms) < 25

	if weapon_id == &"shotgun" and not burst_dup:
		_spawn_tracer(muzzle, end, weapon_id)
		var side := dir.cross(Vector3.UP)
		if side.length_squared() < 0.001:
			side = Vector3.RIGHT
		side = side.normalized()
		var up := side.cross(dir).normalized()
		var spread := clampf(dist * 0.032, 0.12, 1.4)
		for i in 2:
			var a := float(i) * PI + _rng.randf_range(-0.35, 0.35)
			var r := _rng.randf_range(0.45, 1.0) * spread
			var pellet_end := end + (side * cos(a) + up * sin(a)) * r
			_spawn_tracer(muzzle, pellet_end, weapon_id)
	else:
		_spawn_tracer(muzzle, end, weapon_id)

	if not burst_dup:
		_last_flash_pos = muzzle
		_last_flash_ms = now_ms
		_spawn_muzzle_flash(muzzle, dir, loudness)
		if eject_xform != Transform3D():
			_spawn_casing(eject_xform)

	var n := normal.normalized() if normal.length_squared() > 0.001 else -dir
	if impact != Impact.NONE:
		_spawn_impact(muzzle, end, n, impact, is_head, surface)
		if exit_pos.is_finite() and exit_pos != Vector3.ZERO:
			_spawn_exit_burst(end, exit_pos, dir, impact)


func explosion(at: Vector3, radius: float = 5.0) -> void:
	if _is_headless():
		return
	_ensure_scene_sync()

	# Shockwave ring.
	_spawn_shockwave(at, radius)

	# Fireball light + expanding flash puffs.
	_spawn_explosion_light(at, radius)
	for i in 3:
		var offset := Vector3(_rng.randf_range(-0.35, 0.35), _rng.randf_range(0.1, 0.6), _rng.randf_range(-0.35, 0.35))
		var col := Color(1.0, 0.68, 0.25, 0.95) if i == 0 else Color(0.95, 0.42, 0.12, 0.85)
		_spawn_puff(at + offset, Vector3.UP * _rng.randf_range(0.6, 1.5), radius * 0.32, radius * 0.95, 0.35 + i * 0.08, col, true)

	# Dark smoke plumes.
	for i in 5:
		var ang := float(i) * (TAU / 5.0) + _rng.randf_range(-0.3, 0.3)
		var off := Vector3(cos(ang), 0.25, sin(ang)) * (radius * 0.18)
		var vel := Vector3(cos(ang) * 0.7, _rng.randf_range(1.4, 2.6), sin(ang) * 0.7)
		_spawn_puff(at + off, vel, radius * 0.38, radius * 1.15, _rng.randf_range(1.6, 2.4), Color(0.16, 0.15, 0.14, 0.78), false)

	# Flying debris sparks.
	var floor_y := _ray_floor_y(at + Vector3.UP * 0.4, 3.0, at.y)
	for i in 22:
		var ang := _rng.randf() * TAU
		var elev := _rng.randf_range(0.25, 1.25)
		var spd := _rng.randf_range(5.5, 13.5) * clampf(radius / 5.0, 0.7, 1.6)
		var vel := Vector3(cos(ang) * cos(elev), sin(elev), sin(ang) * cos(elev)) * spd
		var is_hot := i % 3 != 0
		_spawn_spark(at + Vector3.UP * 0.15, vel, &"spark" if is_hot else &"concrete",
			_rng.randf_range(0.4, 0.95), 14.0, floor_y, is_hot, 1.4 if is_hot else 1.8)

	# Ground scorch decal.
	var hit := _ray_world(at + Vector3.UP * 0.5, at + Vector3.DOWN * 2.0)
	if hit.has("position"):
		_place_decal(hit.position, hit.get("normal", Vector3.UP), _tex_scorch, radius * 0.95, Color(1, 1, 1, 0.92))


func smoke_cloud(at: Vector3, radius: float = 6.0, duration: float = 9.0) -> Node3D:
	var root := Node3D.new()
	root.name = "SmokeCloud"
	_world().add_child(root)
	root.global_position = at

	if _is_headless():
		var t := root.create_tween()
		t.tween_interval(maxf(duration, 0.1))
		t.tween_callback(root.queue_free)
		return root

	_ensure_scene_sync()
	var plumes: Array[Dictionary] = []
	var count := 16
	for i in count:
		var mi := MeshInstance3D.new()
		mi.mesh = _puff_mesh
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var mat := StandardMaterial3D.new()
		mat.albedo_texture = _tex_puff
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
		mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		mat.billboard_keep_scale = true
		mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		mat.roughness = 1.0
		var shade := _rng.randf_range(0.42, 0.56)
		mat.albedo_color = Color(shade, shade * 0.99, shade * 0.97, 0.0)
		mi.material_override = mat

		var frac := float(i) / float(count)
		var ang := frac * TAU * 2.4 + _rng.randf_range(-0.4, 0.4)
		var ring_r := radius * (0.08 if i < 3 else _rng.randf_range(0.18, 0.48))
		var base_pos := Vector3(cos(ang) * ring_r, _rng.randf_range(0.45, radius * 0.42), sin(ang) * ring_r)
		mi.position = base_pos * 0.25
		mi.scale = Vector3.ONE * 0.4
		root.add_child(mi)

		plumes.append({
			"mi": mi,
			"mat": mat,
			"base_pos": base_pos,
			"target_scale": radius * _rng.randf_range(0.48, 0.72),
			"phase": _rng.randf() * TAU,
			"drift": Vector3(_rng.randf_range(-0.22, 0.22), _rng.randf_range(0.08, 0.22), _rng.randf_range(-0.22, 0.22)),
			"alpha_max": _rng.randf_range(0.58, 0.76),
		})

	_smoke_clouds.append({
		"root": root,
		"age": 0.0,
		"duration": maxf(duration, 1.5),
		"plumes": plumes,
	})
	return root


func footstep_dust(at: Vector3, surface: StringName, sprinting: bool) -> void:
	if _is_headless():
		return
	_ensure_scene_sync()
	var tint := Color(0.42, 0.40, 0.37, 0.30)
	match surface:
		&"brick", &"rust":
			tint = Color(0.44, 0.31, 0.24, 0.30)
		&"wood":
			tint = Color(0.44, 0.38, 0.30, 0.24)
		&"ground", &"cinder":
			tint = Color(0.32, 0.30, 0.28, 0.34)
	var count := 2 if sprinting else 1
	for i in count:
		var off := Vector3(_rng.randf_range(-0.08, 0.08), 0.05, _rng.randf_range(-0.08, 0.08))
		var vel := Vector3(_rng.randf_range(-0.35, 0.35), _rng.randf_range(0.35, 0.75), _rng.randf_range(-0.35, 0.35))
		var s0 := 0.16 if sprinting else 0.12
		var s1 := 0.58 if sprinting else 0.38
		_spawn_puff(at + off, vel, s0, s1, 0.45 if sprinting else 0.35, tint, false)


func blood_drip(at: Vector3) -> void:
	if _is_headless():
		return
	_ensure_scene_sync()
	var floor_y := _ray_floor_y(at + Vector3.UP * 0.2, 2.0, at.y - 0.5)
	_spawn_spark(at, Vector3(_rng.randf_range(-0.25, 0.25), -0.4, _rng.randf_range(-0.25, 0.25)),
		&"flesh", 0.45, 9.8, floor_y, true, 0.85)
	var hit := _ray_world(at + Vector3.UP * 0.25, at + Vector3.DOWN * 1.8)
	if hit.has("position"):
		_place_decal(hit.position, hit.get("normal", Vector3.UP), _tex_blood,
			_rng.randf_range(0.22, 0.36), Color(0.9, 0.85, 0.85, 0.88))


func ping_marker(at: Vector3, kind: int = 0, _sender_name: String = "") -> void:
	if _is_headless():
		return
	_ensure_scene_sync()
	var col := Color(1.5, 0.42, 0.28, 0.9) if kind == 1 else Color(0.55, 1.25, 1.55, 0.9)
	_spawn_puff(at + Vector3.UP * 0.12, Vector3.UP * 0.35, 0.35, 1.35, 0.75, col, true)


# --- compatibility audio shims -----------------------------------------------------

func play_click(at: Vector3) -> void:
	var audio := _audio()
	if audio and audio.has_method("play_click"):
		audio.play_click(at)


func play_reload_start(at: Vector3) -> void:
	var audio := _audio()
	if audio == null:
		return
	if audio.has_method("play_reload_start"):
		audio.play_reload_start(at)
	elif audio.has_method("play_reload_stage"):
		audio.play_reload_stage(at, &"carbine", &"start")


func play_reload_done(at: Vector3) -> void:
	var audio := _audio()
	if audio == null:
		return
	if audio.has_method("play_reload_done"):
		audio.play_reload_done(at)
	elif audio.has_method("play_reload_stage"):
		audio.play_reload_stage(at, &"carbine", &"done")


func play_hitmarker(is_head: bool = false, killed: bool = false) -> void:
	var audio := _audio()
	if audio and audio.has_method("play_hitmarker"):
		audio.play_hitmarker(is_head, killed)


# --- visual setup & pools ----------------------------------------------------------

func _init_visuals() -> void:
	if _ready_visuals:
		return
	_ready_visuals = true

	_pool_root = Node3D.new()
	_pool_root.name = "FxPool"
	add_child(_pool_root)

	_tex_crater = _make_crater_tex()
	_tex_blood = _make_blood_tex()
	_tex_scorch = _make_scorch_tex()
	_tex_puff = _make_puff_tex()
	_tex_flash = _make_flash_tex()
	_tex_ring = _make_ring_tex()

	_init_tracers()
	_init_flashes()
	_init_casings()
	_init_sparks()
	_init_puffs()
	_init_decals()
	_init_shockwaves()


func _init_tracers() -> void:
	_tracer_mesh = _build_tracer_mesh()
	for id in TRACER_SPECS:
		var spec: Dictionary = TRACER_SPECS[id]
		var mat := ShaderMaterial.new()
		mat.shader = TRACER_SHADER
		mat.set_shader_parameter("core_color", spec.core)
		mat.set_shader_parameter("trail_color", spec.trail)
		mat.set_shader_parameter("hdr_intensity", spec.hdr)
		_tracer_mats[id] = mat

	for i in MAX_TRACERS:
		var mi := MeshInstance3D.new()
		mi.mesh = _tracer_mesh
		mi.material_override = _tracer_mats[&"carbine"]
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visible = false
		_pool_root.add_child(mi)
		_tracers.append({
			"mi": mi,
			"active": false,
			"from": Vector3.ZERO,
			"dir": Vector3.FORWARD,
			"total_dist": 0.0,
			"traveled": 0.0,
			"speed": 230.0,
			"base_len": 3.0,
			"width": 1.0,
			"fade_t": 0.0,
		})


func _build_tracer_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var hw := 0.022
	# Horizontal ribbon (XZ) and vertical ribbon (YZ) from z=0 (tail, UV.y=0) to z=-1 (tip, UV.y=1).
	var quads := [
		[Vector3(-hw, 0, 0), Vector3(hw, 0, 0), Vector3(hw, 0, -1), Vector3(-hw, 0, -1)],
		[Vector3(0, -hw, 0), Vector3(0, hw, 0), Vector3(0, hw, -1), Vector3(0, -hw, -1)],
	]
	for q in quads:
		st.set_uv(Vector2(0, 0)); st.add_vertex(q[0])
		st.set_uv(Vector2(1, 0)); st.add_vertex(q[1])
		st.set_uv(Vector2(1, 1)); st.add_vertex(q[2])
		st.set_uv(Vector2(0, 0)); st.add_vertex(q[0])
		st.set_uv(Vector2(1, 1)); st.add_vertex(q[2])
		st.set_uv(Vector2(0, 1)); st.add_vertex(q[3])
	return st.commit()


func _init_flashes() -> void:
	var flash_mat := StandardMaterial3D.new()
	flash_mat.albedo_texture = _tex_flash
	flash_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	flash_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	flash_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	flash_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	flash_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	flash_mat.albedo_color = Color(1.8, 1.35, 0.72, 1.0)

	var card_mesh := QuadMesh.new()
	card_mesh.size = Vector2(0.28, 0.28)
	var side_mesh := QuadMesh.new()
	side_mesh.size = Vector2(0.42, 0.22)

	for i in MAX_FLASHES:
		var root := Node3D.new()
		root.visible = false
		_pool_root.add_child(root)

		var front := MeshInstance3D.new()
		front.mesh = card_mesh
		front.material_override = flash_mat
		front.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(front)

		var c1 := MeshInstance3D.new()
		c1.mesh = side_mesh
		c1.material_override = flash_mat
		c1.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		c1.position = Vector3(0, 0, -0.16)
		c1.rotation = Vector3(0, PI * 0.5, 0)
		root.add_child(c1)

		var c2 := MeshInstance3D.new()
		c2.mesh = side_mesh
		c2.material_override = flash_mat
		c2.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		c2.position = Vector3(0, 0, -0.16)
		c2.rotation = Vector3(0, PI * 0.5, PI * 0.5)
		root.add_child(c2)

		var light := OmniLight3D.new()
		light.light_color = Color(1.0, 0.72, 0.36)
		light.light_energy = 0.0
		light.omni_range = 4.2
		light.shadow_enabled = false
		root.add_child(light)

		_flashes.append({
			"root": root,
			"light": light,
			"active": false,
			"age": 0.0,
			"max_age": 0.055,
			"peak_energy": 3.2,
			"base_scale": 1.0,
		})


func _init_casings() -> void:
	_casing_mesh = CylinderMesh.new()
	_casing_mesh.top_radius = 0.0055
	_casing_mesh.bottom_radius = 0.0058
	_casing_mesh.height = 0.024
	_casing_mesh.radial_segments = 8

	_casing_mat = StandardMaterial3D.new()
	_casing_mat.albedo_color = Color(0.84, 0.66, 0.24)
	_casing_mat.metallic = 0.88
	_casing_mat.roughness = 0.26

	for i in MAX_CASINGS:
		var mi := MeshInstance3D.new()
		mi.mesh = _casing_mesh
		mi.material_override = _casing_mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visible = false
		_pool_root.add_child(mi)
		_casings.append({
			"mi": mi,
			"active": false,
			"pos": Vector3.ZERO,
			"vel": Vector3.ZERO,
			"rot": Vector3.ZERO,
			"ang_vel": Vector3.ZERO,
			"floor_y": 0.0,
			"age": 0.0,
			"max_age": 1.6,
		})


func _init_sparks() -> void:
	_spark_mesh = BoxMesh.new()
	_spark_mesh.size = Vector3(0.018, 0.018, 0.085)

	var m_spark := StandardMaterial3D.new()
	m_spark.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m_spark.albedo_color = Color(2.4, 1.4, 0.45)
	_spark_mats[&"spark"] = m_spark

	var m_conc := StandardMaterial3D.new()
	m_conc.albedo_color = Color(0.45, 0.43, 0.40)
	m_conc.roughness = 0.95
	_spark_mats[&"concrete"] = m_conc

	var m_brick := StandardMaterial3D.new()
	m_brick.albedo_color = Color(0.48, 0.26, 0.20)
	m_brick.roughness = 0.95
	_spark_mats[&"brick"] = m_brick

	var m_wood := StandardMaterial3D.new()
	m_wood.albedo_color = Color(0.50, 0.36, 0.20)
	m_wood.roughness = 0.9
	_spark_mats[&"wood"] = m_wood

	var m_blood := StandardMaterial3D.new()
	m_blood.albedo_color = Color(0.42, 0.02, 0.02)
	m_blood.roughness = 0.35
	_spark_mats[&"flesh"] = m_blood

	for i in MAX_SPARKS:
		var mi := MeshInstance3D.new()
		mi.mesh = _spark_mesh
		mi.material_override = m_spark
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visible = false
		_pool_root.add_child(mi)
		_sparks.append({
			"mi": mi,
			"active": false,
			"pos": Vector3.ZERO,
			"vel": Vector3.ZERO,
			"gravity": 14.0,
			"floor_y": -100.0,
			"age": 0.0,
			"max_age": 0.3,
			"orient_vel": true,
			"base_scale": Vector3.ONE,
		})


func _init_puffs() -> void:
	_puff_mesh = QuadMesh.new()
	_puff_mesh.size = Vector2.ONE
	for i in MAX_PUFFS:
		var mat := StandardMaterial3D.new()
		mat.albedo_texture = _tex_puff
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		mat.billboard_keep_scale = true
		mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		var mi := MeshInstance3D.new()
		mi.mesh = _puff_mesh
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visible = false
		_pool_root.add_child(mi)
		_puffs.append({
			"mi": mi,
			"mat": mat,
			"active": false,
			"pos": Vector3.ZERO,
			"vel": Vector3.ZERO,
			"s0": 0.1,
			"s1": 0.5,
			"age": 0.0,
			"max_age": 0.4,
			"color": Color.WHITE,
		})


func _init_decals() -> void:
	for i in MAX_DECALS:
		var d := Decal.new()
		d.texture_albedo = _tex_crater
		d.size = Vector3(0.22, 0.16, 0.22)
		d.upper_fade = 0.4
		d.lower_fade = 0.4
		d.normal_fade = 0.55
		d.distance_fade_enabled = true
		d.distance_fade_begin = 42.0
		d.distance_fade_length = 12.0
		d.visible = false
		_pool_root.add_child(d)
		_decals.append(d)


func _init_shockwaves() -> void:
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	for i in MAX_SHOCKWAVES:
		var mat := StandardMaterial3D.new()
		mat.albedo_texture = _tex_ring
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		var mi := MeshInstance3D.new()
		mi.mesh = quad
		mi.material_override = mat
		mi.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visible = false
		_pool_root.add_child(mi)
		_shockwaves.append({
			"mi": mi,
			"mat": mat,
			"active": false,
			"age": 0.0,
			"max_age": 0.32,
			"max_size": 10.0,
		})


# --- per-frame updates -------------------------------------------------------------

func _process(delta: float) -> void:
	if _is_headless() or not _ready_visuals:
		return
	_ensure_scene_sync()
	_tick_tracers(delta)
	_tick_flashes(delta)
	_tick_casings(delta)
	_tick_sparks(delta)
	_tick_puffs(delta)
	_tick_shockwaves(delta)
	_tick_smoke_clouds(delta)


func _ensure_scene_sync() -> void:
	var cur := get_tree().current_scene
	var cur_id := cur.get_instance_id() if cur else 0
	if _last_scene_id != 0 and cur_id != _last_scene_id:
		_reset_pools()
	_last_scene_id = cur_id


func _reset_pools() -> void:
	for tr in _tracers:
		tr.active = false
		tr.mi.visible = false
	for fl in _flashes:
		fl.active = false
		fl.root.visible = false
	for cs in _casings:
		cs.active = false
		cs.mi.visible = false
	for sp in _sparks:
		sp.active = false
		sp.mi.visible = false
	for pf in _puffs:
		pf.active = false
		pf.mi.visible = false
	for sw in _shockwaves:
		sw.active = false
		sw.mi.visible = false
	for d in _decals:
		d.visible = false
	for sc in _smoke_clouds:
		if is_instance_valid(sc.root):
			sc.root.queue_free()
	_smoke_clouds.clear()


func _tick_tracers(delta: float) -> void:
	for tr in _tracers:
		if not tr.active:
			continue
		var total: float = tr.total_dist
		if tr.traveled < total:
			tr.traveled += tr.speed * delta
			var tip_d := minf(tr.traveled, total)
			var tail_d := maxf(0.0, tip_d - minf(tr.base_len, tr.traveled))
			var seg_len := maxf(tip_d - tail_d, 0.05)
			var tail_pos: Vector3 = tr.from + tr.dir * tail_d
			var mi: MeshInstance3D = tr.mi
			mi.global_transform = Transform3D(_basis_looking_at(tr.dir), tail_pos)
			mi.scale = Vector3(tr.width, tr.width, seg_len)
			mi.set_instance_shader_parameter("fade", 1.0)
			if tr.traveled >= total:
				tr.fade_t = 0.025
		else:
			tr.fade_t -= delta
			var f := clampf(tr.fade_t / 0.025, 0.0, 1.0)
			var mi: MeshInstance3D = tr.mi
			mi.set_instance_shader_parameter("fade", f)
			if tr.fade_t <= 0.0:
				tr.active = false
				mi.visible = false


func _tick_flashes(delta: float) -> void:
	for fl in _flashes:
		if not fl.active:
			continue
		fl.age += delta
		if fl.age >= fl.max_age:
			fl.active = false
			fl.root.visible = false
			continue
		var t: float = fl.age / fl.max_age
		var inv: float = 1.0 - t
		var root: Node3D = fl.root
		var s: float = fl.base_scale * (1.0 - t * 0.45)
		root.scale = Vector3.ONE * s
		(fl.light as OmniLight3D).light_energy = fl.peak_energy * inv * inv


func _tick_casings(delta: float) -> void:
	for cs in _casings:
		if not cs.active:
			continue
		cs.age += delta
		if cs.age >= cs.max_age:
			cs.active = false
			cs.mi.visible = false
			continue
		cs.vel.y -= 9.8 * delta
		cs.pos += cs.vel * delta
		cs.rot += cs.ang_vel * delta
		if cs.pos.y <= cs.floor_y + 0.008:
			cs.pos.y = cs.floor_y + 0.008
			if absf(cs.vel.y) > 0.35:
				cs.vel.y = absf(cs.vel.y) * 0.42
				cs.vel.x *= 0.65
				cs.vel.z *= 0.65
				cs.ang_vel *= 0.65
			else:
				cs.vel = Vector3.ZERO
				cs.ang_vel = Vector3.ZERO
		var mi: MeshInstance3D = cs.mi
		mi.global_position = cs.pos
		mi.rotation = cs.rot
		var remain: float = cs.max_age - cs.age
		mi.scale = Vector3.ONE * clampf(remain / 0.2, 0.0, 1.0)


func _tick_sparks(delta: float) -> void:
	for sp in _sparks:
		if not sp.active:
			continue
		sp.age += delta
		if sp.age >= sp.max_age:
			sp.active = false
			sp.mi.visible = false
			continue
		sp.vel.y -= sp.gravity * delta
		sp.pos += sp.vel * delta
		if sp.pos.y <= sp.floor_y + 0.01:
			sp.pos.y = sp.floor_y + 0.01
			sp.vel.y = absf(sp.vel.y) * 0.35
			sp.vel.x *= 0.6
			sp.vel.z *= 0.6
		var mi: MeshInstance3D = sp.mi
		var fade: float = 1.0 - (sp.age / sp.max_age)
		var b := _basis_looking_at(sp.vel.normalized()) if (sp.orient_vel and sp.vel.length_squared() > 0.01) else Basis.from_euler(Vector3(sp.age * 8.0, sp.age * 11.0, 0.0))
		mi.global_transform = Transform3D(b, sp.pos)
		mi.scale = sp.base_scale * fade


func _tick_puffs(delta: float) -> void:
	for pf in _puffs:
		if not pf.active:
			continue
		pf.age += delta
		if pf.age >= pf.max_age:
			pf.active = false
			pf.mi.visible = false
			continue
		var t: float = pf.age / pf.max_age
		pf.pos += pf.vel * delta
		pf.vel *= exp(-3.5 * delta)
		var mi: MeshInstance3D = pf.mi
		mi.global_position = pf.pos
		mi.scale = Vector3.ONE * lerpf(pf.s0, pf.s1, 1.0 - pow(1.0 - t, 2.0))
		var col: Color = pf.color
		col.a *= 1.0 - t * t
		(pf.mat as StandardMaterial3D).albedo_color = col


func _tick_shockwaves(delta: float) -> void:
	for sw in _shockwaves:
		if not sw.active:
			continue
		sw.age += delta
		if sw.age >= sw.max_age:
			sw.active = false
			sw.mi.visible = false
			continue
		var t: float = sw.age / sw.max_age
		var s: float = lerpf(0.5, sw.max_size, 1.0 - pow(1.0 - t, 3.0))
		var mi: MeshInstance3D = sw.mi
		mi.scale = Vector3(s, s, 1.0)
		var mat: StandardMaterial3D = sw.mat
		mat.albedo_color = Color(1.6, 1.05, 0.45, (1.0 - t) * 0.85)


func _tick_smoke_clouds(delta: float) -> void:
	var keep: Array[Dictionary] = []
	for sc in _smoke_clouds:
		if not is_instance_valid(sc.root):
			continue
		sc.age += delta
		var dur: float = sc.duration
		if sc.age >= dur:
			sc.root.queue_free()
			continue
		var grow_t := clampf(sc.age / 0.75, 0.0, 1.0)
		var grow := 1.0 - pow(1.0 - grow_t, 3.0)
		var fade_out := clampf((dur - sc.age) / minf(2.2, dur * 0.35), 0.0, 1.0)
		for pl in sc.plumes:
			var mi: MeshInstance3D = pl.mi
			var mat: StandardMaterial3D = pl.mat
			var drift_off: Vector3 = pl.drift * sc.age
			var sway := Vector3(sin(sc.age * 0.7 + pl.phase), cos(sc.age * 0.5 + pl.phase) * 0.4, cos(sc.age * 0.65 + pl.phase)) * 0.28 * grow
			mi.position = (pl.base_pos + drift_off + sway) * lerpf(0.2, 1.0, grow)
			var s: float = lerpf(0.45, pl.target_scale, grow) * (1.0 + sin(sc.age * 1.2 + pl.phase) * 0.05)
			mi.scale = Vector3.ONE * s
			var col := mat.albedo_color
			col.a = pl.alpha_max * clampf(sc.age / 0.35, 0.0, 1.0) * fade_out
			mat.albedo_color = col
		keep.append(sc)
	_smoke_clouds = keep


# --- spawners ----------------------------------------------------------------------

func _spawn_tracer(from: Vector3, to: Vector3, weapon_id: StringName) -> void:
	var dist := from.distance_to(to)
	if dist < 0.6:
		return
	var spec: Dictionary = TRACER_SPECS.get(weapon_id, TRACER_SPECS[&"carbine"])
	var mat: ShaderMaterial = _tracer_mats.get(weapon_id, _tracer_mats[&"carbine"])
	var tr: Dictionary = _tracers[_tracer_head]
	_tracer_head = (_tracer_head + 1) % MAX_TRACERS

	tr.active = true
	tr.from = from
	tr.dir = (to - from) / dist
	tr.total_dist = dist
	tr.traveled = minf(1.2, dist * 0.35)
	tr.speed = spec.speed
	tr.base_len = spec.len
	tr.width = spec.width
	tr.fade_t = 0.0

	var mi: MeshInstance3D = tr.mi
	mi.material_override = mat
	mi.global_transform = Transform3D(_basis_looking_at(tr.dir), from)
	mi.scale = Vector3(tr.width, tr.width, minf(tr.base_len, tr.traveled))
	mi.set_instance_shader_parameter("fade", 1.0)
	mi.visible = true


func _spawn_muzzle_flash(at: Vector3, dir: Vector3, loudness: float) -> void:
	var fl: Dictionary = _flashes[_flash_head]
	_flash_head = (_flash_head + 1) % MAX_FLASHES
	var scale_l := clampf(loudness, 0.55, 1.55)
	fl.active = true
	fl.age = 0.0
	fl.max_age = 0.055
	fl.peak_energy = 3.2 * scale_l
	fl.base_scale = 0.85 * scale_l

	var root: Node3D = fl.root
	var b := _basis_looking_at(dir) * Basis(Vector3.FORWARD, _rng.randf() * TAU)
	root.global_transform = Transform3D(b, at)
	root.scale = Vector3.ONE * fl.base_scale
	(fl.light as OmniLight3D).light_energy = fl.peak_energy
	(fl.light as OmniLight3D).omni_range = 4.2 * scale_l
	root.visible = true

	# Brief gunsmoke puff from muzzle.
	_spawn_puff(at + dir * 0.12, dir * 1.4 + Vector3.UP * 0.7, 0.09, 0.36 * scale_l, 0.36,
		Color(0.62, 0.60, 0.57, 0.36), false)


func _spawn_casing(eject_xform: Transform3D) -> void:
	var cs: Dictionary = _casings[_casing_head]
	_casing_head = (_casing_head + 1) % MAX_CASINGS
	cs.active = true
	cs.age = 0.0
	cs.max_age = 1.6
	cs.pos = eject_xform.origin
	var right := eject_xform.basis.x.normalized()
	var fwd := -eject_xform.basis.z.normalized()
	cs.vel = right * _rng.randf_range(2.1, 3.2) + Vector3.UP * _rng.randf_range(1.6, 2.4) + fwd * _rng.randf_range(-0.4, 0.4)
	cs.rot = eject_xform.basis.get_euler()
	cs.ang_vel = Vector3(_rng.randf_range(-24, 24), _rng.randf_range(-24, 24), _rng.randf_range(-24, 24))
	cs.floor_y = _ray_floor_y(cs.pos, 3.5, cs.pos.y - 1.35)

	var mi: MeshInstance3D = cs.mi
	mi.global_position = cs.pos
	mi.rotation = cs.rot
	mi.scale = Vector3.ONE
	mi.visible = true


func _spawn_impact(muzzle: Vector3, end: Vector3, normal: Vector3, impact: int, is_head: bool, surface: StringName) -> void:
	var dir := (end - muzzle).normalized()
	var floor_y := _ray_floor_y(end + Vector3.UP * 0.25, 3.5, end.y - 1.5)

	if impact == Impact.FLESH:
		var boost := 1.65 if is_head else 1.0
		var count := 9 if is_head else 6
		_spawn_puff(end + normal * 0.04, normal * 0.8 + dir * 0.6, 0.12 * boost, 0.48 * boost, 0.32,
			Color(0.45, 0.03, 0.03, 0.72), false)
		for i in count:
			var vel := _cone_dir(normal, 0.75) * _rng.randf_range(2.4, 5.2) * boost
			_spawn_spark(end, vel, &"flesh", _rng.randf_range(0.22, 0.42), 11.0, floor_y, true, 0.9 * boost)
		# Cast short ray behind flesh hit for blood spatter on nearby wall/floor.
		var spatter := _ray_world(end + dir * 0.05, end + dir * 2.4)
		if spatter.has("position"):
			_place_decal(spatter.position, spatter.get("normal", -dir), _tex_blood,
				_rng.randf_range(0.32, 0.56) * boost, Color(0.92, 0.88, 0.88, 0.9))
		return

	# World impact by surface type.
	if surface == &"metal" or surface == &"rust":
		var refl := dir.bounce(normal)
		var spark_dir := (refl * 0.55 + normal * 0.45).normalized()
		_spawn_puff(end + normal * 0.03, normal * 1.1, 0.08, 0.32, 0.24, Color(0.75, 0.65, 0.55, 0.4), true)
		for i in 10:
			var vel := _cone_dir(spark_dir, 0.65) * _rng.randf_range(4.5, 10.5)
			_spawn_spark(end + normal * 0.02, vel, &"spark", _rng.randf_range(0.18, 0.34), 13.0, floor_y, true, 1.1)
		_place_decal(end, normal, _tex_crater, _rng.randf_range(0.14, 0.20), Color(0.18, 0.17, 0.16, 0.88))
	elif surface == &"wood":
		_spawn_puff(end + normal * 0.03, normal * 1.0, 0.1, 0.40, 0.34, Color(0.54, 0.44, 0.32, 0.46), false)
		for i in 7:
			var vel := _cone_dir(normal, 0.7) * _rng.randf_range(2.5, 6.2)
			_spawn_spark(end + normal * 0.02, vel, &"wood", _rng.randf_range(0.28, 0.55), 14.0, floor_y, false, 1.35)
		_place_decal(end, normal, _tex_crater, _rng.randf_range(0.16, 0.22), Color(0.24, 0.18, 0.12, 0.9))
	else:
		var chip_kind := &"brick" if surface == &"brick" else &"concrete"
		var dust_col := Color(0.55, 0.34, 0.28, 0.52) if surface == &"brick" else Color(0.58, 0.56, 0.52, 0.52)
		_spawn_puff(end + normal * 0.04, normal * 1.3, 0.12, 0.56, 0.42, dust_col, false)
		for i in 6:
			var vel := _cone_dir(normal, 0.7) * _rng.randf_range(2.2, 5.5)
			_spawn_spark(end + normal * 0.02, vel, chip_kind, _rng.randf_range(0.25, 0.48), 15.0, floor_y, false, 1.25)
		_place_decal(end, normal, _tex_crater, _rng.randf_range(0.18, 0.26), Color(0.85, 0.85, 0.85, 0.92))


func _spawn_exit_burst(_entry: Vector3, exit_pos: Vector3, shot_dir: Vector3, impact: int) -> void:
	var is_flesh := impact == Impact.FLESH
	var col := Color(0.42, 0.03, 0.03, 0.65) if is_flesh else Color(0.55, 0.53, 0.50, 0.42)
	_spawn_puff(exit_pos + shot_dir * 0.04, shot_dir * 1.4, 0.09, 0.36, 0.28, col, false)
	var floor_y := _ray_floor_y(exit_pos + Vector3.UP * 0.2, 3.0, exit_pos.y - 1.5)
	for i in 4:
		var vel := _cone_dir(shot_dir, 0.45) * _rng.randf_range(2.5, 5.2)
		_spawn_spark(exit_pos, vel, &"flesh" if is_flesh else &"concrete", 0.28, 13.0, floor_y, is_flesh, 0.85)


func _spawn_spark(pos: Vector3, vel: Vector3, kind: StringName, max_age: float,
		gravity: float, floor_y: float, orient_vel: bool, scale_mul: float) -> void:
	var sp: Dictionary = _sparks[_spark_head]
	_spark_head = (_spark_head + 1) % MAX_SPARKS
	sp.active = true
	sp.pos = pos
	sp.vel = vel
	sp.gravity = gravity
	sp.floor_y = floor_y
	sp.age = 0.0
	sp.max_age = max_age
	sp.orient_vel = orient_vel
	sp.base_scale = (Vector3(0.55, 0.55, 1.8) if kind == &"spark" else (Vector3(0.7, 0.7, 1.6) if kind == &"wood" else Vector3(0.95, 0.95, 0.55))) * scale_mul

	var mi: MeshInstance3D = sp.mi
	mi.material_override = _spark_mats.get(kind, _spark_mats[&"concrete"])
	mi.global_position = pos
	mi.scale = sp.base_scale
	mi.visible = true


func _spawn_puff(pos: Vector3, vel: Vector3, s0: float, s1: float, max_age: float, color: Color, additive: bool) -> void:
	var pf: Dictionary = _puffs[_puff_head]
	_puff_head = (_puff_head + 1) % MAX_PUFFS
	pf.active = true
	pf.pos = pos
	pf.vel = vel
	pf.s0 = s0
	pf.s1 = s1
	pf.age = 0.0
	pf.max_age = max_age
	pf.color = color

	var mat: StandardMaterial3D = pf.mat
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD if additive else BaseMaterial3D.BLEND_MODE_MIX
	mat.albedo_color = color
	var mi: MeshInstance3D = pf.mi
	mi.global_position = pos
	mi.scale = Vector3.ONE * s0
	mi.visible = true


func _place_decal(at: Vector3, normal: Vector3, tex: Texture2D, size: float, tint: Color) -> void:
	var d: Decal = _decals[_decal_head]
	_decal_head = (_decal_head + 1) % MAX_DECALS
	d.texture_albedo = tex
	d.modulate = tint
	d.size = Vector3(size, 0.16, size)
	d.global_transform = Transform3D(_basis_from_y(normal, _rng.randf() * TAU), at)
	d.visible = true


func _spawn_shockwave(at: Vector3, radius: float) -> void:
	var sw: Dictionary = _shockwaves[_shockwave_head]
	_shockwave_head = (_shockwave_head + 1) % MAX_SHOCKWAVES
	sw.active = true
	sw.age = 0.0
	sw.max_age = 0.30
	sw.max_size = radius * 2.2
	var mi: MeshInstance3D = sw.mi
	mi.global_position = at + Vector3.UP * 0.08
	mi.scale = Vector3(0.5, 0.5, 1.0)
	mi.visible = true


func _spawn_explosion_light(at: Vector3, radius: float) -> void:
	var fl: Dictionary = _flashes[_flash_head]
	_flash_head = (_flash_head + 1) % MAX_FLASHES
	fl.active = true
	fl.age = 0.0
	fl.max_age = 0.36
	fl.peak_energy = 11.0
	fl.base_scale = 2.6
	var root: Node3D = fl.root
	root.global_transform = Transform3D(Basis(), at + Vector3.UP * 0.45)
	root.scale = Vector3.ONE * fl.base_scale
	(fl.light as OmniLight3D).light_energy = fl.peak_energy
	(fl.light as OmniLight3D).omni_range = radius * 2.8
	root.visible = true


# --- math & physics helpers --------------------------------------------------------

func _world() -> Node:
	var scene := get_tree().current_scene
	return scene if scene else get_tree().root


func _ray_world(from: Vector3, to: Vector3) -> Dictionary:
	var world3d := get_viewport().get_world_3d()
	if world3d == null:
		return {}
	var q := PhysicsRayQueryParameters3D.create(from, to, Hitbox.LAYER_WORLD)
	return world3d.direct_space_state.intersect_ray(q)


func _ray_floor_y(from: Vector3, depth: float, fallback: float) -> float:
	var hit := _ray_world(from, from + Vector3.DOWN * depth)
	return hit.position.y if hit.has("position") else fallback


func _cone_dir(axis: Vector3, spread_rad: float) -> Vector3:
	var n := axis.normalized()
	var t1 := n.cross(Vector3.UP if absf(n.y) < 0.9 else Vector3.RIGHT).normalized()
	var t2 := n.cross(t1).normalized()
	var a := _rng.randf() * TAU
	var r := sin(_rng.randf() * spread_rad)
	return (n * cos(spread_rad * _rng.randf()) + (t1 * cos(a) + t2 * sin(a)) * r).normalized()


static func _basis_looking_at(dir: Vector3) -> Basis:
	var fwd := dir.normalized() if dir.length_squared() > 0.0001 else Vector3.FORWARD
	var up := Vector3.UP if absf(fwd.y) < 0.98 else Vector3.RIGHT
	var x := fwd.cross(up).normalized()
	var y := x.cross(fwd).normalized()
	return Basis(x, y, -fwd)


static func _basis_from_y(normal: Vector3, spin: float) -> Basis:
	var y := normal.normalized() if normal.length_squared() > 0.0001 else Vector3.UP
	var ref := Vector3.FORWARD if absf(y.z) < 0.9 else Vector3.RIGHT
	var x := ref.cross(y).normalized()
	var z := x.cross(y).normalized()
	return Basis(x, y, z) * Basis(Vector3.UP, spin)


# --- procedural ImageTextures (once at boot) ---------------------------------------

func _make_crater_tex() -> ImageTexture:
	var sz := 64
	var img := Image.create(sz, sz, false, Image.FORMAT_RGBA8)
	for py in sz:
		for px in sz:
			var u := (float(px) + 0.5) / float(sz) * 2.0 - 1.0
			var v := (float(py) + 0.5) / float(sz) * 2.0 - 1.0
			var r := sqrt(u * u + v * v)
			var ang := atan2(v, u)
			var jag := sin(ang * 7.0 + 0.8) * 0.08 + cos(ang * 13.0) * 0.05
			var rd := r + jag
			var hole := 1.0 - smoothstep(0.18, 0.42, rd)
			var rim := smoothstep(0.28, 0.46, rd) * (1.0 - smoothstep(0.55, 0.88, rd))
			var alpha := clampf(hole + rim * 0.72, 0.0, 1.0) * (1.0 - smoothstep(0.76, 0.98, r))
			var col := Color(0.05, 0.045, 0.04, alpha).lerp(Color(0.28, 0.26, 0.24, alpha), rim * 0.85)
			img.set_pixel(px, py, col)
	return ImageTexture.create_from_image(img)


func _make_blood_tex() -> ImageTexture:
	var sz := 64
	var img := Image.create(sz, sz, false, Image.FORMAT_RGBA8)
	for py in sz:
		for px in sz:
			var u := (float(px) + 0.5) / float(sz) * 2.0 - 1.0
			var v := (float(py) + 0.5) / float(sz) * 2.0 - 1.0
			var r := sqrt(u * u + v * v)
			var ang := atan2(v, u)
			var lobe := sin(ang * 5.0 + 1.2) * 0.14 + sin(ang * 11.0 - 0.5) * 0.09
			var rd := r + lobe
			var body := 1.0 - smoothstep(0.32, 0.68, rd)
			var specks := 1.0 - smoothstep(0.06, 0.14, Vector2(u - 0.52, v + 0.34).length())
			specks = maxf(specks, 1.0 - smoothstep(0.05, 0.12, Vector2(u + 0.46, v - 0.42).length()))
			var alpha := clampf(maxf(body, specks * 0.9), 0.0, 1.0)
			var edge := smoothstep(0.2, 0.65, rd)
			var col := Color(0.18, 0.015, 0.015, alpha).lerp(Color(0.38, 0.025, 0.02, alpha), edge * 0.7)
			img.set_pixel(px, py, col)
	return ImageTexture.create_from_image(img)


func _make_scorch_tex() -> ImageTexture:
	var sz := 64
	var img := Image.create(sz, sz, false, Image.FORMAT_RGBA8)
	for py in sz:
		for px in sz:
			var u := (float(px) + 0.5) / float(sz) * 2.0 - 1.0
			var v := (float(py) + 0.5) / float(sz) * 2.0 - 1.0
			var r := sqrt(u * u + v * v)
			var ang := atan2(v, u)
			var rays := sin(ang * 14.0) * 0.08 + cos(ang * 9.0 + 0.7) * 0.07
			var alpha := pow(clampf(1.0 - (r + rays), 0.0, 1.0), 1.65)
			img.set_pixel(px, py, Color(0.06, 0.055, 0.05, alpha * 0.92))
	return ImageTexture.create_from_image(img)


func _make_puff_tex() -> ImageTexture:
	var sz := 64
	var img := Image.create(sz, sz, false, Image.FORMAT_RGBA8)
	for py in sz:
		for px in sz:
			var u := (float(px) + 0.5) / float(sz) * 2.0 - 1.0
			var v := (float(py) + 0.5) / float(sz) * 2.0 - 1.0
			var r := sqrt(u * u + v * v)
			var ang := atan2(v, u)
			var wisp := sin(ang * 4.0 + r * 3.0) * 0.07 + cos(ang * 7.0 - 1.0) * 0.04
			var a := pow(clampf(1.0 - smoothstep(0.15, 0.96, r + wisp), 0.0, 1.0), 1.45)
			img.set_pixel(px, py, Color(1.0, 1.0, 1.0, a))
	return ImageTexture.create_from_image(img)


func _make_flash_tex() -> ImageTexture:
	var sz := 64
	var img := Image.create(sz, sz, false, Image.FORMAT_RGBA8)
	for py in sz:
		for px in sz:
			var u := (float(px) + 0.5) / float(sz) * 2.0 - 1.0
			var v := (float(py) + 0.5) / float(sz) * 2.0 - 1.0
			var r := sqrt(u * u + v * v)
			var core := exp(-r * r * 14.0)
			var spike_x := exp(-absf(v) * 14.0) * exp(-absf(u) * 2.2)
			var spike_y := exp(-absf(u) * 14.0) * exp(-absf(v) * 2.2)
			var diag1 := exp(-absf(u - v) * 13.0) * exp(-r * 3.2) * 0.65
			var diag2 := exp(-absf(u + v) * 13.0) * exp(-r * 3.2) * 0.65
			var intensity := clampf(core + (spike_x + spike_y) * 0.85 + diag1 + diag2, 0.0, 1.0)
			intensity *= 1.0 - smoothstep(0.78, 1.0, r)
			img.set_pixel(px, py, Color(1.0, 0.94, 0.78, intensity))
	return ImageTexture.create_from_image(img)


func _make_ring_tex() -> ImageTexture:
	var sz := 64
	var img := Image.create(sz, sz, false, Image.FORMAT_RGBA8)
	for py in sz:
		for px in sz:
			var u := (float(px) + 0.5) / float(sz) * 2.0 - 1.0
			var v := (float(py) + 0.5) / float(sz) * 2.0 - 1.0
			var r := sqrt(u * u + v * v)
			var ring := exp(-pow((r - 0.78) * 10.0, 2.0))
			ring *= 1.0 - smoothstep(0.92, 1.0, r)
			img.set_pixel(px, py, Color(1.0, 0.9, 0.7, ring))
	return ImageTexture.create_from_image(img)
