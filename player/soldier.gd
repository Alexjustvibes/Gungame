class_name Soldier
extends Node3D
## The look of a player: a detailed tactical soldier built from tapered
## procedural shapes, shaded with ripstop cloth/wear shaders, and posed in code
## every rendered frame. Hitboxes live on Player; poses guarantee head & chest
## alignment in every stance.

const SOLDIER_SHADER := preload("res://rendering/shaders/soldier_surface.gdshader")

# Body measurements (metres, standing ~1.8 m, faces -Z).
const THIGH := 0.45
const SHIN := 0.45
const UPPER_ARM := 0.29
const FOREARM := 0.28
const SPINE := 0.5         ## hips to the base of the neck
const NECK := 0.1           ## base of the neck to the centre of the head
const HIP_WIDTH := 0.1
const SHOULDER_WIDTH := 0.2

## One pose = [hip height, hip shift back (+z), spine lean forward (radians)].
const POSES := {
	"stand": [1.0, 0.0, 0.03],
	"crouch": [0.56, 0.26, 0.62],
	"crouch_aim": [0.72, 0.14, 0.3],
	"down": [0.36, 0.45, 1.3],
	"dead": [0.14, 0.0, 1.57],
}

const TEAM_JACKET := [Color(0.24, 0.31, 0.39), Color(0.44, 0.21, 0.13)]
const TEAM_BAND := [Color(0.48, 0.74, 0.96), Color(0.95, 0.44, 0.14)]
const TEAM_VEST := [Color(0.17, 0.19, 0.20), Color(0.22, 0.19, 0.15)]
const TEAM_RIM := [Color(0.60, 0.72, 0.84), Color(0.84, 0.64, 0.50)]

static var _mats := {}

var player: Player
var muzzle: Marker3D

var _rig: Node3D
var _hips: Node3D
var _spine: Node3D
var _head: Node3D
var _parts := {}            ## name -> Node3D/MeshInstance3D placed each frame
var _weapons := {}          ## weapon_id StringName -> weapon dict
var _weapon_id: StringName = &"carbine"
var _medkit: Node3D

var _body_meshes: Array[MeshInstance3D] = []
var _jacket: Array[MeshInstance3D] = []
var _band: Array[MeshInstance3D] = []
var _vest_meshes: Array[MeshInstance3D] = []

# Smoothed animation state.
var _hip_h := 1.0
var _hip_back := 0.0
var _lean := 0.0
var _roll := 0.0            ## dead: lying on the back
var _phase := 0.0           ## walk cycle
var _step_phase := 0.0      ## footstep crossing accumulator
var _step_left := true
var _breath_t := 0.0
var _stride := 0.0          ## 0..1 leg swing
var _move_dir := Vector3.FORWARD
var _aim := 0.0             ## 0 = low ready, 1 = shouldered
var _sprint := 0.0
var _gun_pitch := 0.0
var _action := 0
var _action_t := 0.0
var _interact_mode := 0
var _weapon := 0
var _reload_stage := 0
var _swap_lower := 0.0
var _down_t := 0.0
var _drip_t := 0.0

# Procedural combat feedback.
var _recoil_kick := 0.0
var _slide_kick := 0.0
var _hit_flash := 0.0
var _flinch := Vector3.ZERO
var _flinch_head := Vector3.ZERO
var _melee_t := 0.0
var _throw_t := 0.0
var _last_base_y := -999.0
var _last_fire_ms := -1000
var _last_hit_ms := -1000
var _last_melee_ms := -1000
var _last_throw_ms := -1000


func setup(p: Player) -> void:
	player = p
	_build()
	set_team(-1)
	if player.health:
		player.health.damaged.connect(_on_health_damaged)
	if player.combat:
		player.combat.fired.connect(_on_combat_fired)


# --- materials ---------------------------------------------------------------------

static func _std_mat(key: String, color: Color, rough := 0.85, metal := 0.0) -> StandardMaterial3D:
	if not _mats.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = color
		m.roughness = rough
		m.metallic = metal
		_mats[key] = m
	return _mats[key]


static func _cloth_mat(key: String, color: Color, rough := 0.88, metal := 0.0,
		fabric := 0.45, dirt := 0.38, rim := 0.28, rim_col := Color(0.68, 0.74, 0.80)) -> ShaderMaterial:
	if not _mats.has(key):
		var m := ShaderMaterial.new()
		m.shader = SOLDIER_SHADER
		m.set_shader_parameter("albedo_color", color)
		m.set_shader_parameter("roughness_val", rough)
		m.set_shader_parameter("metallic_val", metal)
		m.set_shader_parameter("fabric_strength", fabric)
		m.set_shader_parameter("dirt_amount", dirt)
		m.set_shader_parameter("rim_strength", rim)
		m.set_shader_parameter("rim_color", rim_col)
		_mats[key] = m
	return _mats[key]


func set_team(t: int) -> void:
	var valid := t >= 0 and t < 2
	var jacket: Color = TEAM_JACKET[t] if valid else Color(0.32, 0.34, 0.28)
	var band: Color = TEAM_BAND[t] if valid else Color(0.58, 0.56, 0.50)
	var vest: Color = TEAM_VEST[t] if valid else Color(0.20, 0.21, 0.18)
	var rim: Color = TEAM_RIM[t] if valid else Color(0.68, 0.72, 0.74)

	var jm := _cloth_mat("team_jacket_%d" % t, jacket, 0.90, 0.0, 0.55, 0.30, 0.30, rim)
	var bm := _cloth_mat("team_band_%d" % t, band, 0.65, 0.05, 0.20, 0.15, 0.36, rim)
	var vm := _cloth_mat("team_vest_%d" % t, vest, 0.88, 0.04, 0.40, 0.25, 0.28, rim)
	for m in _jacket:
		m.material_override = jm
	for m in _band:
		m.material_override = bm
	for m in _vest_meshes:
		m.material_override = vm


# --- mesh primitives ---------------------------------------------------------------

func _mesh(parent: Node3D, mesh: Mesh, mat: Material, pos := Vector3.ZERO, rot := Vector3.ZERO,
		scale_v := Vector3.ONE, register_body := false) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	mi.scale = scale_v
	parent.add_child(mi)
	if register_body:
		_body_meshes.append(mi)
	return mi


static func _box(size: Vector3) -> BoxMesh:
	var b := BoxMesh.new()
	b.size = size
	return b


static func _cap(radius: float, height: float) -> CapsuleMesh:
	var c := CapsuleMesh.new()
	c.radius = radius
	c.height = maxf(height, radius * 2.0)
	c.radial_segments = 12
	c.rings = 4
	return c


static func _cyl(radius: float, height: float, top := -1.0) -> CylinderMesh:
	var c := CylinderMesh.new()
	c.bottom_radius = radius
	c.top_radius = radius if top < 0.0 else top
	c.height = height
	c.radial_segments = 12
	return c


static func _ball(radius: float) -> SphereMesh:
	var s := SphereMesh.new()
	s.radius = radius
	s.height = radius * 2.0
	s.radial_segments = 16
	s.rings = 8
	return s


# --- building soldier + 6 weapons --------------------------------------------------

func _build() -> void:
	var skin := _cloth_mat("soldier_skin", Color(0.62, 0.47, 0.38), 0.78, 0.0, 0.05, 0.10, 0.20)
	var pants := _cloth_mat("soldier_pants", Color(0.24, 0.24, 0.21), 0.94, 0.0, 0.55, 0.55, 0.26)
	var gear := _cloth_mat("soldier_gear", Color(0.22, 0.21, 0.17), 0.90, 0.04, 0.35, 0.35, 0.26)
	var pack_mat := _cloth_mat("soldier_pack", Color(0.20, 0.20, 0.17), 0.92, 0.02, 0.42, 0.28, 0.24)
	var boots := _cloth_mat("soldier_boots", Color(0.11, 0.095, 0.085), 0.76, 0.05, 0.18, 0.72, 0.22)
	var helmet := _cloth_mat("soldier_helmet", Color(0.25, 0.27, 0.22), 0.68, 0.12, 0.12, 0.05, 0.30)
	var gloves := _cloth_mat("soldier_gloves", Color(0.13, 0.12, 0.11), 0.82, 0.04, 0.25, 0.20, 0.22)
	var collar_wrap := _cloth_mat("collar_wrap", Color(0.28, 0.26, 0.22), 0.94, 0.0, 0.50, 0.12, 0.24)
	var face_mask := _cloth_mat("face_mask", Color(0.16, 0.16, 0.15), 0.92, 0.0, 0.45, 0.08, 0.24)
	var visor_mat := _std_mat("goggle_visor", Color(0.15, 0.18, 0.20), 0.12, 0.70)
	var dark := _std_mat("gun_dark", Color(0.08, 0.08, 0.085), 0.52, 0.25)

	_rig = Node3D.new()
	_rig.name = "Rig"
	add_child(_rig)
	_hips = Node3D.new()
	_hips.name = "Hips"
	_rig.add_child(_hips)

	# Contoured pelvis + gun belt + thigh holster / hip pouch.
	_mesh(_hips, _cap(0.105, 0.28), pants, Vector3(0, -0.02, 0), Vector3(0, 0, PI * 0.5), Vector3(0.9, 1.0, 0.76), true)
	_mesh(_hips, _cyl(0.165, 0.055, 0.172), gear, Vector3(0, 0.065, 0), Vector3.ZERO, Vector3(1.06, 1.0, 0.72), true)
	_mesh(_hips, _box(Vector3(0.06, 0.058, 0.02)), dark, Vector3(0, 0.065, -0.12))
	_mesh(_hips, _box(Vector3(0.065, 0.12, 0.085)), gear, Vector3(-0.185, -0.01, 0.02), Vector3(0, 0, 0.08), Vector3.ONE, true)
	_mesh(_hips, _box(Vector3(0.055, 0.14, 0.085)), gear, Vector3(0.18, -0.04, -0.01), Vector3(0, 0, -0.06), Vector3.ONE, true)

	# Tapered legs, curved knee pads, articulated boots.
	for side in ["L", "R"]:
		_parts["thigh" + side] = _mesh(self, _cyl(0.066, THIGH + 0.05, 0.082), pants, Vector3.ZERO, Vector3.ZERO, Vector3.ONE, true)
		_parts["shin" + side] = _mesh(self, _cyl(0.050, SHIN + 0.04, 0.066), pants, Vector3.ZERO, Vector3.ZERO, Vector3.ONE, true)
		_parts["knee" + side] = _mesh(self, _cyl(0.052, 0.085), gear, Vector3.ZERO, Vector3.ZERO, Vector3(0.95, 1.0, 0.52), true)
		var boot_root := Node3D.new()
		add_child(boot_root)
		_mesh(boot_root, _cyl(0.054, 0.09, 0.058), boots, Vector3(0, 0.04, 0.045), Vector3.ZERO, Vector3.ONE, true)
		_mesh(boot_root, _box(Vector3(0.105, 0.072, 0.22)), boots, Vector3(0, 0.0, -0.02), Vector3.ZERO, Vector3.ONE, true)
		_mesh(boot_root, _cap(0.048, 0.12), boots, Vector3(0, -0.01, -0.115), Vector3(PI * 0.5, 0, 0), Vector3(1.05, 1.0, 0.65), true)
		_parts["boot" + side] = boot_root

	# Spine, tapered athletic torso, compact plate carrier & slim angled assault pack.
	_spine = Node3D.new()
	_spine.name = "Spine"
	_hips.add_child(_spine)

	var torso := _mesh(_spine, _cyl(0.142, 0.44, 0.175), null, Vector3(0, 0.27, 0), Vector3.ZERO, Vector3(1.14, 1.0, 0.68), true)
	_jacket.append(torso)

	# Contoured front/back plates + side cummerbund (slim, zero brick overhangs).
	var carrier_mid := _mesh(_spine, _cyl(0.158, 0.26, 0.168), null, Vector3(0, 0.28, -0.004), Vector3.ZERO, Vector3(1.12, 1.0, 0.72), true)
	_vest_meshes.append(carrier_mid)
	var plate_f := _mesh(_spine, _box(Vector3(0.24, 0.25, 0.036)), null, Vector3(0, 0.30, -0.118), Vector3(0.06, 0, 0), Vector3.ONE, true)
	_vest_meshes.append(plate_f)
	var plate_b := _mesh(_spine, _box(Vector3(0.23, 0.25, 0.035)), null, Vector3(0, 0.30, 0.108), Vector3(-0.05, 0, 0), Vector3.ONE, true)
	_vest_meshes.append(plate_b)

	# High-contrast team shoulder straps & chest/back vest trim stripes.
	for sx in [-0.11, 0.11]:
		var strap := _mesh(_spine, _box(Vector3(0.055, 0.03, 0.21)), null, Vector3(sx, 0.45, -0.005), Vector3.ZERO, Vector3.ONE, true)
		_vest_meshes.append(strap)
		var trim := _mesh(_spine, _box(Vector3(0.058, 0.022, 0.09)), null, Vector3(sx, 0.462, -0.045), Vector3(0.18, 0, 0), Vector3.ONE, true)
		_band.append(trim)
	var chest_stripe := _mesh(_spine, _box(Vector3(0.22, 0.028, 0.022)), null, Vector3(0, 0.39, -0.132), Vector3.ZERO, Vector3.ONE, true)
	_band.append(chest_stripe)
	var back_stripe := _mesh(_spine, _box(Vector3(0.18, 0.026, 0.022)), null, Vector3(0, 0.42, 0.182), Vector3(-0.08, 0, 0), Vector3.ONE, true)
	_band.append(back_stripe)

	# Compact front mag pouches + radio antenna on left shoulder.
	for mx in [-0.082, 0.0, 0.082]:
		_mesh(_spine, _box(Vector3(0.062, 0.105, 0.042)), gear, Vector3(mx, 0.20, -0.145), Vector3.ZERO, Vector3.ONE, true)
	_mesh(_spine, _box(Vector3(0.045, 0.085, 0.032)), gear, Vector3(-0.135, 0.37, -0.115), Vector3(0, 0, 0.08), Vector3.ONE, true)
	_mesh(_spine, _cyl(0.004, 0.16), dark, Vector3(-0.145, 0.48, -0.11))

	# Slim angled assault pack + compact rolled tarp (sleek over-the-shoulder profile!).
	_mesh(_spine, _box(Vector3(0.20, 0.25, 0.075)), pack_mat, Vector3(0, 0.30, 0.145), Vector3(-0.08, 0, 0), Vector3.ONE, true)
	_mesh(_spine, _box(Vector3(0.18, 0.10, 0.055)), gear, Vector3(0, 0.16, 0.138), Vector3(-0.05, 0, 0), Vector3.ONE, true)
	_mesh(_spine, _cyl(0.034, 0.19), pack_mat, Vector3(0, 0.085, 0.145), Vector3(0, 0, PI * 0.5), Vector3.ONE, true)
	_mesh(_spine, _cyl(0.072, 0.08), collar_wrap, Vector3(0, SPINE + 0.015, 0), Vector3.ZERO, Vector3(1.02, 1.0, 0.94), true)

	# Head, balaclava face wrap, chamfered helmet, chin strap, reflective visor, team band.
	_head = Node3D.new()
	_head.name = "Head"
	_head.position = Vector3(0, SPINE, 0)
	_spine.add_child(_head)

	_mesh(_head, _ball(0.098), skin, Vector3(0, NECK, -0.005), Vector3.ZERO, Vector3(0.94, 1.04, 1.0), true)
	_mesh(_head, _cyl(0.086, 0.085, 0.092), face_mask, Vector3(0, NECK - 0.048, -0.015), Vector3(0.1, 0, 0), Vector3(0.95, 1.0, 1.02), true)

	# Chamfered helmet dome + side/nape rim + front NVG mount + chin straps.
	_mesh(_head, _ball(0.122), helmet, Vector3(0, NECK + 0.045, 0.006), Vector3.ZERO, Vector3(1.01, 0.74, 1.08), true)
	_mesh(_head, _cyl(0.125, 0.026, 0.120), helmet, Vector3(0, NECK + 0.015, 0.012), Vector3(0.05, 0, 0), Vector3(1.01, 1.0, 1.06), true)
	_mesh(_head, _box(Vector3(0.044, 0.044, 0.022)), dark, Vector3(0, NECK + 0.068, -0.118), Vector3(-0.18, 0, 0))
	var helm_band := _mesh(_head, _cyl(0.126, 0.026, 0.124), null, Vector3(0, NECK + 0.032, 0.006), Vector3.ZERO, Vector3(1.02, 1.0, 1.09), true)
	_band.append(helm_band)
	for sx in [-0.088, 0.088]:
		_mesh(_head, _box(Vector3(0.014, 0.105, 0.016)), gear, Vector3(sx, NECK - 0.035, -0.028), Vector3(-0.22, 0, -sx * 3.5), Vector3.ONE, true)

	# Reflective tinted tactical goggle visor + housing + strap.
	_mesh(_head, _box(Vector3(0.158, 0.042, 0.028)), gear, Vector3(0, NECK + 0.042, -0.112), Vector3.ZERO, Vector3.ONE, true)
	_mesh(_head, _box(Vector3(0.146, 0.032, 0.016)), visor_mat, Vector3(0, NECK + 0.042, -0.124))
	_mesh(_head, _cyl(0.124, 0.020), dark, Vector3(0, NECK + 0.042, 0.006), Vector3.ZERO, Vector3(1.01, 1.0, 1.07))

	# Arms, compact shoulder deltoid caps, team shoulder bands, elbow pads, articulated hands.
	for side in ["L", "R"]:
		_parts["upper" + side] = _mesh(self, _cyl(0.050, UPPER_ARM + 0.04, 0.062), null, Vector3.ZERO, Vector3.ZERO, Vector3.ONE, true)
		_jacket.append(_parts["upper" + side])
		_parts["fore" + side] = _mesh(self, _cyl(0.040, FOREARM + 0.03, 0.050), null, Vector3.ZERO, Vector3.ZERO, Vector3.ONE, true)
		_jacket.append(_parts["fore" + side])
		_parts["pad" + side] = _mesh(self, _ball(0.056), null, Vector3.ZERO, Vector3.ZERO, Vector3(0.88, 0.78, 0.90), true)
		_jacket.append(_parts["pad" + side])
		_parts["elbow" + side] = _mesh(self, _cyl(0.042, 0.068), gear, Vector3.ZERO, Vector3.ZERO, Vector3(0.92, 1.0, 0.56), true)
		_parts["band" + side] = _mesh(self, _cyl(0.062, 0.052), null, Vector3.ZERO, Vector3.ZERO, Vector3.ONE, true)
		_band.append(_parts["band" + side])

		var hand_root := Node3D.new()
		add_child(hand_root)
		_mesh(hand_root, _box(Vector3(0.064, 0.072, 0.074)), gloves, Vector3.ZERO, Vector3.ZERO, Vector3.ONE, true)
		_mesh(hand_root, _box(Vector3(0.058, 0.045, 0.052)), gloves, Vector3(0, 0.045, -0.01), Vector3(0.25, 0, 0), Vector3.ONE, true)
		_parts["hand" + side] = hand_root

	# Medkit pouch shown during healing.
	_medkit = Node3D.new()
	_medkit.name = "Medkit"
	_medkit.visible = false
	add_child(_medkit)
	var mk_green := _std_mat("medkit_pouch", Color(0.20, 0.30, 0.18), 0.85)
	var mk_cross := _std_mat("medkit_cross", Color(0.86, 0.16, 0.14), 0.7)
	var mk_patch := _std_mat("medkit_patch", Color(0.88, 0.88, 0.84), 0.8)
	_mesh(_medkit, _box(Vector3(0.14, 0.11, 0.07)), mk_green)
	_mesh(_medkit, _box(Vector3(0.065, 0.065, 0.008)), mk_patch, Vector3(0, 0, -0.036))
	_mesh(_medkit, _box(Vector3(0.048, 0.015, 0.012)), mk_cross, Vector3(0, 0, -0.038))
	_mesh(_medkit, _box(Vector3(0.015, 0.048, 0.012)), mk_cross, Vector3(0, 0, -0.038))

	# Build all 6 detailed WeaponData weapon models.
	_build_all_weapons(dark)
	_select_weapon(&"carbine")


func _build_all_weapons(dark: Material) -> void:
	var steel := _std_mat("gun_steel", Color(0.16, 0.165, 0.17), 0.42, 0.72)
	var brushed := _std_mat("gun_brushed", Color(0.32, 0.33, 0.34), 0.34, 0.82)
	var polymer := _std_mat("gun_polymer", Color(0.11, 0.11, 0.115), 0.65, 0.12)
	var wood := _std_mat("gun_wood", Color(0.32, 0.21, 0.12), 0.82, 0.0)
	var walnut := _std_mat("walnut_grip", Color(0.26, 0.15, 0.08), 0.72, 0.0)
	var glass := _std_mat("optic_glass", Color(0.12, 0.22, 0.26), 0.08, 0.85)
	var brass_det := _std_mat("gun_brass", Color(0.75, 0.60, 0.24), 0.35, 0.8)

	_weapons[&"carbine"] = _build_carbine(dark, steel, wood, glass)
	_weapons[&"pistol"] = _build_pistol(dark, brushed, polymer)
	_weapons[&"shotgun"] = _build_shotgun(dark, steel, wood, brass_det)
	_weapons[&"smg"] = _build_smg(dark, steel, polymer, glass)
	_weapons[&"marksman"] = _build_marksman(dark, steel, polymer, glass)
	_weapons[&"revolver"] = _build_revolver(dark, brushed, walnut)


func _make_gun_root(nm: String) -> Node3D:
	var g := Node3D.new()
	g.name = nm
	g.visible = false
	add_child(g)
	return g


func _make_marker(parent: Node3D, pos: Vector3, nm: String) -> Marker3D:
	var m := Marker3D.new()
	m.name = nm
	m.position = pos
	parent.add_child(m)
	return m


func _build_carbine(dark: Material, steel: Material, wood: Material, glass: Material) -> Dictionary:
	var g := _make_gun_root("Carbine")
	_mesh(g, _box(Vector3(0.056, 0.084, 0.34)), steel, Vector3(0, 0.072, -0.10))          # receiver
	_mesh(g, _box(Vector3(0.062, 0.066, 0.29)), wood, Vector3(0, 0.064, -0.37))            # forend
	_mesh(g, _cyl(0.013, 0.30), steel, Vector3(0, 0.084, -0.66), Vector3(PI * 0.5, 0, 0))   # barrel
	_mesh(g, _box(Vector3(0.022, 0.032, 0.03)), steel, Vector3(0, 0.105, -0.56))           # gas block / sight
	_mesh(g, _cyl(0.021, 0.062), dark, Vector3(0, 0.084, -0.81), Vector3(PI * 0.5, 0, 0))   # muzzle brake
	_mesh(g, _box(Vector3(0.040, 0.11, 0.048)), dark, Vector3(0, -0.035, 0.0), Vector3(-0.30, 0, 0))
	_mesh(g, _box(Vector3(0.048, 0.095, 0.24)), wood, Vector3(0, 0.032, 0.18), Vector3(0.11, 0, 0))
	_mesh(g, _box(Vector3(0.052, 0.115, 0.028)), dark, Vector3(0, 0.012, 0.30))

	# Scope + optic glass + charging bolt.
	_mesh(g, _cyl(0.022, 0.16), dark, Vector3(0, 0.148, -0.10), Vector3(PI * 0.5, 0, 0))
	_mesh(g, _cyl(0.019, 0.008), glass, Vector3(0, 0.148, -0.181), Vector3(PI * 0.5, 0, 0))
	_mesh(g, _cyl(0.019, 0.008), glass, Vector3(0, 0.148, -0.019), Vector3(PI * 0.5, 0, 0))
	_mesh(g, _box(Vector3(0.020, 0.035, 0.09)), dark, Vector3(0, 0.122, -0.10))

	var bolt := _mesh(g, _box(Vector3(0.016, 0.018, 0.075)), steel, Vector3(0.028, 0.086, -0.09))
	var mag := Node3D.new()
	mag.position = Vector3(0, -0.035, -0.20)
	mag.rotation = Vector3(0.24, 0, 0)
	g.add_child(mag)
	_mesh(mag, _box(Vector3(0.042, 0.16, 0.066)), steel)

	return {
		"root": g,
		"muzzle": _make_marker(g, Vector3(0, 0.084, -0.85), "Muzzle"),
		"eject": _make_marker(g, Vector3(0.036, 0.092, -0.10), "Eject"),
		"mag": mag,
		"mag_rest": mag.transform,
		"slide": bolt,
		"slide_rest": bolt.position,
		"one_handed": false,
		"hand_l": Vector3(0, 0.022, -0.38),
		"mag_well": Vector3(0, -0.05, -0.20),
		"ready_pitch": -0.55,
		"kick_back": 0.048,
		"kick_pitch": 0.14,
	}


func _build_pistol(dark: Material, brushed: Material, polymer: Material) -> Dictionary:
	var g := _make_gun_root("Pistol")
	var slide := _mesh(g, _box(Vector3(0.034, 0.040, 0.205)), brushed, Vector3(0, 0.064, -0.068))
	_mesh(g, _box(Vector3(0.030, 0.022, 0.18)), polymer, Vector3(0, 0.038, -0.06))
	_mesh(g, _box(Vector3(0.032, 0.105, 0.048)), polymer, Vector3(0, -0.008, 0.0), Vector3(-0.24, 0, 0))
	_mesh(g, _box(Vector3(0.014, 0.036, 0.055)), dark, Vector3(0, 0.012, -0.055)) # trigger guard
	_mesh(g, _box(Vector3(0.008, 0.010, 0.012)), dark, Vector3(0, 0.088, -0.155)) # front sight
	_mesh(g, _box(Vector3(0.020, 0.010, 0.012)), dark, Vector3(0, 0.088, 0.02))   # rear sight

	var mag := Node3D.new()
	mag.position = Vector3(0, -0.02, 0.004)
	mag.rotation = Vector3(-0.24, 0, 0)
	g.add_child(mag)
	_mesh(mag, _box(Vector3(0.024, 0.095, 0.036)), dark)

	return {
		"root": g,
		"muzzle": _make_marker(g, Vector3(0, 0.066, -0.18), "Muzzle"),
		"eject": _make_marker(g, Vector3(0.022, 0.072, -0.05), "Eject"),
		"mag": mag,
		"mag_rest": mag.transform,
		"slide": slide,
		"slide_rest": slide.position,
		"one_handed": true,
		"hand_l": Vector3(-0.028, -0.02, 0.02),
		"mag_well": Vector3(0, -0.06, 0.01),
		"ready_pitch": -0.75,
		"kick_back": 0.032,
		"kick_pitch": 0.18,
	}


func _build_shotgun(dark: Material, steel: Material, wood: Material, brass_det: Material) -> Dictionary:
	var g := _make_gun_root("Shotgun")
	_mesh(g, _box(Vector3(0.056, 0.078, 0.25)), steel, Vector3(0, 0.064, -0.11))           # receiver
	_mesh(g, _cyl(0.016, 0.56), steel, Vector3(0, 0.088, -0.51), Vector3(PI * 0.5, 0, 0))    # barrel
	_mesh(g, _box(Vector3(0.012, 0.010, 0.54)), dark, Vector3(0, 0.106, -0.50))             # vented rib
	_mesh(g, _cyl(0.014, 0.46), steel, Vector3(0, 0.054, -0.46), Vector3(PI * 0.5, 0, 0))    # mag tube
	_mesh(g, _cyl(0.026, 0.20, 0.024), wood, Vector3(0, 0.052, -0.39), Vector3(PI * 0.5, 0, 0)) # pump forend
	_mesh(g, _box(Vector3(0.036, 0.024, 0.024)), dark, Vector3(0, 0.072, -0.66))            # barrel clamp
	_mesh(g, _box(Vector3(0.046, 0.095, 0.28)), wood, Vector3(0, 0.028, 0.14), Vector3(0.18, 0, 0))
	_mesh(g, _box(Vector3(0.050, 0.115, 0.026)), dark, Vector3(0, 0.002, 0.28))
	_mesh(g, _ball(0.006), brass_det, Vector3(0, 0.114, -0.77))                              # bead sight
	var bolt := _mesh(g, _box(Vector3(0.010, 0.022, 0.06)), steel, Vector3(0.028, 0.072, -0.11))

	return {
		"root": g,
		"muzzle": _make_marker(g, Vector3(0, 0.088, -0.80), "Muzzle"),
		"eject": _make_marker(g, Vector3(0.034, 0.074, -0.10), "Eject"),
		"mag": null,
		"mag_rest": Transform3D(),
		"slide": bolt,
		"slide_rest": bolt.position,
		"one_handed": false,
		"hand_l": Vector3(0, 0.025, -0.41),
		"mag_well": Vector3(0, 0.02, -0.12),
		"ready_pitch": -0.52,
		"kick_back": 0.068,
		"kick_pitch": 0.22,
	}


func _build_smg(dark: Material, steel: Material, polymer: Material, glass: Material) -> Dictionary:
	var g := _make_gun_root("SMG")
	_mesh(g, _box(Vector3(0.050, 0.074, 0.28)), steel, Vector3(0, 0.066, -0.10))           # receiver
	_mesh(g, _cyl(0.022, 0.18), polymer, Vector3(0, 0.066, -0.32), Vector3(PI * 0.5, 0, 0))  # shrouded barrel
	_mesh(g, _cyl(0.015, 0.09), dark, Vector3(0, 0.066, -0.44), Vector3(PI * 0.5, 0, 0))     # flash hider
	_mesh(g, _box(Vector3(0.036, 0.10, 0.044)), polymer, Vector3(0, -0.025, 0.0), Vector3(-0.22, 0, 0))
	_mesh(g, _box(Vector3(0.030, 0.072, 0.036)), polymer, Vector3(0, 0.005, -0.30))          # stub foregrip
	_mesh(g, _box(Vector3(0.022, 0.026, 0.055)), dark, Vector3(0, 0.114, -0.08))            # reflex optic
	_mesh(g, _box(Vector3(0.018, 0.018, 0.006)), glass, Vector3(0, 0.118, -0.105))
	# Folding wire stock.
	_mesh(g, _cyl(0.007, 0.19), steel, Vector3(0.018, 0.055, 0.13), Vector3(PI * 0.5, 0, 0))
	_mesh(g, _box(Vector3(0.032, 0.09, 0.018)), dark, Vector3(0, 0.032, 0.225))
	var bolt := _mesh(g, _box(Vector3(0.012, 0.016, 0.055)), steel, Vector3(0.026, 0.075, -0.09))

	var mag := Node3D.new()
	mag.position = Vector3(0, -0.07, -0.19)
	mag.rotation = Vector3(0.08, 0, 0)
	g.add_child(mag)
	_mesh(mag, _box(Vector3(0.032, 0.21, 0.042)), steel)

	return {
		"root": g,
		"muzzle": _make_marker(g, Vector3(0, 0.066, -0.50), "Muzzle"),
		"eject": _make_marker(g, Vector3(0.030, 0.078, -0.10), "Eject"),
		"mag": mag,
		"mag_rest": mag.transform,
		"slide": bolt,
		"slide_rest": bolt.position,
		"one_handed": false,
		"hand_l": Vector3(0, 0.0, -0.30),
		"mag_well": Vector3(0, -0.06, -0.19),
		"ready_pitch": -0.58,
		"kick_back": 0.028,
		"kick_pitch": 0.09,
	}


func _build_marksman(dark: Material, steel: Material, polymer: Material, glass: Material) -> Dictionary:
	var g := _make_gun_root("Marksman")
	_mesh(g, _box(Vector3(0.056, 0.080, 0.36)), steel, Vector3(0, 0.072, -0.11))           # heavy receiver
	_mesh(g, _box(Vector3(0.058, 0.058, 0.30)), polymer, Vector3(0, 0.060, -0.38))         # chassis forend
	_mesh(g, _cyl(0.016, 0.44), steel, Vector3(0, 0.084, -0.71), Vector3(PI * 0.5, 0, 0))   # long fluted barrel
	_mesh(g, _box(Vector3(0.036, 0.028, 0.065)), dark, Vector3(0, 0.084, -0.95))           # heavy muzzle brake
	_mesh(g, _box(Vector3(0.040, 0.11, 0.046)), polymer, Vector3(0, -0.032, 0.0), Vector3(-0.26, 0, 0))
	# Stock + raised cheek riser.
	_mesh(g, _box(Vector3(0.046, 0.082, 0.27)), polymer, Vector3(0, 0.038, 0.19), Vector3(0.08, 0, 0))
	_mesh(g, _box(Vector3(0.048, 0.034, 0.13)), dark, Vector3(0, 0.084, 0.18))
	_mesh(g, _box(Vector3(0.050, 0.115, 0.028)), dark, Vector3(0, 0.018, 0.33))
	# Large sniper optic.
	_mesh(g, _cyl(0.024, 0.25), dark, Vector3(0, 0.152, -0.11), Vector3(PI * 0.5, 0, 0))
	_mesh(g, _cyl(0.032, 0.065, 0.025), dark, Vector3(0, 0.152, -0.24), Vector3(PI * 0.5, 0, 0))
	_mesh(g, _cyl(0.029, 0.008), glass, Vector3(0, 0.152, -0.273), Vector3(PI * 0.5, 0, 0))
	_mesh(g, _box(Vector3(0.024, 0.038, 0.13)), dark, Vector3(0, 0.122, -0.11))
	# Folded bipod stubs.
	for sx in [-0.032, 0.032]:
		_mesh(g, _cyl(0.009, 0.16), dark, Vector3(sx, 0.026, -0.48), Vector3(PI * 0.5, 0, 0))
	var bolt := _mesh(g, _cyl(0.008, 0.045), steel, Vector3(0.042, 0.078, -0.05), Vector3(0, 0, PI * 0.5))

	var mag := Node3D.new()
	mag.position = Vector3(0, -0.015, -0.21)
	mag.rotation = Vector3(0.10, 0, 0)
	g.add_child(mag)
	_mesh(mag, _box(Vector3(0.038, 0.11, 0.075)), steel)

	return {
		"root": g,
		"muzzle": _make_marker(g, Vector3(0, 0.084, -0.99), "Muzzle"),
		"eject": _make_marker(g, Vector3(0.036, 0.090, -0.10), "Eject"),
		"mag": mag,
		"mag_rest": mag.transform,
		"slide": bolt,
		"slide_rest": bolt.position,
		"one_handed": false,
		"hand_l": Vector3(0, 0.024, -0.40),
		"mag_well": Vector3(0, -0.03, -0.21),
		"ready_pitch": -0.50,
		"kick_back": 0.062,
		"kick_pitch": 0.20,
	}


func _build_revolver(dark: Material, brushed: Material, walnut: Material) -> Dictionary:
	var g := _make_gun_root("Revolver")
	_mesh(g, _box(Vector3(0.032, 0.058, 0.13)), brushed, Vector3(0, 0.058, -0.055))        # frame
	_mesh(g, _cyl(0.024, 0.058), brushed, Vector3(0, 0.064, -0.060), Vector3(PI * 0.5, 0, 0)) # cylinder
	_mesh(g, _box(Vector3(0.022, 0.038, 0.165)), brushed, Vector3(0, 0.074, -0.195))        # rib barrel + underlug
	_mesh(g, _box(Vector3(0.008, 0.014, 0.018)), dark, Vector3(0, 0.098, -0.265))          # front ramp sight
	_mesh(g, _box(Vector3(0.032, 0.105, 0.044)), walnut, Vector3(0, -0.005, 0.018), Vector3(-0.36, 0, 0))
	_mesh(g, _box(Vector3(0.012, 0.032, 0.046)), brushed, Vector3(0, 0.012, -0.045))       # trigger guard
	var hammer := _mesh(g, _box(Vector3(0.010, 0.024, 0.016)), dark, Vector3(0, 0.088, 0.005), Vector3(0.4, 0, 0))

	return {
		"root": g,
		"muzzle": _make_marker(g, Vector3(0, 0.080, -0.285), "Muzzle"),
		"eject": _make_marker(g, Vector3(0.028, 0.068, -0.06), "Eject"),
		"mag": null,
		"mag_rest": Transform3D(),
		"slide": hammer,
		"slide_rest": hammer.position,
		"one_handed": true,
		"hand_l": Vector3(-0.028, -0.015, 0.025),
		"mag_well": Vector3(-0.03, 0.05, -0.06),
		"ready_pitch": -0.72,
		"kick_back": 0.046,
		"kick_pitch": 0.24,
	}


func _select_weapon(id: StringName) -> void:
	var target: StringName = id if _weapons.has(id) else &"carbine"
	if target == _weapon_id and muzzle != null:
		return
	if _weapons.has(_weapon_id):
		var old_w: Dictionary = _weapons[_weapon_id]
		(old_w.root as Node3D).visible = false
		if old_w.mag != null:
			(old_w.mag as Node3D).transform = old_w.mag_rest
		if old_w.slide != null:
			(old_w.slide as Node3D).position = old_w.slide_rest
	_weapon_id = target
	var nw: Dictionary = _weapons[target]
	(nw.root as Node3D).visible = true
	muzzle = nw.muzzle


func _resolve_weapon_id() -> StringName:
	if player.has_method("weapon_id"):
		var wid = player.call("weapon_id")
		if wid != null and StringName(wid) != &"":
			return StringName(wid)
	if player.combat and not player.combat.weapons.is_empty():
		var idx := clampi(_weapon, 0, player.combat.weapons.size() - 1)
		var w: WeaponData = player.combat.weapons[idx]
		if w != null and w.get("id") != null:
			var wid2 := StringName(w.get("id"))
			if wid2 != &"":
				return wid2
	var loadout = player.get("net_loadout")
	if (loadout is Array or loadout is PackedStringArray) and loadout.size() > _weapon:
		var wid3 := StringName(loadout[_weapon])
		if wid3 != &"":
			return wid3
	return &"carbine" if _weapon == 0 else &"pistol"


# --- public combat & feedback hooks ------------------------------------------------

func eject_xform() -> Transform3D:
	if _weapon_id == &"revolver":
		return Transform3D()
	if _weapons.has(_weapon_id):
		var em: Marker3D = _weapons[_weapon_id].eject
		if is_instance_valid(em) and em.is_inside_tree():
			return em.global_transform
	if muzzle and muzzle.is_inside_tree():
		return muzzle.global_transform
	return Transform3D()


func on_fired(_weapon_index: int) -> void:
	_last_fire_ms = Time.get_ticks_msec()
	_recoil_kick = 1.0
	_slide_kick = 1.0


func on_hit(dir_local: Vector3, is_head: bool) -> void:
	_last_hit_ms = Time.get_ticks_msec()
	_hit_flash = 1.0
	var raw := dir_local
	if raw.length_squared() > 1.5 and is_inside_tree():
		raw = global_basis.inverse() * (dir_local - global_position)
	var d := raw.normalized() if raw.length_squared() > 0.001 else Vector3.BACK
	var strength := 0.24 if is_head else 0.16
	# Flinch pushes upper torso / head away from hit direction (clamped for hitbox invariant).
	_flinch = Vector3(clampf(-d.z * strength, -0.10, 0.10), clampf(d.x * 0.08, -0.10, 0.10), clampf(d.x * strength * 0.6, -0.09, 0.09))
	if is_head:
		_flinch_head = Vector3(clampf(-d.z * 0.24, -0.20, 0.20), clampf(d.x * 0.14, -0.15, 0.15), 0.0)


func on_melee() -> void:
	_last_melee_ms = Time.get_ticks_msec()
	_melee_t = 0.34


func on_throw() -> void:
	_last_throw_ms = Time.get_ticks_msec()
	_throw_t = 0.45


func _on_combat_fired(w: WeaponData) -> void:
	if Time.get_ticks_msec() - _last_fire_ms > 40:
		var idx := player.combat.current if player and player.combat else _weapon
		on_fired(idx)
	if w != null and w.get("id") != null:
		_select_weapon(StringName(w.get("id")))


func _on_health_damaged(_amount: float, is_head: bool, from: Node) -> void:
	if Time.get_ticks_msec() - _last_hit_ms <= 50:
		return
	var dir_local := Vector3.BACK
	if from is Node3D and is_instance_valid(from):
		var delta_w: Vector3 = (from as Node3D).global_position - global_position
		if delta_w.length_squared() > 0.001:
			dir_local = (global_basis.inverse() * delta_w).normalized()
	on_hit(dir_local, is_head)


# --- per-frame posing --------------------------------------------------------------

func _process(delta: float) -> void:
	if player == null:
		return
	_read_state(delta)
	_update_shader_params(delta)
	_pose_body(delta)
	var bt := _rig.transform
	var hips_t := bt * _hips.transform
	var spine_t := hips_t * _spine.transform
	_pose_legs(hips_t)
	_pose_arms_and_gun(spine_t, delta)


func _read_state(delta: float) -> void:
	_breath_t += delta
	_recoil_kick = maxf(_recoil_kick - delta * 8.5, 0.0)
	_slide_kick = maxf(_slide_kick - delta * 14.0, 0.0)
	_flinch = _flinch.lerp(Vector3.ZERO, 1.0 - exp(-14.0 * delta))
	_flinch_head = _flinch_head.lerp(Vector3.ZERO, 1.0 - exp(-16.0 * delta))
	_melee_t = maxf(_melee_t - delta, 0.0)
	_throw_t = maxf(_throw_t - delta, 0.0)

	var g := player.gear()
	var w := g % 8
	var a := (g / 8) % 8
	var im := g / 64
	_interact_mode = im

	var audio := get_node_or_null("/root/Audio")
	var prev_action := _action
	var prev_weapon := _weapon

	var is_pup := player.is_puppet()
	if w != _weapon:
		_weapon = w
	var wid := _resolve_weapon_id()
	var weapon_changed := wid != _weapon_id
	_select_weapon(wid)
	if weapon_changed or (w != prev_weapon):
		if is_pup and audio and audio.has_method("play_swap"):
			audio.play_swap(global_position, _weapon_id, false)

	if a != _action:
		# Completed transitions.
		if prev_action == PlayerCombat.Action.RELOAD and a == PlayerCombat.Action.NONE \
				and not player.is_sprinting and not player.is_dead and not player.is_downed:
			if is_pup and audio and audio.has_method("play_reload_stage"):
				audio.play_reload_stage(global_position, _weapon_id, &"done")
		elif prev_action == PlayerCombat.Action.HEAL and a == PlayerCombat.Action.NONE \
				and not player.is_dead and not player.is_downed:
			if is_pup and audio and audio.has_method("play_heal"):
				audio.play_heal(global_position, &"done")

		_action = a
		_action_t = 0.0
		_reload_stage = 0

		# Entering new actions.
		if a == PlayerCombat.Action.RELOAD:
			if is_pup and audio and audio.has_method("play_reload_stage"):
				audio.play_reload_stage(global_position, _weapon_id, &"start")
		elif a == PlayerCombat.Action.SWAP:
			if is_pup and audio and audio.has_method("play_swap"):
				audio.play_swap(global_position, _weapon_id, true)
		elif a == PlayerCombat.Action.HEAL:
			if is_pup and audio and audio.has_method("play_heal"):
				audio.play_heal(global_position, &"start")
		elif a == PlayerCombat.Action.THROW and Time.get_ticks_msec() - _last_throw_ms > 150:
			on_throw()
		elif a == PlayerCombat.Action.MELEE and Time.get_ticks_msec() - _last_melee_ms > 150:
			on_melee()

	_action_t += delta
	if _action == PlayerCombat.Action.RELOAD and audio and audio.has_method("play_reload_stage"):
		var reload_dur := _current_reload_time()
		var rt := fposmod(_action_t, reload_dur) / reload_dur
		if _reload_stage == 0 and rt >= 0.25:
			_reload_stage = 1
			audio.play_reload_stage(global_position, _weapon_id, &"mag_out")
		elif _reload_stage == 1 and rt >= 0.68:
			_reload_stage = 2
			audio.play_reload_stage(global_position, _weapon_id, &"mag_in")

	var k := 1.0 - exp(-10.0 * delta)
	var aiming := player.is_aiming and not player.is_downed and not player.is_dead
	_aim = lerpf(_aim, 1.0 if aiming else 0.0, 1.0 - exp(-14.0 * delta))
	_sprint = lerpf(_sprint, 1.0 if player.is_sprinting and not aiming else 0.0, k)
	_swap_lower = lerpf(_swap_lower, 1.0 if _action == PlayerCombat.Action.SWAP else 0.0, 1.0 - exp(-16.0 * delta))
	_down_t = _down_t + delta if player.is_downed else 0.0

	if player.is_downed:
		_drip_t -= delta
		if _drip_t <= 0.0:
			_drip_t = 2.4
			var fx := get_node_or_null("/root/Fx")
			if fx and fx.has_method("blood_drip"):
				fx.blood_drip(global_position + Vector3(0, 0.28, 0))
	else:
		_drip_t = 0.4


func _current_reload_time() -> float:
	if player.combat and not player.combat.weapons.is_empty():
		var idx := clampi(_weapon, 0, player.combat.weapons.size() - 1)
		return maxf(player.combat.weapons[idx].reload_time, 0.5)
	return 1.6


func _update_shader_params(delta: float) -> void:
	var prev_flash := _hit_flash
	if _hit_flash > 0.0:
		_hit_flash = maxf(_hit_flash - delta * 6.5, 0.0)
	if prev_flash > 0.0 or _hit_flash > 0.0:
		for mi in _body_meshes:
			mi.set_instance_shader_parameter("hit_flash", _hit_flash)

	var y := global_position.y
	if absf(y - _last_base_y) > 0.04:
		_last_base_y = y
		for mi in _body_meshes:
			mi.set_instance_shader_parameter("base_y", y)


func _pose_body(delta: float) -> void:
	var key := "stand"
	if player.is_dead:
		key = "dead"
	elif player.is_downed:
		key = "down"
	elif player.stance == Player.Stance.CROUCH:
		key = "crouch_aim" if player.is_aiming else "crouch"
	var p: Array = POSES[key]
	var k := 1.0 - exp(-(5.0 if key == "dead" else 10.0) * delta)
	_hip_h = lerpf(_hip_h, p[0], k)
	var back: float = p[1]
	if key == "stand":
		back += 0.09 * _sprint
	_hip_back = lerpf(_hip_back, back, k)
	var lean: float = p[2]
	if key == "stand":
		lean += 0.18 * _sprint
		if _aim > 0.01:
			lean += 0.06 * _aim
	_lean = lerpf(_lean, lean, k)
	_roll = lerpf(_roll, 1.0 if key == "dead" else 0.0, k)

	var v := player.velocity
	v.y = 0.0
	var local_v := global_basis.inverse() * v
	var speed := local_v.length()
	if speed > 0.15:
		var md := _move_dir.lerp(local_v / speed, 1.0 - exp(-10.0 * delta))
		if md.length_squared() > 0.0001:
			_move_dir = md.normalized()
	var stride_len := lerpf(0.75, 1.3, _sprint)
	if player.stance == Player.Stance.CROUCH or player.is_downed:
		stride_len = 0.5
	var d_phase := speed * delta / stride_len * PI
	_phase = fmod(_phase + d_phase, TAU)
	_stride = lerpf(_stride, clampf(speed / 3.0, 0.0, 1.0), 1.0 - exp(-8.0 * delta))
	if player.is_dead:
		_stride = 0.0

	# Footstep triggers on stride half-cycle crossings.
	var grounded := player.is_on_floor() if not player.is_puppet() else absf(player.velocity.y) < 1.5
	if speed > 0.45 and grounded and not player.is_dead and not player.is_downed:
		_step_phase += d_phase
		if _step_phase >= PI:
			_step_phase = fmod(_step_phase, PI)
			_trigger_footstep()
	else:
		_step_phase = 0.0

	# Subtle breathing + walk bob.
	var breath := sin(_breath_t * 2.1) * (0.005 if _aim > 0.5 else 0.009) * (1.0 - _roll)
	var bob := absf(sin(_phase)) * 0.035 * _stride
	var melee_twist := sin(clampf(_melee_t / 0.34, 0.0, 1.0) * PI) * 0.32 if _melee_t > 0.0 else 0.0
	_rig.position = Vector3.ZERO
	_rig.rotation = Vector3.ZERO
	_hips.position = Vector3(0, _hip_h + bob - 0.02 * _stride + breath * 0.4, _hip_back)
	_hips.rotation = Vector3(0, sin(_phase) * 0.08 * _stride, 0)
	_spine.rotation = Vector3(
		-_lean + breath * 1.4 + _flinch.x,
		-sin(_phase) * 0.1 * _stride * (1.0 - _aim) + _flinch.y + melee_twist,
		_flinch.z
	)
	if _roll > 0.001:
		_spine.rotation = Vector3(lerpf(-_lean, 1.5, _roll), 0, 0.15 * _roll)
		_hips.rotation.z = 0.08 * _roll
	var look_pitch := player.look_pitch
	if player.is_downed:
		look_pitch = clampf(look_pitch + 0.9, -0.2, 0.9)
	_head.rotation = Vector3(
		clampf(look_pitch + _lean * 0.85, -0.6, 0.9) * (1.0 - _roll) + _flinch_head.x,
		_flinch_head.y,
		0.0
	)


func _trigger_footstep() -> void:
	_step_left = not _step_left
	var side_x := -0.12 if _step_left else 0.12
	var step_pos := global_position + global_basis * Vector3(side_x, 0.02, 0.0)
	var surface := &"concrete"
	var world3d := get_world_3d()
	if world3d:
		var q := PhysicsRayQueryParameters3D.create(
			global_position + Vector3(0, 0.25, 0),
			global_position + Vector3(0, -0.45, 0),
			Hitbox.LAYER_WORLD
		)
		var hit := world3d.direct_space_state.intersect_ray(q)
		if hit.has("collider") and hit.collider != null and hit.collider.has_method("get_meta"):
			surface = StringName(hit.collider.get_meta("surface", &"concrete"))
	var audio := get_node_or_null("/root/Audio")
	if audio and audio.has_method("play_footstep"):
		audio.play_footstep(step_pos, surface, player.is_sprinting, player.stance == Player.Stance.CROUCH, player.is_downed)
	var fx := get_node_or_null("/root/Fx")
	if fx and fx.has_method("footstep_dust"):
		fx.footstep_dust(step_pos, surface, player.is_sprinting)


func _ik(a: Vector3, target: Vector3, l1: float, l2: float, pole: Vector3) -> Vector3:
	var to := target - a
	var d := clampf(to.length(), 0.01, l1 + l2 - 0.001)
	var dir := to.normalized()
	var cos_a := clampf((l1 * l1 + d * d - l2 * l2) / (2.0 * l1 * d), -1.0, 1.0)
	var side := pole - dir * pole.dot(dir)
	if side.length_squared() < 0.0001:
		side = Vector3.UP.cross(dir) if absf(dir.y) < 0.9 else Vector3.RIGHT
	side = side.normalized()
	return a + dir * cos_a * l1 + side * sqrt(1.0 - cos_a * cos_a) * l1


func _place(part: Node3D, from: Vector3, to: Vector3, roll_hint := Vector3.FORWARD) -> void:
	var y := to - from
	var length := y.length()
	if length < 0.001:
		return
	y /= length
	var x := roll_hint.cross(y)
	if x.length_squared() < 0.0001:
		x = Vector3.RIGHT
	x = x.normalized()
	var z := x.cross(y).normalized()
	part.transform = Transform3D(Basis(x, y, z), (from + to) * 0.5)


func _pose_legs(hips_t: Transform3D) -> void:
	var crouched := player.stance == Player.Stance.CROUCH and not player.is_downed and not player.is_dead
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var s := "L" if i == 0 else "R"
		var hip := hips_t * Vector3(side * HIP_WIDTH, -0.06, 0)
		var swing := sin(_phase + (0.0 if i == 0 else PI))
		var lift := maxf(0.0, cos(_phase + (0.0 if i == 0 else PI)))
		var reach := lerpf(0.22, 0.42, _sprint) * _stride
		var foot := Vector3(side * (HIP_WIDTH + 0.02), 0.06, 0.0)
		foot += _move_dir * swing * reach
		foot.y += lift * lerpf(0.08, 0.16, _sprint) * _stride
		var knee_pole := Vector3(0, 0, -1)
		if crouched:
			foot = Vector3(side * 0.15, 0.06, -0.3 if i == 1 else 0.38) + _move_dir * swing * reach * 0.6
			foot.y += lift * 0.06 * _stride
			foot.z += _hip_back
		if player.is_downed:
			foot = Vector3(side * 0.16, 0.08, _hip_back + 0.55) + Vector3(0, 0, swing * 0.1 * _stride)
			knee_pole = Vector3(0, -1, -0.3)
		if _roll > 0.01:
			var dead_foot := Vector3(side * 0.2 + 0.05, 0.08, -0.95 if i == 0 else -0.85)
			foot = foot.lerp(dead_foot, _roll)
			knee_pole = knee_pole.lerp(Vector3(0, 1, 0), _roll)
		var knee := _ik(hip, foot, THIGH, SHIN, knee_pole)
		_place(_parts["thigh" + s], hip, knee)
		_place(_parts["shin" + s], knee, foot)
		var kp: MeshInstance3D = _parts["knee" + s]
		kp.transform = Transform3D(_parts["shin" + s].transform.basis, knee + (_parts["shin" + s].transform.basis.z * -0.056))
		var toe := Vector3(_move_dir.x * 0.3, 0, -1).normalized() if not player.is_downed else Vector3(0, -1, 0.2).normalized()
		if _roll > 0.01:
			toe = toe.lerp(Vector3(0, 1, 0.3).normalized(), _roll).normalized()
		var boot: Node3D = _parts["boot" + s]
		var bx := Vector3.UP.cross(-toe)
		if bx.length_squared() < 0.001:
			bx = Vector3.RIGHT
		bx = bx.normalized()
		var by := (-toe).cross(bx).normalized()
		boot.transform = Transform3D(Basis(bx, by, -toe), foot + toe * 0.04 + Vector3(0, -0.015, 0))


func _pose_arms_and_gun(spine_t: Transform3D, delta: float) -> void:
	var wd: Dictionary = _weapons[_weapon_id]
	var gun: Node3D = wd.root
	var one_handed: bool = wd.one_handed
	muzzle = wd.muzzle

	var shoulder_l := spine_t * Vector3(-SHOULDER_WIDTH, 0.47, 0)
	var shoulder_r := spine_t * Vector3(SHOULDER_WIDTH, 0.47, 0)
	var chest := spine_t * Vector3(0, 0.35, 0)

	var want_pitch := player.look_pitch
	var ready_pitch: float = wd.ready_pitch
	var pitch := lerpf(ready_pitch, want_pitch, _aim)
	if _sprint > 0.01:
		pitch = lerpf(pitch, -0.35, _sprint)
	_gun_pitch = lerp_angle(_gun_pitch, pitch, 1.0 - exp(-20.0 * delta))

	var recoil_pitch: float = _recoil_kick * wd.kick_pitch
	var gun_basis := Basis(Vector3.RIGHT, _gun_pitch + recoil_pitch)
	var grip: Vector3
	if not one_handed:
		var shoulder_pos := Vector3(0.14, chest.y + 0.1, chest.z - 0.12)
		var ready_pos := Vector3(0.12, chest.y - 0.12, chest.z - 0.3)
		grip = ready_pos.lerp(shoulder_pos, _aim)
		if _sprint > 0.01:
			grip = grip.lerp(Vector3(0.14, chest.y - 0.08, chest.z - 0.22), _sprint)
			gun_basis = gun_basis.slerp(Basis(Vector3.UP, 0.7) * Basis(Vector3.RIGHT, -0.35), _sprint)
	else:
		var out := Vector3(0.05, chest.y + 0.06, chest.z - 0.5)
		var low := Vector3(0.1, chest.y - 0.18, chest.z - 0.32)
		grip = low.lerp(out, _aim)

	grip += gun_basis * Vector3(0, 0, _recoil_kick * wd.kick_back)
	grip += Vector3(0.06, -0.25, 0.1) * _swap_lower
	gun_basis = gun_basis.slerp(Basis(Vector3.RIGHT, -1.1), _swap_lower * 0.8)

	var healing := _action == PlayerCombat.Action.HEAL
	var reloading := _action == PlayerCombat.Action.RELOAD
	if healing or _interact_mode > 0:
		grip = grip.lerp(Vector3(0.20, chest.y - 0.30, chest.z - 0.16), 0.85)
		gun_basis = gun_basis.slerp(Basis(Vector3.RIGHT, -1.2), 0.85)
	if reloading:
		gun_basis = gun_basis.slerp(Basis(Vector3.RIGHT, -0.22) * Basis(Vector3.FORWARD, 0.45), 0.72)
		grip = grip.lerp(Vector3(0.1, chest.y - 0.05, chest.z - 0.3), 0.6)

	if _melee_t > 0.0:
		var mt := sin(clampf(_melee_t / 0.34, 0.0, 1.0) * PI)
		grip += Vector3(-0.08, 0.04, -0.28) * mt
		gun_basis = gun_basis.slerp(Basis(Vector3.UP, 0.85) * Basis(Vector3.RIGHT, 0.12), mt * 0.85)

	gun_basis = gun_basis.orthonormalized()
	gun.transform = Transform3D(gun_basis, grip)

	# Reciprocate bolt/slide on firing kick.
	if wd.slide != null:
		var sl: Node3D = wd.slide
		var rest: Vector3 = wd.slide_rest
		sl.position = rest + Vector3(0, 0, _slide_kick * 0.036)

	var hand_r := grip + gun_basis * Vector3(0, -0.02, 0.0)
	var hand_l := grip + gun_basis * (wd.hand_l as Vector3)

	# Detachable magazine tracking left hand during RELOAD.
	var mag_node: Node3D = wd.mag
	if reloading and not player.is_downed and not player.is_dead:
		var reload_dur := _current_reload_time()
		var t := fposmod(_action_t, reload_dur) / reload_dur
		var belt := spine_t * Vector3(-0.14, 0.10, -0.18)
		var mag_well := grip + gun_basis * (wd.mag_well as Vector3)
		var w := sin(clampf(t, 0.0, 1.0) * PI)
		hand_l = mag_well.lerp(belt, w)
		if mag_node != null:
			if t >= 0.18 and t <= 0.80:
				var hand_basis := gun_basis * Basis(Vector3.RIGHT, 0.25)
				mag_node.transform = gun.transform.inverse() * Transform3D(hand_basis, hand_l + Vector3(0, -0.04, 0))
			else:
				mag_node.transform = wd.mag_rest
	elif mag_node != null:
		mag_node.transform = wd.mag_rest

	# Visible medkit pouch held between hands during HEAL.
	_medkit.visible = healing and not player.is_downed and not player.is_dead
	if healing:
		var t2 := _action_t * 5.0
		hand_l = chest + Vector3(-0.08 + sin(t2) * 0.03, -0.04, -0.28)
		hand_r = chest + Vector3(0.08 - sin(t2) * 0.03, -0.06, -0.28)
		_medkit.transform = Transform3D(spine_t.basis, (hand_l + hand_r) * 0.5 + spine_t.basis * Vector3(0, 0.01, -0.02))
	elif _interact_mode > 0 and not player.is_downed and not player.is_dead:
		var reach_t := _action_t * 4.5
		hand_l = chest + Vector3(-0.10, -0.12 + sin(reach_t) * 0.03, -0.34)
		hand_r = chest + Vector3(0.10, -0.12 - sin(reach_t) * 0.03, -0.34)

	# Overhand grenade throw arc on left arm.
	if _throw_t > 0.0 and not player.is_downed and not player.is_dead:
		var p_throw := 1.0 - (_throw_t / 0.45)
		var windup := spine_t * Vector3(-0.26, 0.58, 0.14)
		var release := spine_t * Vector3(-0.16, 0.52, -0.44)
		if p_throw < 0.40:
			hand_l = hand_l.lerp(windup, p_throw / 0.40)
		elif p_throw < 0.72:
			hand_l = windup.lerp(release, (p_throw - 0.40) / 0.32)
		else:
			hand_l = release.lerp(hand_l, (p_throw - 0.72) / 0.28)

	if player.is_downed:
		var reach := sin(_phase) * 0.15 * _stride
		hand_l = Vector3(-0.22, 0.06, -0.35 + reach)
		hand_r = spine_t * Vector3(0.18, 0.15, -0.15)
		gun.transform = Transform3D(Basis(Vector3.RIGHT, -1.2) * Basis(Vector3.UP, 0.3), hand_r)

	if _roll > 0.01:
		hand_l = hand_l.lerp(spine_t * Vector3(-0.45, 0.35, 0.05), _roll)
		hand_r = hand_r.lerp(spine_t * Vector3(0.5, 0.3, 0.1), _roll)
		gun.transform = gun.transform.orthonormalized().interpolate_with(
			Transform3D(Basis(Vector3.RIGHT, PI * 0.5) * Basis(Vector3.UP, 1.2), spine_t * Vector3(0.65, 0.05, 0.25)),
			_roll
		)

	for i in 2:
		var s := "L" if i == 0 else "R"
		var sh := shoulder_l if i == 0 else shoulder_r
		var hand := hand_l if i == 0 else hand_r
		var side := -1.0 if i == 0 else 1.0
		var pole := Vector3(side * 0.8, -1.0, 0.4)
		var elbow := _ik(sh, hand, UPPER_ARM, FOREARM, pole)
		_place(_parts["upper" + s], sh, elbow)
		_place(_parts["fore" + s], elbow, hand)
		var hm: Node3D = _parts["hand" + s]
		var fore_dir := (hand - elbow).normalized()
		hm.transform = Transform3D(_parts["fore" + s].transform.basis, hand + fore_dir * 0.015)
		var pad: MeshInstance3D = _parts["pad" + s]
		pad.transform = Transform3D(spine_t.basis.scaled_local(Vector3(0.88, 0.78, 0.90)), sh + spine_t.basis * Vector3(-side * 0.008, -0.004, 0))
		var eb: MeshInstance3D = _parts["elbow" + s]
		eb.transform = Transform3D(_parts["fore" + s].transform.basis, elbow + (_parts["fore" + s].transform.basis.z * 0.036))
		var band: MeshInstance3D = _parts["band" + s]
		band.transform = Transform3D(_parts["upper" + s].transform.basis, sh.lerp(elbow, 0.42))


## Centre of the head, in world space (tests check it sits in the head hit area).
func head_center() -> Vector3:
	return _head.global_transform * Vector3(0, NECK, 0)
