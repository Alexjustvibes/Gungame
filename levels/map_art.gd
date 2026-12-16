class_name MapArt
extends RefCounted
## Procedural PBR materials and non-colliding architectural/prop dressing.
## Generates 256x256 albedo/normal/roughness maps using FastNoiseLite + Image,
## skipping pixel synthesis in headless mode so automated tests stay fast.

const TEX_SIZE := 256

static var _tex_cache := {}   # surface_key -> {albedo, normal, roughness}
static var _mat_cache := {}   # cache_key -> StandardMaterial3D


static func is_headless() -> bool:
	return DisplayServer.get_name() == "headless"


## Build or reuse a cached PBR StandardMaterial3D for a given surface style.
static func pbr_material(surface_key: String, tint: Color, roughness: float,
		metallic := 0.0, uv_scale := Vector3(0.45, 0.45, 0.45),
		triplanar := true, surface_tag := &"") -> StandardMaterial3D:
	var tag := surface_tag if surface_tag != &"" else _default_surface_tag(surface_key)
	var key := "%s|%s|%.2f|%.2f|%s|%s|%s" % [
		surface_key, tint.to_html(true), roughness, metallic,
		str(uv_scale), str(triplanar), str(tag)]
	if _mat_cache.has(key):
		return _mat_cache[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = tint
	m.roughness = roughness
	m.metallic = metallic
	m.uv1_triplanar = triplanar
	m.uv1_world_triplanar = triplanar
	m.uv1_scale = uv_scale
	m.set_meta("surface", tag)
	if surface_key in ["grime", "oil"]:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if not is_headless():
		var tex := _get_textures(surface_key)
		m.albedo_texture = tex.albedo
		if tex.normal != null:
			m.normal_enabled = true
			m.normal_texture = tex.normal
			m.normal_scale = _normal_scale_for(surface_key)
		if tex.roughness != null:
			m.roughness_texture = tex.roughness
			m.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	_mat_cache[key] = m
	return m


## Emissive material for light housings, beacons, and interior strips.
static func emissive_material(color: Color, energy := 2.4) -> StandardMaterial3D:
	var key := "em|%s|%.2f" % [color.to_html(false), energy]
	if _mat_cache.has(key):
		return _mat_cache[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.35
	m.emission_enabled = true
	m.emission = color
	m.emission_energy_multiplier = energy
	m.set_meta("surface", &"metal")
	_mat_cache[key] = m
	return m


static func _default_surface_tag(surface_key: String) -> StringName:
	match surface_key:
		"brick": return &"brick"
		"wood": return &"wood"
		"cinder", "asphalt": return &"dirt"
		"corrugated_rust", "corrugated_steel", "rusted_steel", "verdigris_steel": return &"metal"
		_: return &"concrete"


static func _normal_scale_for(surface_key: String) -> float:
	match surface_key:
		"brick", "corrugated_rust", "corrugated_steel": return 1.15
		"wood": return 0.9
		"cinder", "asphalt": return 0.95
		"hazard": return 0.45
		_: return 0.75


# --- procedural 256x256 PBR texture generation ------------------------------------------

static func _get_textures(surface_key: String) -> Dictionary:
	if _tex_cache.has(surface_key):
		return _tex_cache[surface_key]
	var tex := _build_textures(surface_key)
	_tex_cache[surface_key] = tex
	return tex


static func _noise_bytes(seed_val: int, freq: float, octaves: int,
		noise_type := FastNoiseLite.TYPE_SIMPLEX_SMOOTH) -> PackedByteArray:
	var n := FastNoiseLite.new()
	n.seed = seed_val
	n.frequency = freq
	n.noise_type = noise_type
	n.fractal_octaves = octaves
	var img := n.get_seamless_image(TEX_SIZE, TEX_SIZE)
	return img.get_data()


static func _hash2(ix: int, iy: int, seed_val: int) -> float:
	var h := ((ix * 374761393 + iy * 668265263 + seed_val * 1442695041) & 0x7fffffff)
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff
	return float(h & 0xffff) / 65535.0


static func _build_textures(surface_key: String) -> Dictionary:
	var n_px := TEX_SIZE * TEX_SIZE
	var heights := PackedFloat32Array()
	heights.resize(n_px)
	var alb := PackedByteArray()
	var rgh := PackedByteArray()
	var is_decal := surface_key in ["grime", "oil"]
	alb.resize(n_px * (4 if is_decal else 3))
	rgh.resize(n_px)

	var lo := _noise_bytes(101 + surface_key.hash(), 0.03, 4)
	var hi := _noise_bytes(409 + surface_key.hash(), 0.11, 3)

	match surface_key:
		"brick":
			_fill_brick(heights, alb, rgh, lo, hi)
		"corrugated_rust", "corrugated_steel", "rusted_steel":
			_fill_corrugated(heights, alb, rgh, lo, hi, surface_key)
		"wood":
			_fill_wood(heights, alb, rgh, lo, hi)
		"cinder", "asphalt":
			_fill_cinder(heights, alb, rgh, lo, hi)
		"canal_concrete", "verdigris":
			_fill_canal_concrete(heights, alb, rgh, lo, hi)
		"verdigris_steel":
			_fill_verdigris_steel(heights, alb, rgh, lo, hi)
		"hazard":
			_fill_hazard(heights, alb, rgh, lo, hi)
		"grime", "oil":
			_fill_decal(heights, alb, rgh, lo, hi, surface_key == "oil")
		_:
			_fill_concrete(heights, alb, rgh, lo, hi)

	var alb_fmt := Image.FORMAT_RGBA8 if is_decal else Image.FORMAT_RGB8
	var alb_img := Image.create_from_data(TEX_SIZE, TEX_SIZE, false, alb_fmt, alb)
	alb_img.generate_mipmaps()
	var alb_tex := ImageTexture.create_from_image(alb_img)

	var rgh_img := Image.create_from_data(TEX_SIZE, TEX_SIZE, false, Image.FORMAT_L8, rgh)
	rgh_img.generate_mipmaps()
	var rgh_tex := ImageTexture.create_from_image(rgh_img)

	var norm_tex: ImageTexture = null
	if not is_decal:
		var norm_bytes := _heights_to_normal(heights, 2.2)
		var norm_img := Image.create_from_data(TEX_SIZE, TEX_SIZE, false, Image.FORMAT_RGB8, norm_bytes)
		norm_img.generate_mipmaps()
		norm_tex = ImageTexture.create_from_image(norm_img)

	return {"albedo": alb_tex, "normal": norm_tex, "roughness": rgh_tex}


static func _heights_to_normal(heights: PackedFloat32Array, strength: float) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(TEX_SIZE * TEX_SIZE * 3)
	var mask := TEX_SIZE - 1
	for y in TEX_SIZE:
		var ym := ((y - 1) & mask) * TEX_SIZE
		var y0 := y * TEX_SIZE
		var yp := ((y + 1) & mask) * TEX_SIZE
		for x in TEX_SIZE:
			var xm := (x - 1) & mask
			var xp := (x + 1) & mask
			var dx := (heights[y0 + xp] - heights[y0 + xm]) * strength
			var dy := (heights[yp + x] - heights[ym + x]) * strength
			var inv := 1.0 / sqrt(dx * dx + dy * dy + 1.0)
			var idx := (y0 + x) * 3
			out[idx] = int(clampf((-dx * inv * 0.5 + 0.5) * 255.0, 0.0, 255.0))
			out[idx + 1] = int(clampf((-dy * inv * 0.5 + 0.5) * 255.0, 0.0, 255.0))
			out[idx + 2] = int(clampf((inv * 0.5 + 0.5) * 255.0, 0.0, 255.0))
	return out


static func _set_rgb(alb: PackedByteArray, idx: int, r: float, g: float, b: float) -> void:
	var o := idx * 3
	alb[o] = int(clampf(r * 255.0, 0.0, 255.0))
	alb[o + 1] = int(clampf(g * 255.0, 0.0, 255.0))
	alb[o + 2] = int(clampf(b * 255.0, 0.0, 255.0))


static func _fill_concrete(h: PackedFloat32Array, alb: PackedByteArray, rgh: PackedByteArray,
		lo: PackedByteArray, hi: PackedByteArray) -> void:
	for y in TEX_SIZE:
		var seam_y := y % 128 < 2
		for x in TEX_SIZE:
			var i := y * TEX_SIZE + x
			var n0 := lo[i] / 255.0
			var n1 := hi[i] / 255.0
			var seam_x := x % 128 < 2
			var hole := ((x % 128) - 24) * ((x % 128) - 24) + ((y % 128) - 24) * ((y % 128) - 24) < 12
			var v := 0.80 + (n0 - 0.5) * 0.16 + (n1 - 0.5) * 0.10
			var hv := 0.5 + (n0 - 0.5) * 0.25 + (n1 - 0.5) * 0.35
			if seam_x or seam_y:
				v -= 0.12
				hv -= 0.35
			elif hole:
				v -= 0.18
				hv -= 0.45
			h[i] = hv
			_set_rgb(alb, i, v, v * 0.99, v * 0.97)
			rgh[i] = int(clampf((0.86 + (1.0 - n0) * 0.12) * 255.0, 0.0, 255.0))


static func _fill_brick(h: PackedFloat32Array, alb: PackedByteArray, rgh: PackedByteArray,
		lo: PackedByteArray, hi: PackedByteArray) -> void:
	var rows := 8
	var cols := 4
	var row_h := TEX_SIZE / rows
	var col_w := TEX_SIZE / cols
	for y in TEX_SIZE:
		var r := y / row_h
		var ry := y % row_h
		var offset := (col_w / 2) if (r % 2 == 1) else 0
		for x in TEX_SIZE:
			var i := y * TEX_SIZE + x
			var sx := (x + offset) % TEX_SIZE
			var c := sx / col_w
			var rx := sx % col_w
			var mortar := ry < 3 or rx < 3
			var n0 := lo[i] / 255.0
			var n1 := hi[i] / 255.0
			if mortar:
				h[i] = 0.18 + n1 * 0.1
				var m := 0.52 + n0 * 0.12
				_set_rgb(alb, i, m, m * 0.97, m * 0.92)
				rgh[i] = 248
			else:
				var tone := _hash2(c, r, 77)
				var edge := minf(minf(ry - 3, row_h - ry), minf(rx - 3, col_w - rx))
				var bevel := clampf(edge / 3.0, 0.65, 1.0)
				h[i] = 0.65 * bevel + n1 * 0.2
				var base := 0.72 + (tone - 0.5) * 0.24 + (n0 - 0.5) * 0.12
				_set_rgb(alb, i, base * 1.06, base * 0.88, base * 0.80)
				rgh[i] = int(clampf((0.78 + (1.0 - n1) * 0.16) * 255.0, 0.0, 255.0))


static func _fill_corrugated(h: PackedFloat32Array, alb: PackedByteArray, rgh: PackedByteArray,
		lo: PackedByteArray, hi: PackedByteArray, mode: String) -> void:
	var is_rust := mode != "corrugated_steel"
	var flat := mode == "rusted_steel"
	for y in TEX_SIZE:
		for x in TEX_SIZE:
			var i := y * TEX_SIZE + x
			var n0 := lo[i] / 255.0
			var n1 := hi[i] / 255.0
			var wave := 0.0 if flat else sin(float(x) / float(TEX_SIZE) * TAU * 12.0) * 0.5 + 0.5
			var rust_amt := clampf((n0 * 0.7 + n1 * 0.3 - (0.38 if is_rust else 0.64)) * 3.0, 0.0, 1.0)
			h[i] = wave * 0.72 + n1 * 0.18 + rust_amt * 0.12
			var metal_v := 0.72 + wave * 0.18 + (n1 - 0.5) * 0.08
			var r := lerpf(metal_v * 0.92, 0.78 + n1 * 0.14, rust_amt)
			var g := lerpf(metal_v * 0.96, 0.48 + n1 * 0.08, rust_amt)
			var b := lerpf(metal_v * 1.0, 0.36 + n1 * 0.06, rust_amt)
			_set_rgb(alb, i, r, g, b)
			rgh[i] = int(clampf(lerpf(0.42 + n1 * 0.14, 0.92, rust_amt) * 255.0, 0.0, 255.0))


static func _fill_wood(h: PackedFloat32Array, alb: PackedByteArray, rgh: PackedByteArray,
		lo: PackedByteArray, hi: PackedByteArray) -> void:
	var plank_h := 32
	for y in TEX_SIZE:
		var p := y / plank_h
		var py := y % plank_h
		var seam_y := py < 2
		for x in TEX_SIZE:
			var i := y * TEX_SIZE + x
			var grain_i := ((y * 2 + int(sin(x * 0.04 + p) * 3.0)) & 255) * TEX_SIZE + ((x / 4) & 255)
			var n0 := lo[i] / 255.0
			var grain := hi[grain_i] / 255.0
			var tone := _hash2(p, 3, 29)
			var joint_x := (x + p * 89) % 192 < 2
			if seam_y or joint_x:
				h[i] = 0.15
				_set_rgb(alb, i, 0.42, 0.35, 0.28)
				rgh[i] = 245
			else:
				h[i] = 0.55 + grain * 0.28
				var v := 0.78 + (tone - 0.5) * 0.18 + (grain - 0.5) * 0.16 + (n0 - 0.5) * 0.10
				_set_rgb(alb, i, v * 1.04, v * 0.94, v * 0.82)
				rgh[i] = int(clampf((0.80 + (1.0 - grain) * 0.16) * 255.0, 0.0, 255.0))


static func _fill_cinder(h: PackedFloat32Array, alb: PackedByteArray, rgh: PackedByteArray,
		lo: PackedByteArray, hi: PackedByteArray) -> void:
	for i in TEX_SIZE * TEX_SIZE:
		var n0 := lo[i] / 255.0
		var n1 := hi[i] / 255.0
		var puddle := clampf((0.36 - n0) * 6.0, 0.0, 1.0)
		h[i] = lerpf(0.35 + n1 * 0.45 + n0 * 0.15, 0.30, puddle)
		var v := lerpf(0.78 + (n1 - 0.5) * 0.24 + (n0 - 0.5) * 0.14, 0.56, puddle)
		_set_rgb(alb, i, v, v * 0.99, v * 0.96)
		rgh[i] = int(clampf(lerpf(0.92 + (1.0 - n1) * 0.08, 0.24, puddle) * 255.0, 0.0, 255.0))


static func _fill_canal_concrete(h: PackedFloat32Array, alb: PackedByteArray, rgh: PackedByteArray,
		lo: PackedByteArray, hi: PackedByteArray) -> void:
	for y in TEX_SIZE:
		var waterline := clampf(float(y) / float(TEX_SIZE), 0.0, 1.0)
		var damp := smoothstep(0.45, 0.92, waterline)
		var seam_y := y % 128 < 2
		for x in TEX_SIZE:
			var i := y * TEX_SIZE + x
			var n0 := lo[i] / 255.0
			var n1 := hi[i] / 255.0
			var seam_x := x % 128 < 2
			var algae := clampf((n0 - 0.42) * 2.5 * damp, 0.0, 1.0)
			h[i] = 0.5 + (n1 - 0.5) * 0.32 - (0.32 if seam_x or seam_y else 0.0)
			var base := (0.84 + (n1 - 0.5) * 0.14) * lerpf(1.0, 0.68, damp)
			if seam_x or seam_y:
				base *= 0.84
			var r := lerpf(base * 0.95, base * 0.62, algae)
			var g := lerpf(base * 0.98, base * 0.92, algae)
			var b := lerpf(base * 1.02, base * 0.78, algae)
			_set_rgb(alb, i, r, g, b)
			rgh[i] = int(clampf(lerpf(0.88, 0.32, damp * 0.85) * 255.0, 0.0, 255.0))


static func _fill_verdigris_steel(h: PackedFloat32Array, alb: PackedByteArray, rgh: PackedByteArray,
		lo: PackedByteArray, hi: PackedByteArray) -> void:
	for y in TEX_SIZE:
		var rivet_row := (y % 64) >= 4 and (y % 64) <= 9
		for x in TEX_SIZE:
			var i := y * TEX_SIZE + x
			var n0 := lo[i] / 255.0
			var n1 := hi[i] / 255.0
			var rivet := rivet_row and ((x % 32) >= 13 and (x % 32) <= 18)
			var ox := clampf((n0 - 0.42) * 2.4, 0.0, 1.0)
			h[i] = (0.85 if rivet else 0.45) + n1 * 0.16
			var v := 0.72 + (n1 - 0.5) * 0.16
			_set_rgb(alb, i, lerpf(v * 0.85, 0.55, ox), lerpf(v * 0.95, 0.85, ox), lerpf(v * 0.92, 0.78, ox))
			rgh[i] = int(clampf(lerpf(0.48, 0.86, ox) * 255.0, 0.0, 255.0))


static func _fill_hazard(h: PackedFloat32Array, alb: PackedByteArray, rgh: PackedByteArray,
		lo: PackedByteArray, hi: PackedByteArray) -> void:
	for y in TEX_SIZE:
		for x in TEX_SIZE:
			var i := y * TEX_SIZE + x
			var n0 := lo[i] / 255.0
			var n1 := hi[i] / 255.0
			var stripe := ((x + y) / 32) % 2 == 0
			var wear := clampf((n0 * 0.65 + n1 * 0.35 - 0.62) * 4.0, 0.0, 1.0)
			h[i] = 0.62 - wear * 0.25 + n1 * 0.12
			var pr := 0.92 if stripe else 0.14
			var pg := 0.72 if stripe else 0.14
			var pb := 0.16 if stripe else 0.13
			_set_rgb(alb, i, lerpf(pr, 0.45, wear), lerpf(pg, 0.44, wear), lerpf(pb, 0.41, wear))
			rgh[i] = int(clampf(lerpf(0.55, 0.92, wear) * 255.0, 0.0, 255.0))


static func _fill_decal(h: PackedFloat32Array, alb: PackedByteArray, rgh: PackedByteArray,
		lo: PackedByteArray, hi: PackedByteArray, is_oil: bool) -> void:
	var half := TEX_SIZE * 0.5
	for y in TEX_SIZE:
		var dy := (float(y) - half) / half
		for x in TEX_SIZE:
			var dx := (float(x) - half) / half
			var i := y * TEX_SIZE + x
			var n0 := lo[i] / 255.0
			var n1 := hi[i] / 255.0
			var dist := sqrt(dx * dx + dy * dy) + (n0 - 0.5) * 0.35
			var alpha := clampf(1.0 - smoothstep(0.32, 0.96, dist), 0.0, 1.0)
			alpha *= 0.65 + n1 * 0.35
			h[i] = 0.5
			var o := i * 4
			var v := (0.06 if is_oil else 0.15) + n1 * 0.06
			alb[o] = int(clampf(v * 255.0, 0.0, 255.0))
			alb[o + 1] = int(clampf(v * (0.95 if is_oil else 0.98) * 255.0, 0.0, 255.0))
			alb[o + 2] = int(clampf(v * (1.05 if is_oil else 0.92) * 255.0, 0.0, 255.0))
			alb[o + 3] = int(clampf(alpha * (0.88 if is_oil else 0.72) * 255.0, 0.0, 255.0))
			rgh[i] = 48 if is_oil else 220


# --- mesh helpers -----------------------------------------------------------------------

static func _add_box(parent: Node3D, pos: Vector3, size: Vector3, mat: Material,
		rot := Vector3.ZERO, shadows := true) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	bm.material = mat
	mi.mesh = bm
	mi.position = pos
	mi.rotation = rot
	if not shadows:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


static func _add_cyl(parent: Node3D, pos: Vector3, radius: float, height: float,
		mat: Material, rot := Vector3.ZERO, segs := 10, shadows := true) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = radius
	cm.bottom_radius = radius
	cm.height = height
	cm.radial_segments = segs
	cm.material = mat
	mi.mesh = cm
	mi.position = pos
	mi.rotation = rot
	if not shadows:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


# --- architectural & prop dressing ------------------------------------------------------

## Dress a Jersey barrier mesh with a flared base, chamfered crown, and steel lifting loops.
static func dress_jersey_barrier(mesh_parent: MeshInstance3D, size: Vector3,
		mat_conc: Material, mat_steel: Material) -> void:
	var along_x := size.x >= size.z
	var length := size.x if along_x else size.z
	var thick := size.z if along_x else size.x
	var base_s := Vector3(length, 0.16, thick + 0.16) if along_x else Vector3(thick + 0.16, 0.16, length)
	var cap_s := Vector3(length - 0.04, 0.1, thick * 0.56) if along_x else Vector3(thick * 0.56, 0.1, length - 0.04)
	_add_box(mesh_parent, Vector3(0, -size.y * 0.5 + 0.08, 0), base_s, mat_conc, Vector3.ZERO, false)
	_add_box(mesh_parent, Vector3(0, size.y * 0.5 - 0.02, 0), cap_s, mat_conc, Vector3.ZERO, false)
	for s in [-1.0, 1.0]:
		var off := Vector3(s * length * 0.28, size.y * 0.5 + 0.04, 0) if along_x else Vector3(0, size.y * 0.5 + 0.04, s * length * 0.28)
		_add_box(mesh_parent, off, Vector3(0.14, 0.06, 0.03), mat_steel,
			Vector3.ZERO if along_x else Vector3(0, PI * 0.5, 0), false)


## Dress a wooden crate mesh with pallet runners, corner battens, and steel strapping bands.
static func dress_pallet_crate(mesh_parent: MeshInstance3D, size: Vector3,
		mat_wood: Material, mat_strap: Material) -> void:
	var half := size * 0.5
	# Pallet skids at base + deck overhang.
	for sx in [-0.36, 0.0, 0.36]:
		_add_box(mesh_parent, Vector3(sx * size.x, -half.y + 0.05, 0),
			Vector3(0.12, 0.1, size.z + 0.06), mat_wood, Vector3.ZERO, false)
	_add_box(mesh_parent, Vector3(0, -half.y + 0.12, 0),
		Vector3(size.x + 0.08, 0.04, size.z + 0.08), mat_wood, Vector3.ZERO, false)
	# Vertical corner battens & top rim.
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_add_box(mesh_parent, Vector3(sx * (half.x - 0.03), 0.06, sz * (half.z - 0.03)),
				Vector3(0.1, size.y - 0.14, 0.1), mat_wood, Vector3.ZERO, false)
	# Twin steel banding straps.
	for sx in [-0.28, 0.28]:
		_add_box(mesh_parent, Vector3(sx * size.x, 0.06, 0),
			Vector3(0.04, size.y - 0.08, size.z + 0.03), mat_strap, Vector3.ZERO, false)


## Replace a crate mesh visually with a 4-drum steel barrel pallet inside the same footprint.
static func dress_barrel_pallet(mesh_parent: MeshInstance3D, size: Vector3,
		mat_wood: Material, mat_drum_a: Material, mat_drum_b: Material, mat_metal: Material) -> void:
	# Keep a thin pallet mesh on mesh_parent so child(0) remains a valid MeshInstance3D.
	var pallet := BoxMesh.new()
	pallet.size = Vector3(size.x, 0.12, size.z)
	pallet.material = mat_wood
	mesh_parent.mesh = pallet
	mesh_parent.position.y -= size.y * 0.5 - 0.06
	var drum_h := size.y - 0.14
	var drum_r := minf(size.x, size.z) * 0.21
	var ox := size.x * 0.24
	var oz := size.z * 0.24
	var idx := 0
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			var pos := Vector3(sx * ox, 0.06 + drum_h * 0.5, sz * oz)
			var mat := mat_drum_a if (idx % 2 == 0) else mat_drum_b
			_add_cyl(mesh_parent, pos, drum_r, drum_h, mat, Vector3.ZERO, 12)
			for ry in [-0.32, 0.0, 0.32]:
				_add_cyl(mesh_parent, pos + Vector3(0, ry * drum_h, 0),
					drum_r + 0.015, 0.04, mat_metal, Vector3.ZERO, 12, false)
			idx += 1


## Dress a boxcar StaticBody3D's MeshInstance3D with bogies, corrugated ribs, sliding doors, and ladders.
static func dress_boxcar(mesh_parent: MeshInstance3D, size: Vector3, mats: Dictionary) -> void:
	var hull_h := size.y - 0.5
	var hull_y := 0.25
	var body_mesh := BoxMesh.new()
	body_mesh.size = Vector3(size.x - 0.08, hull_h, size.z - 0.12)
	body_mesh.material = mats.hull
	mesh_parent.mesh = body_mesh
	mesh_parent.position.y = hull_y

	var half_x := (size.x - 0.08) * 0.5
	var half_z := (size.z - 0.12) * 0.5
	var half_y := hull_h * 0.5
	var bogie_z := half_z - 1.5

	# Undercarriage sill & two wheeled steel bogies beneath the car body.
	_add_box(mesh_parent, Vector3(0, -half_y - 0.06, 0),
		Vector3(size.x * 0.5, 0.14, size.z - 0.4), mats.dark)
	for bz in [-bogie_z, bogie_z]:
		_add_box(mesh_parent, Vector3(0, -half_y - 0.22, bz),
			Vector3(1.85, 0.2, 1.65), mats.dark)
		for wx in [-0.76, 0.76]:
			for wz in [-0.55, 0.55]:
				_add_cyl(mesh_parent, Vector3(wx, -half_y - 0.28, bz + wz),
					0.24, 0.11, mats.steel, Vector3(0, 0, PI * 0.5), 12)

	# Side corrugated ribs + top/bottom sills.
	var ribs := int(size.z / 0.9)
	for side in [-1.0, 1.0]:
		_add_box(mesh_parent, Vector3(side * (half_x + 0.02), half_y - 0.05, 0),
			Vector3(0.06, 0.1, size.z - 0.1), mats.trim, Vector3.ZERO, false)
		_add_box(mesh_parent, Vector3(side * (half_x + 0.02), -half_y + 0.06, 0),
			Vector3(0.06, 0.12, size.z - 0.1), mats.trim, Vector3.ZERO, false)
		for k in range(1, ribs):
			var rz := -half_z + float(k) * (size.z - 0.2) / float(ribs)
			if absf(rz) < 1.1:
				continue
			_add_box(mesh_parent, Vector3(side * (half_x + 0.025), 0, rz),
				Vector3(0.05, hull_h - 0.18, 0.07), mats.trim, Vector3.ZERO, false)
		# Sliding freight door & top track.
		_add_box(mesh_parent, Vector3(side * (half_x + 0.045), -0.02, 0),
			Vector3(0.06, hull_h - 0.24, 2.05), mats.door)
		_add_box(mesh_parent, Vector3(side * (half_x + 0.055), half_y - 0.1, 0),
			Vector3(0.07, 0.06, 3.2), mats.steel, Vector3.ZERO, false)
		# Stripe panel.
		_add_box(mesh_parent, Vector3(side * (half_x + 0.02), 0.15, half_z * 0.58),
			Vector3(0.03, 0.22, 1.4), mats.stripe, Vector3.ZERO, false)

	# End ladders & roof catwalk.
	for ez: float in [-1.0, 1.0]:
		var z_face: float = ez * (half_z + 0.04)
		for rx: float in [-0.22, 0.22]:
			_add_box(mesh_parent, Vector3(0.7 + rx, 0.08, z_face),
				Vector3(0.035, hull_h - 0.1, 0.035), mats.steel, Vector3.ZERO, false)
		for r in 6:
			_add_box(mesh_parent, Vector3(0.7, -half_y + 0.25 + float(r) * 0.34, z_face + ez * 0.02),
				Vector3(0.44, 0.03, 0.03), mats.steel, Vector3.ZERO, false)
	_add_box(mesh_parent, Vector3(0, half_y + 0.05, 0),
		Vector3(0.75, 0.05, size.z - 0.3), mats.wood, Vector3.ZERO, false)


## Dress a solid office footprint as an industrial foreman desk with chair, monitor, and lamp.
static func dress_desk(mesh_parent: MeshInstance3D, size: Vector3,
		mat_wood: Material, mat_steel: Material, mat_lamp: Material) -> void:
	var top := BoxMesh.new()
	top.size = Vector3(size.x, 0.08, size.z)
	top.material = mat_wood
	mesh_parent.mesh = top
	mesh_parent.position.y = size.y * 0.32
	for sx in [-1.0, 1.0]:
		_add_box(mesh_parent, Vector3(sx * (size.x * 0.42), -size.y * 0.42, 0),
			Vector3(0.28, size.y * 0.78, size.z * 0.86), mat_steel)
	_add_box(mesh_parent, Vector3(-size.x * 0.15, 0.22, -0.15),
		Vector3(0.42, 0.3, 0.06), mat_steel, Vector3.ZERO, false)
	_add_box(mesh_parent, Vector3(size.x * 0.22, 0.16, 0.1),
		Vector3(0.18, 0.24, 0.18), mat_lamp, Vector3.ZERO, false)


## Dress a crate footprint inside an office as steel storage lockers.
static func dress_lockers(mesh_parent: MeshInstance3D, size: Vector3,
		mat_body: Material, mat_trim: Material) -> void:
	var locker := BoxMesh.new()
	locker.size = Vector3(size.x * 0.94, size.y, size.z * 0.75)
	locker.material = mat_body
	mesh_parent.mesh = locker
	for sx in [-0.28, 0.0, 0.28]:
		_add_box(mesh_parent, Vector3(sx * size.x, 0.0, size.z * 0.38),
			Vector3(0.04, size.y - 0.08, 0.03), mat_trim, Vector3.ZERO, false)
		_add_box(mesh_parent, Vector3(sx * size.x + 0.1, size.y * 0.28, size.z * 0.39),
			Vector3(0.16, 0.1, 0.02), mat_trim, Vector3.ZERO, false)


## Dress a Pump House boiler tank footprint with cylindrical pressure drums & pipes.
static func dress_boiler(mesh_parent: MeshInstance3D, size: Vector3,
		mat_tank: Material, mat_pipe: Material, mat_gauge: Material) -> void:
	var plinth := BoxMesh.new()
	plinth.size = Vector3(size.x, 0.24, size.z)
	plinth.material = mat_pipe
	mesh_parent.mesh = plinth
	mesh_parent.position.y -= size.y * 0.5 - 0.12
	var r := minf(size.z * 0.42, 0.55)
	_add_cyl(mesh_parent, Vector3(0, 0.12 + r, 0), r, size.x - 0.2,
		mat_tank, Vector3(0, 0, PI * 0.5), 14)
	for sx in [-0.32, 0.32]:
		_add_cyl(mesh_parent, Vector3(sx * size.x, 0.12 + r * 2.0 + 0.2, 0),
			0.12, 0.45, mat_pipe, Vector3.ZERO, 10, false)
	_add_box(mesh_parent, Vector3(0, 0.12 + r * 1.4, size.z * 0.4),
		Vector3(0.24, 0.24, 0.06), mat_gauge, Vector3.ZERO, false)


## Dress a Pump House valve console footprint with pipes, handwheels, and pressure panel.
static func dress_valve_console(mesh_parent: MeshInstance3D, size: Vector3,
		mat_base: Material, mat_pipe: Material, mat_wheel: Material) -> void:
	var base := BoxMesh.new()
	base.size = Vector3(size.x, size.y * 0.65, size.z)
	base.material = mat_base
	mesh_parent.mesh = base
	mesh_parent.position.y -= size.y * 0.175
	for sx in [-0.3, 0.0, 0.3]:
		_add_cyl(mesh_parent, Vector3(sx * size.x, size.y * 0.45, 0), 0.1, 0.4, mat_pipe, Vector3.ZERO, 10)
		_add_cyl(mesh_parent, Vector3(sx * size.x, size.y * 0.68, 0), 0.2, 0.04, mat_wheel, Vector3.ZERO, 12, false)


## Dress the central turbine housing in Sluiceway with a cylindrical generator & intake collar.
static func dress_turbine(mesh_parent: MeshInstance3D, size: Vector3,
		mat_steel: Material, mat_verdigris: Material, mat_hazard: Material) -> void:
	var plinth := BoxMesh.new()
	plinth.size = Vector3(size.x, 0.35, size.z)
	plinth.material = mat_hazard
	mesh_parent.mesh = plinth
	mesh_parent.position.y -= size.y * 0.5 - 0.175
	var drum_h := size.y - 0.35
	_add_cyl(mesh_parent, Vector3(0, 0.175 + drum_h * 0.5, 0), size.x * 0.44, drum_h, mat_verdigris, Vector3.ZERO, 16)
	_add_cyl(mesh_parent, Vector3(0, 0.175 + drum_h + 0.08, 0), size.x * 0.34, 0.16, mat_steel, Vector3.ZERO, 14)
	for a in 4:
		var ang := float(a) * PI * 0.5 + PI * 0.25
		_add_box(mesh_parent, Vector3(cos(ang) * size.x * 0.43, 0.175 + drum_h * 0.5, sin(ang) * size.z * 0.43),
			Vector3(0.22, drum_h * 0.85, 0.22), mat_steel, Vector3(0, -ang, 0), false)


## Dress a tall yard screen wall as steel-framed corrugated privacy fencing.
static func dress_fence(mesh_parent: MeshInstance3D, size: Vector3,
		mat_corr: Material, mat_steel: Material) -> void:
	var panel := BoxMesh.new()
	panel.size = Vector3(size.x * 0.5, size.y - 0.15, size.z - 0.1)
	panel.material = mat_corr
	mesh_parent.mesh = panel
	var along_z := size.z >= size.x
	var length := size.z if along_z else size.x
	var posts := maxi(2, int(length / 2.5) + 1)
	for k in posts:
		var t := float(k) / float(posts - 1) - 0.5
		var off := Vector3(0, 0.05, t * (length - 0.16)) if along_z else Vector3(t * (length - 0.16), 0.05, 0)
		_add_box(mesh_parent, off, Vector3(0.22, size.y + 0.18, 0.22), mat_steel)


## Add steel frames, concrete sills, and lintels around wall openings (non-colliding).
static func add_wall_opening_frames(parent: Node3D, along: Vector3, base: Vector3,
		openings: Array, thick: float, mat_frame: Material, mat_sill: Material) -> void:
	var perp := Vector3(1, 0, 1) - along
	var f_thick := thick + 0.09
	for o in openings:
		var a0: float = o[0]
		var a1: float = o[1]
		var mid := (a0 + a1) * 0.5
		var w := a1 - a0
		var center := base + along * mid
		if o[2] == "door":
			_add_box(parent, center + Vector3(0, 2.34, 0),
				along * (w + 0.22) + Vector3(0, 0.1, 0) + perp * (f_thick + 0.04), mat_frame)
			_add_box(parent, center + Vector3(0, 0.015, 0),
				along * w + Vector3(0, 0.03, 0) + perp * (f_thick + 0.06), mat_sill, Vector3.ZERO, false)
			for side in [-1.0, 1.0]:
				_add_box(parent, base + along * (mid + side * (w * 0.5 - 0.03)) + Vector3(0, 1.15, 0),
					along * 0.07 + Vector3(0, 2.3, 0) + perp * f_thick, mat_frame, Vector3.ZERO, false)
		else:
			_add_box(parent, center + Vector3(0, 0.99, 0),
				along * (w + 0.22) + Vector3(0, 0.08, 0) + perp * (f_thick + 0.08), mat_sill)
			_add_box(parent, center + Vector3(0, 2.03, 0),
				along * (w + 0.22) + Vector3(0, 0.09, 0) + perp * (f_thick + 0.04), mat_frame)
			for side in [-1.0, 1.0]:
				_add_box(parent, base + along * (mid + side * (w * 0.5 - 0.03)) + Vector3(0, 1.5, 0),
					along * 0.07 + Vector3(0, 0.98, 0) + perp * f_thick, mat_frame, Vector3.ZERO, false)


## Build gravel ballast + MultiMesh wooden crossties along a straight track segment.
static func build_rail_track(parent: Node3D, x: float, z0: float, z1: float,
		mat_ballast: Material, mat_tie: Material, mat_steel: Material, include_bumpers := true) -> void:
	var length := absf(z1 - z0)
	var mid_z := (z0 + z1) * 0.5
	_add_box(parent, Vector3(x, 0.012, mid_z), Vector3(2.5, 0.024, length), mat_ballast, Vector3.ZERO, false)

	var spacing := 0.65
	var count := int(length / spacing)
	if count > 0:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		var tie_mesh := BoxMesh.new()
		tie_mesh.size = Vector3(2.2, 0.05, 0.2)
		tie_mesh.material = mat_tie
		mm.mesh = tie_mesh
		mm.instance_count = count
		for k in count:
			var tz := minf(z0, z1) + (float(k) + 0.5) * (length / float(count))
			mm.set_instance_transform(k, Transform3D(Basis(), Vector3(x, 0.025, tz)))
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		parent.add_child(mmi)

	if include_bumpers:
		for bz in [minf(z0, z1) + 0.35, maxf(z0, z1) - 0.35]:
			_add_box(parent, Vector3(x, 0.35, bz), Vector3(1.7, 0.24, 0.25), mat_steel)
			for rx in [-0.72, 0.72]:
				_add_box(parent, Vector3(x + rx, 0.22, bz), Vector3(0.12, 0.44, 0.45), mat_steel)


## Build high open non-colliding steel roof trusses (y >= 3.35m so cameras never snag).
static func build_roof_truss(parent: Node3D, center: Vector3, span_x: float, span_z: float,
		mat_steel: Material, mat_roof: Material, bay_count := 3) -> void:
	var root := Node3D.new()
	root.position = center
	parent.add_child(root)
	var ridge := 0.7
	for k in bay_count:
		var t := (float(k) / float(maxi(1, bay_count - 1)) - 0.5) if bay_count > 1 else 0.0
		var tz := t * (span_z - 1.2)
		_add_box(root, Vector3(0, 0.0, tz), Vector3(span_x, 0.14, 0.14), mat_steel)
		_add_box(root, Vector3(0, ridge, tz), Vector3(span_x * 0.25, 0.12, 0.12), mat_steel)
		var slope_len := sqrt((span_x * 0.5) * (span_x * 0.5) + ridge * ridge)
		var ang := atan2(ridge, span_x * 0.5)
		for sx in [-1.0, 1.0]:
			_add_box(root, Vector3(sx * span_x * 0.25, ridge * 0.5, tz),
				Vector3(slope_len, 0.12, 0.12), mat_steel, Vector3(0, 0, -sx * ang))
			_add_box(root, Vector3(sx * span_x * 0.14, ridge * 0.42, tz),
				Vector3(0.08, ridge * 0.72, 0.08), mat_steel, Vector3(0, 0, sx * 0.38))
	for px in [-0.45, -0.22, 0.0, 0.22, 0.45]:
		var py := ridge * (1.0 - absf(px) * 1.9)
		_add_box(root, Vector3(px * span_x, maxf(0.08, py), 0), Vector3(0.09, 0.09, span_z), mat_steel)
	for sx in [-1.0, 1.0]:
		_add_box(root, Vector3(sx * span_x * 0.36, 0.26, 0),
			Vector3(span_x * 0.28, 0.05, span_z + 0.3), mat_roof, Vector3(0, 0, -sx * 0.1))


## Build an exterior floodlight tower with SpotLight3D (shadows off for 60+ fps).
static func build_floodlight_tower(parent: Node3D, pos: Vector3, aim_target: Vector3,
		mat_steel: Material, mat_emissive: Material, light_color: Color,
		energy := 3.2, light_range := 42.0) -> void:
	var root := Node3D.new()
	root.position = pos
	parent.add_child(root)
	var h := 10.5
	_add_box(root, Vector3(0, h * 0.5, 0), Vector3(0.32, h, 0.32), mat_steel, Vector3.ZERO, false)
	_add_box(root, Vector3(0, 0.5, 0), Vector3(0.9, 1.0, 0.9), mat_steel, Vector3.ZERO, false)
	var head := Node3D.new()
	root.add_child(head)
	head.look_at_from_position(Vector3(0, h, 0), aim_target - pos, Vector3.UP)
	_add_box(head, Vector3(0, 0, 0), Vector3(1.8, 0.22, 0.22), mat_steel, Vector3.ZERO, false)
	for lx in [-0.6, 0.0, 0.6]:
		_add_box(head, Vector3(lx, 0.14, -0.1), Vector3(0.42, 0.28, 0.22), mat_steel, Vector3.ZERO, false)
		_add_box(head, Vector3(lx, 0.14, -0.22), Vector3(0.36, 0.22, 0.04), mat_emissive, Vector3.ZERO, false)
	var spot := SpotLight3D.new()
	spot.position = Vector3(0, 0.05, -0.3)
	spot.light_color = light_color
	spot.light_energy = energy
	spot.spot_range = light_range
	spot.spot_angle = 52.0
	spot.spot_attenuation = 1.15
	spot.shadow_enabled = false
	head.add_child(spot)


## Build distant non-colliding industrial skyline silhouettes around the arena.
static func build_skyline(parent: Node3D, theme: String, mat_dark: Material,
		mat_mid: Material, mat_beacon: Material) -> void:
	var root := Node3D.new()
	root.name = "Skyline"
	parent.add_child(root)
	if theme == "yard":
		# Gantry cranes, cement silos, distant warehouses, and utility poles.
		for spec in [
			[Vector3(-48, 0, -44), 0.35],
			[Vector3(52, 0, 42), 0.35 + PI],
		]:
			var crane := Node3D.new()
			crane.position = spec[0]
			crane.rotation.y = spec[1]
			root.add_child(crane)
			for lx in [-5.5, 5.5]:
				_add_box(crane, Vector3(lx, 9.0, 0), Vector3(0.8, 18.0, 0.8), mat_dark, Vector3.ZERO, false)
			_add_box(crane, Vector3(0, 18.0, 0), Vector3(24.0, 1.3, 1.4), mat_dark, Vector3.ZERO, false)
			_add_box(crane, Vector3(-3.0, 19.6, 0), Vector3(3.2, 2.0, 1.8), mat_mid, Vector3.ZERO, false)
			_add_box(crane, Vector3(8.0, 18.8, 0), Vector3(0.35, 0.35, 0.35), mat_beacon, Vector3.ZERO, false)
		for sx in [-44.0, -39.5, -35.0, 42.0, 46.5]:
			var sz := 38.0 if sx < 0.0 else -40.0
			_add_cyl(root, Vector3(sx, 8.5, sz), 2.1, 17.0, mat_mid, Vector3.ZERO, 12, false)
		for b in [
			[Vector3(0, 5.0, -55), Vector3(32, 10, 12)],
			[Vector3(0, 5.0, 55), Vector3(32, 10, 12)],
			[Vector3(-56, 6.0, 6), Vector3(14, 12, 34)],
			[Vector3(56, 6.0, -6), Vector3(14, 12, 34)],
		]:
			_add_box(root, b[0], b[1], mat_dark, Vector3.ZERO, false)
		# Utility poles along outer west/east roads.
		for side in [-1.0, 1.0]:
			for pz in [-24.0, -8.0, 8.0, 24.0]:
				_add_cyl(root, Vector3(side * 34.5, 4.5, pz), 0.14, 9.0, mat_dark, Vector3.ZERO, 8, false)
				_add_box(root, Vector3(side * 34.5, 8.4, pz), Vector3(1.6, 0.12, 0.12), mat_dark, Vector3.ZERO, false)
			for wx in [-0.6, 0.6]:
				_add_box(root, Vector3(side * 34.5 + wx, 8.35, 0), Vector3(0.03, 0.03, 48.0), mat_dark, Vector3.ZERO, false)
	else:
		# Sluiceway: misty dam retaining walls, intake towers, overhead gantry bridge, distant peaks.
		for sz in [-44.0, 44.0]:
			_add_box(root, Vector3(0, 6.5, sz), Vector3(74, 13, 6), mat_dark, Vector3.ZERO, false)
			for px in [-24.0, -8.0, 8.0, 24.0]:
				_add_box(root, Vector3(px, 10.5, sz - signf(sz) * 2.5), Vector3(3.0, 21.0, 3.5), mat_mid, Vector3.ZERO, false)
				_add_box(root, Vector3(px, 21.2, sz - signf(sz) * 2.5), Vector3(0.4, 0.4, 0.4), mat_beacon, Vector3.ZERO, false)
		for sx in [-52.0, 52.0]:
			_add_box(root, Vector3(sx, 7.5, 0), Vector3(12, 15, 76), mat_dark, Vector3.ZERO, false)
		# Overhead canal maintenance gantry spanning above Z = 0 outside camera clip (y = 9.5m).
		_add_box(root, Vector3(0, 9.8, 0), Vector3(64, 1.1, 1.6), mat_mid, Vector3.ZERO, false)
		for px in [-29.2, 29.2]:
			_add_box(root, Vector3(px, 5.2, 0), Vector3(1.1, 10.4, 1.8), mat_mid, Vector3.ZERO, false)


## Build the steel spring-pedestal bullseye target silhouette on TargetDummy.
static func build_dummy_visual(visual_root: Node3D, height: float,
		face_mat: Material, is_crouched: bool) -> void:
	var steel := pbr_material("corrugated_steel", Color(0.2, 0.22, 0.24), 0.55, 0.5)
	var ring_dark := pbr_material("concrete", Color(0.16, 0.16, 0.16), 0.75)
	var bull := pbr_material("concrete", Color(0.76, 0.34, 0.18), 0.65)
	# Pedestal + spring coil + rear vertical spine bar.
	_add_box(visual_root, Vector3(0, 0.03, 0), Vector3(0.72, 0.06, 0.52), steel, Vector3.ZERO, false)
	_add_cyl(visual_root, Vector3(0, 0.14, 0), 0.08, 0.2, steel, Vector3.ZERO, 10, false)
	_add_box(visual_root, Vector3(0, height * 0.48, -0.055), Vector3(0.08, height * 0.88, 0.05), steel)

	# Torso silhouette plate matching body Hitbox (y = 0.2..height-0.4).
	var torso_h := 0.72 if is_crouched else 1.1
	var torso_y := (height - 0.4) * 0.5
	_add_box(visual_root, Vector3(0, torso_y, -0.015), Vector3(0.64, torso_h, 0.06), steel)
	_add_box(visual_root, Vector3(0, torso_y, 0.005), Vector3(0.58, torso_h - 0.06, 0.07), face_mat)
	# Concentric chest bullseye rings on front (+Z) face.
	var chest_y := torso_y + (0.08 if not is_crouched else 0.02)
	_add_cyl(visual_root, Vector3(0, chest_y, 0.042), 0.2, 0.014, ring_dark, Vector3(PI * 0.5, 0, 0), 16, false)
	_add_cyl(visual_root, Vector3(0, chest_y, 0.047), 0.13, 0.014, face_mat, Vector3(PI * 0.5, 0, 0), 16, false)
	_add_cyl(visual_root, Vector3(0, chest_y, 0.052), 0.065, 0.014, bull, Vector3(PI * 0.5, 0, 0), 14, false)

	# Head plate matching head Hitbox (y = height - 0.2, radius 0.16).
	var head_y := height - 0.2
	_add_cyl(visual_root, Vector3(0, head_y, -0.01), 0.165, 0.06, steel, Vector3(PI * 0.5, 0, 0), 14)
	_add_cyl(visual_root, Vector3(0, head_y, 0.005), 0.145, 0.07, face_mat, Vector3(PI * 0.5, 0, 0), 14)
	_add_cyl(visual_root, Vector3(0, head_y, 0.042), 0.065, 0.014, bull, Vector3(PI * 0.5, 0, 0), 12, false)
