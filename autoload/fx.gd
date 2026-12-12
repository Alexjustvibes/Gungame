extends Node
## Fx (autoload): placeholder shot visuals and sounds.
## The gun sounds are generated in code (filtered noise + a low thump), so
## there are no audio files to license. Swap in real recorded sounds later.

var _snd_shot: AudioStreamWAV
var _snd_click: AudioStreamWAV
var _snd_reload_start: AudioStreamWAV
var _snd_reload_done: AudioStreamWAV
var _snd_hit: AudioStreamWAV
var _tracer_mat: StandardMaterial3D
var _impact_mat: StandardMaterial3D
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.seed = 1337
	_snd_shot = _make_shot()
	_snd_click = _make_click(0.025, 3500.0)
	_snd_reload_start = _make_double_click(0.18)
	_snd_reload_done = _make_double_click(0.09)
	_snd_hit = _make_tick()

	_tracer_mat = StandardMaterial3D.new()
	_tracer_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_tracer_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_tracer_mat.albedo_color = Color(1.0, 0.85, 0.55, 0.55)
	_impact_mat = StandardMaterial3D.new()
	_impact_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_impact_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_impact_mat.albedo_color = Color(0.75, 0.7, 0.6, 0.8)


enum Impact { NONE, WORLD, FLESH }

func shot(muzzle: Vector3, end: Vector3, impact: int, loudness: float) -> void:
	_play3d(_snd_shot, muzzle, linear_to_db(loudness), _rng.randf_range(0.93, 1.05))
	_tracer(muzzle, end)
	_flash(muzzle)
	if impact != Impact.NONE:
		_impact(end, Color(0.45, 0.05, 0.04, 0.9) if impact == Impact.FLESH else Color(0.75, 0.7, 0.6, 0.8))


static func impact_of(hit: Dictionary) -> int:
	if not hit.has("position"):
		return Impact.NONE
	return Impact.FLESH if hit.has("collider") and hit.collider is Hitbox else Impact.WORLD


func play_click(at: Vector3) -> void:
	_play3d(_snd_click, at, -6.0)


func play_reload_start(at: Vector3) -> void:
	_play3d(_snd_reload_start, at, -8.0)


func play_reload_done(at: Vector3) -> void:
	_play3d(_snd_reload_done, at, -6.0, 1.2)


func play_hitmarker() -> void:
	var p := AudioStreamPlayer.new()
	p.stream = _snd_hit
	p.volume_db = -10.0
	add_child(p)
	p.play()
	p.finished.connect(p.queue_free)


# --- visuals -------------------------------------------------------------------

func _tracer(from: Vector3, to: Vector3) -> void:
	var length := from.distance_to(to)
	if length < 0.5:
		return
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.012, 0.012, length)
	mesh.material = _tracer_mat
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_world().add_child(mi)
	mi.global_position = (from + to) * 0.5
	mi.look_at(to, Vector3.UP if absf((to - from).normalized().y) < 0.99 else Vector3.RIGHT)
	_fade_out(mi, 0.07)


func _flash(at: Vector3) -> void:
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.75, 0.4)
	light.light_energy = 3.0
	light.omni_range = 4.0
	_world().add_child(light)
	light.global_position = at
	var t := light.create_tween()
	t.tween_property(light, "light_energy", 0.0, 0.06)
	t.tween_callback(light.queue_free)


func _impact(at: Vector3, color: Color) -> void:
	var mi := MeshInstance3D.new()
	var mesh := SphereMesh.new()
	mesh.radius = 0.06
	mesh.height = 0.12
	var mat := _impact_mat.duplicate() as StandardMaterial3D
	mat.albedo_color = color
	mesh.material = mat
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_world().add_child(mi)
	mi.global_position = at
	var t := mi.create_tween()
	t.tween_property(mi, "scale", Vector3.ONE * 2.5, 0.25)
	t.parallel().tween_property(mat, "albedo_color:a", 0.0, 0.25)
	t.tween_callback(mi.queue_free)


func _fade_out(node: Node3D, time: float) -> void:
	var t := node.create_tween()
	t.tween_interval(time)
	t.tween_callback(node.queue_free)


func _world() -> Node:
	var scene := get_tree().current_scene
	return scene if scene else get_tree().root


func _play3d(stream: AudioStream, at: Vector3, volume_db := 0.0, pitch := 1.0) -> void:
	var p := AudioStreamPlayer3D.new()
	p.stream = stream
	p.volume_db = volume_db
	p.pitch_scale = pitch
	p.unit_size = 12.0
	p.max_distance = 120.0
	_world().add_child(p)
	p.global_position = at
	p.play()
	p.finished.connect(p.queue_free)


# --- procedural sounds ---------------------------------------------------------

const RATE := 22050

func _wav(samples: PackedFloat32Array) -> AudioStreamWAV:
	var data := PackedByteArray()
	data.resize(samples.size() * 2)
	for i in samples.size():
		data.encode_s16(i * 2, int(clampf(samples[i], -1.0, 1.0) * 32000.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = false
	w.data = data
	return w


func _make_shot() -> AudioStreamWAV:
	var n := int(RATE * 0.55)
	var s := PackedFloat32Array()
	s.resize(n)
	var lp := 0.0
	for i in n:
		var t := float(i) / RATE
		var noise := _rng.randf_range(-1.0, 1.0)
		lp = lerpf(lp, noise, 0.35)                     # darker, gritty crack
		var crack := lp * exp(-t * 18.0) * 1.1
		var boom := sin(TAU * 62.0 * t * (1.0 - t * 0.6)) * exp(-t * 7.0) * 0.9
		var tail := lerpf(0.0, noise, 0.08) * exp(-t * 4.0) * 0.6  # room echo
		s[i] = tanh((crack + boom + tail) * 1.6) * 0.9
	return _wav(s)


func _make_click(length: float, brightness: float) -> AudioStreamWAV:
	var n := int(RATE * length)
	var s := PackedFloat32Array()
	s.resize(n)
	for i in n:
		var t := float(i) / RATE
		s[i] = sin(TAU * brightness * t) * _rng.randf_range(0.5, 1.0) * exp(-t * 180.0) * 0.7
	return _wav(s)


func _make_double_click(gap: float) -> AudioStreamWAV:
	var n := int(RATE * (gap + 0.06))
	var s := PackedFloat32Array()
	s.resize(n)
	for i in n:
		var t := float(i) / RATE
		var a := _rng.randf_range(-1, 1) * exp(-t * 120.0)
		var t2 := t - gap
		var b := _rng.randf_range(-1, 1) * exp(-t2 * 90.0) if t2 > 0.0 else 0.0
		s[i] = (a + b) * 0.5
	return _wav(s)


func _make_tick() -> AudioStreamWAV:
	var n := int(RATE * 0.05)
	var s := PackedFloat32Array()
	s.resize(n)
	for i in n:
		var t := float(i) / RATE
		s[i] = sin(TAU * 1800.0 * t) * exp(-t * 90.0) * 0.5
	return _wav(s)
