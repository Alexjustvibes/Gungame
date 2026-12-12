class_name Soldier
extends Node3D
## The look of a player: a soldier built from simple shapes, posed in code
## every rendered frame. Purely visual: hit areas live on the Player and stay
## put; poses are made so the head always sits inside the head hit area.
##
## Faces -Z (same as the Player's Body node). Everything below the Rig is in
## metres, standing height ~1.8.
##
## Reads only state that every computer already has (position/velocity, look,
## stance, aim, sprint, downed/dead, and the small `net_gear` value for
## weapon + reload/heal), so remote players animate the same as local ones.

# Body measurements.
const THIGH := 0.45
const SHIN := 0.45
const UPPER_ARM := 0.29
const FOREARM := 0.28
const SPINE := 0.5         ## hips to the base of the neck
const NECK := 0.1           ## base of the neck to the centre of the head
const HIP_WIDTH := 0.1
const SHOULDER_WIDTH := 0.2

## One pose = hip height, hip shift back (+z), spine lean forward (radians).
## Head-centre heights match the Player's head hit area for each stance.
const POSES := {
	"stand": [1.0, 0.0, 0.03],
	"crouch": [0.56, 0.26, 0.62],
	"crouch_aim": [0.72, 0.14, 0.3],
	"down": [0.36, 0.45, 1.3],
	"dead": [0.14, 0.0, 1.57],
}

const TEAM_JACKET := [Color(0.27, 0.32, 0.37), Color(0.4, 0.22, 0.14)]
const TEAM_BAND := [Color(0.5, 0.75, 0.95), Color(0.95, 0.45, 0.15)]

static var _mats := {}

var player: Player
var muzzle: Marker3D

var _rig: Node3D
var _hips: Node3D
var _spine: Node3D
var _head: Node3D
var _parts := {}            ## name -> MeshInstance3D for limbs placed each frame
var _carbine: Node3D
var _pistol: Node3D
var _carbine_muzzle: Marker3D
var _pistol_muzzle: Marker3D
var _jacket: Array[MeshInstance3D] = []
var _band: Array[MeshInstance3D] = []

# Smoothed animation state.
var _hip_h := 1.0
var _hip_back := 0.0
var _lean := 0.0
var _roll := 0.0            ## dead: lying on the back
var _phase := 0.0           ## walk cycle
var _stride := 0.0          ## 0..1 how much the legs swing
var _move_dir := Vector3.FORWARD  ## body-local walking direction
var _aim := 0.0             ## 0 = low ready, 1 = shouldered
var _sprint := 0.0
var _gun_pitch := 0.0
var _action := 0
var _action_t := 0.0
var _weapon := 0
var _swap_lower := 0.0
var _down_t := 0.0


func setup(p: Player) -> void:
	player = p
	_build()
	set_team(-1)


# --- materials ---------------------------------------------------------------------

static func _mat(key: String, color: Color, rough := 0.85, metal := 0.0) -> StandardMaterial3D:
	if not _mats.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = color
		m.roughness = rough
		m.metallic = metal
		_mats[key] = m
	return _mats[key]


func set_team(t: int) -> void:
	var jacket: Color = TEAM_JACKET[t] if t >= 0 and t < 2 else Color(0.34, 0.36, 0.3)
	var band: Color = TEAM_BAND[t] if t >= 0 and t < 2 else Color(0.6, 0.6, 0.55)
	var jm := _mat("jacket%d" % t, jacket, 0.92)
	var bm := _mat("band%d" % t, band, 0.7)
	for m in _jacket:
		m.material_override = jm
	for m in _band:
		m.material_override = bm


# --- building ----------------------------------------------------------------------

func _mesh(parent: Node3D, mesh: Mesh, mat: Material, pos := Vector3.ZERO, rot := Vector3.ZERO, nm := "") -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	if nm != "":
		mi.name = nm
	parent.add_child(mi)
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


func _build() -> void:
	var skin := _mat("skin", Color(0.62, 0.47, 0.38), 0.8)
	var pants := _mat("pants", Color(0.25, 0.25, 0.22), 0.95)
	var vest := _mat("vest", Color(0.2, 0.21, 0.18), 0.9)
	var gear := _mat("gear", Color(0.24, 0.23, 0.17), 0.95)
	var boots := _mat("boots", Color(0.12, 0.1, 0.09), 0.8)
	var helmet := _mat("helmet", Color(0.26, 0.28, 0.22), 0.75)
	var gloves := _mat("gloves", Color(0.14, 0.13, 0.12), 0.85)
	var dark := _mat("dark", Color(0.07, 0.07, 0.07), 0.55)

	_rig = Node3D.new()
	_rig.name = "Rig"
	add_child(_rig)
	_hips = Node3D.new()
	_hips.name = "Hips"
	_rig.add_child(_hips)
	_mesh(_hips, _box(Vector3(0.34, 0.2, 0.22)), pants, Vector3(0, -0.02, 0))
	_mesh(_hips, _box(Vector3(0.38, 0.06, 0.25)), gear, Vector3(0, 0.07, 0))   # belt
	_mesh(_hips, _box(Vector3(0.1, 0.14, 0.08)), gear, Vector3(-0.2, -0.02, 0.0))  # hip pouch

	# Legs are placed every frame between hip, knee and ankle points.
	for side in ["L", "R"]:
		_parts["thigh" + side] = _mesh(self, _cap(0.085, THIGH + 0.08), pants)
		_parts["shin" + side] = _mesh(self, _cap(0.07, SHIN + 0.06), pants)
		_parts["knee" + side] = _mesh(self, _box(Vector3(0.12, 0.1, 0.06)), gear)
		_parts["boot" + side] = _mesh(self, _box(Vector3(0.12, 0.1, 0.27)), boots)

	_spine = Node3D.new()
	_spine.name = "Spine"
	_hips.add_child(_spine)
	var torso := _mesh(_spine, _box(Vector3(0.42, 0.5, 0.23)), null, Vector3(0, 0.27, 0))
	_jacket.append(torso)
	_mesh(_spine, _box(Vector3(0.44, 0.34, 0.29)), vest, Vector3(0, 0.29, -0.005))
	_mesh(_spine, _box(Vector3(0.11, 0.12, 0.06)), gear, Vector3(-0.11, 0.18, -0.165))  # mag pouches
	_mesh(_spine, _box(Vector3(0.11, 0.12, 0.06)), gear, Vector3(0.0, 0.18, -0.165))
	_mesh(_spine, _box(Vector3(0.09, 0.1, 0.05)), gear, Vector3(0.12, 0.19, -0.165))
	_mesh(_spine, _box(Vector3(0.3, 0.34, 0.15)), gear, Vector3(0, 0.28, 0.2))           # backpack
	_mesh(_spine, _cyl(0.06, 0.32), vest, Vector3(0, 0.49, 0.2), Vector3(0, 0, PI / 2))  # bedroll
	_mesh(_spine, _cyl(0.06, 0.3), vest, Vector3(0, 0.07, 0.24), Vector3(0, 0, PI / 2))
	_mesh(_spine, _cyl(0.075, 0.09), _mat("scarf", Color(0.36, 0.33, 0.26), 0.95), Vector3(0, SPINE + 0.02, 0))

	_head = Node3D.new()
	_head.name = "Head"
	_head.position = Vector3(0, SPINE, 0)
	_spine.add_child(_head)
	_mesh(_head, _ball(0.105), skin, Vector3(0, NECK, -0.005))
	var hm := _mesh(_head, _ball(0.135), helmet, Vector3(0, NECK + 0.045, 0.005))
	hm.scale = Vector3(1.0, 0.72, 1.06)
	_mesh(_head, _cyl(0.14, 0.02, 0.145), helmet, Vector3(0, NECK + 0.02, 0.005))       # rim
	_mesh(_head, _box(Vector3(0.17, 0.035, 0.04)), dark, Vector3(0, NECK + 0.065, -0.115))  # goggles
	_mesh(_head, _box(Vector3(0.17, 0.06, 0.06)), _mat("scarf", Color.WHITE), Vector3(0, NECK - 0.07, -0.07))

	for side in ["L", "R"]:
		_parts["upper" + side] = _mesh(self, _cap(0.068, UPPER_ARM + 0.06), null)
		_jacket.append(_parts["upper" + side])
		_parts["fore" + side] = _mesh(self, _cap(0.058, FOREARM + 0.04), null)
		_jacket.append(_parts["fore" + side])
		_parts["hand" + side] = _mesh(self, _box(Vector3(0.075, 0.1, 0.09)), gloves)
		_parts["pad" + side] = _mesh(self, _box(Vector3(0.15, 0.08, 0.15)), vest)
	_parts["bandL"] = _mesh(self, _cyl(0.074, 0.06), null)
	_band.append(_parts["bandL"])

	_carbine = _build_carbine(dark, gear)
	_pistol = _build_pistol(dark)
	muzzle = _carbine_muzzle


func _build_carbine(dark: Material, wood: Material) -> Node3D:
	var g := Node3D.new()
	g.name = "Carbine"
	add_child(g)
	# Origin = the grip, where the right hand holds it. Barrel points -Z.
	var metal := _mat("metal", Color(0.16, 0.16, 0.15), 0.45, 0.6)
	_mesh(g, _box(Vector3(0.06, 0.09, 0.36)), metal, Vector3(0, 0.07, -0.1))        # receiver
	_mesh(g, _box(Vector3(0.065, 0.07, 0.3)), wood, Vector3(0, 0.06, -0.38))         # handguard
	_mesh(g, _cyl(0.014, 0.28), metal, Vector3(0, 0.08, -0.66), Vector3(PI / 2, 0, 0))  # barrel
	_mesh(g, _cyl(0.022, 0.06), dark, Vector3(0, 0.08, -0.8), Vector3(PI / 2, 0, 0))   # muzzle brake
	_mesh(g, _box(Vector3(0.045, 0.18, 0.07)), metal, Vector3(0, -0.04, -0.2), Vector3(0.25, 0, 0))  # magazine
	_mesh(g, _box(Vector3(0.04, 0.11, 0.05)), dark, Vector3(0, -0.04, 0.0), Vector3(-0.3, 0, 0))     # grip
	_mesh(g, _box(Vector3(0.05, 0.1, 0.24)), wood, Vector3(0, 0.03, 0.18), Vector3(0.12, 0, 0))     # stock
	_mesh(g, _box(Vector3(0.055, 0.12, 0.03)), dark, Vector3(0, 0.01, 0.3))                         # butt pad
	_mesh(g, _cyl(0.024, 0.16), dark, Vector3(0, 0.15, -0.1), Vector3(PI / 2, 0, 0))   # scope
	_mesh(g, _box(Vector3(0.02, 0.04, 0.04)), dark, Vector3(0, 0.12, -0.1))
	_carbine_muzzle = Marker3D.new()
	_carbine_muzzle.position = Vector3(0, 0.08, -0.84)
	g.add_child(_carbine_muzzle)
	return g


func _build_pistol(dark: Material) -> Node3D:
	var g := Node3D.new()
	g.name = "Pistol"
	add_child(g)
	var metal := _mat("metal", Color.WHITE)
	_mesh(g, _box(Vector3(0.035, 0.045, 0.19)), metal, Vector3(0, 0.06, -0.06))   # slide
	_mesh(g, _box(Vector3(0.032, 0.11, 0.05)), dark, Vector3(0, 0.0, 0.0), Vector3(-0.25, 0, 0))  # grip
	_pistol_muzzle = Marker3D.new()
	_pistol_muzzle.position = Vector3(0, 0.065, -0.16)
	g.add_child(_pistol_muzzle)
	return g


# --- per-frame posing --------------------------------------------------------------

func _process(delta: float) -> void:
	if player == null:
		return
	_read_state(delta)
	_pose_body(delta)
	var bt := _rig.transform
	var hips_t := bt * _hips.transform
	var spine_t := hips_t * _spine.transform
	_pose_legs(hips_t)
	_pose_arms_and_gun(spine_t, delta)


func _read_state(delta: float) -> void:
	var gear := player.gear()
	var w := gear % 8
	var a := gear / 8
	if a != _action:
		_action = a
		_action_t = 0.0
	_action_t += delta
	if w != _weapon:
		_weapon = w
	var k := 1.0 - exp(-10.0 * delta)
	var aiming := player.is_aiming and not player.is_downed and not player.is_dead
	_aim = lerpf(_aim, 1.0 if aiming else 0.0, 1.0 - exp(-14.0 * delta))
	_sprint = lerpf(_sprint, 1.0 if player.is_sprinting and not aiming else 0.0, k)
	_swap_lower = lerpf(_swap_lower, 1.0 if _action == PlayerCombat.Action.SWAP else 0.0, 1.0 - exp(-16.0 * delta))
	_down_t = _down_t + delta if player.is_downed else 0.0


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
		back += 0.09 * _sprint  # lean into the run, hips stay under the head
	_hip_back = lerpf(_hip_back, back, k)
	var lean: float = p[2]
	if key == "stand":
		lean += 0.18 * _sprint
		if _aim > 0.01:
			lean += 0.06 * _aim
	_lean = lerpf(_lean, lean, k)
	_roll = lerpf(_roll, 1.0 if key == "dead" else 0.0, k)

	# Walking: the legs swing with real ground speed, in the direction of travel.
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
	_phase = fmod(_phase + speed * delta / stride_len * PI, TAU)
	_stride = lerpf(_stride, clampf(speed / 3.0, 0.0, 1.0), 1.0 - exp(-8.0 * delta))
	if player.is_dead:
		_stride = 0.0

	# Bob with each step.
	var bob := absf(sin(_phase)) * 0.035 * _stride
	_rig.position = Vector3(0, 0, 0)
	_rig.rotation = Vector3(0, 0, 0)
	_hips.position = Vector3(0, _hip_h + bob - 0.02 * _stride, _hip_back)
	_hips.rotation = Vector3(0, sin(_phase) * 0.08 * _stride, 0)
	_spine.rotation = Vector3(-_lean, -sin(_phase) * 0.1 * _stride * (1.0 - _aim), 0)
	if _roll > 0.001:
		# Dead: fall onto the back, a little twisted.
		_spine.rotation = Vector3(lerpf(-_lean, 1.5, _roll), 0, 0.15 * _roll)
		_hips.rotation.z = 0.08 * _roll
	# The head keeps looking where the player looks.
	var look_pitch := player.look_pitch
	if player.is_downed:
		look_pitch = clampf(look_pitch + 0.9, -0.2, 0.9)
	_head.rotation = Vector3(clampf(look_pitch + _lean * 0.85, -0.6, 0.9) * (1.0 - _roll), 0, 0)


func _ik(a: Vector3, target: Vector3, l1: float, l2: float, pole: Vector3) -> Vector3:
	## Two-bone reach from a toward target: returns the middle joint (knee/elbow).
	var to := target - a
	var d := clampf(to.length(), 0.01, l1 + l2 - 0.001)
	var dir := to.normalized()
	var cos_a := clampf((l1 * l1 + d * d - l2 * l2) / (2.0 * l1 * d), -1.0, 1.0)
	var side := pole - dir * pole.dot(dir)
	if side.length_squared() < 0.0001:
		side = Vector3.UP.cross(dir) if absf(dir.y) < 0.9 else Vector3.RIGHT
	side = side.normalized()
	return a + dir * cos_a * l1 + side * sqrt(1.0 - cos_a * cos_a) * l1


func _place(part: MeshInstance3D, from: Vector3, to: Vector3, roll_hint := Vector3.FORWARD) -> void:
	## Stretch a limb mesh (built along +Y) from one point to another.
	var y := to - from
	var len := y.length()
	if len < 0.001:
		return
	y /= len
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
			# One knee down, one foot planted: a low, steady crouch.
			foot = Vector3(side * 0.15, 0.06, -0.3 if i == 1 else 0.38) + _move_dir * swing * reach * 0.6
			foot.y += lift * 0.06 * _stride
			foot.z += _hip_back
		if player.is_downed:
			# On hands and knees: shins flat on the ground behind.
			foot = Vector3(side * 0.16, 0.08, _hip_back + 0.55) + Vector3(0, 0, swing * 0.1 * _stride)
			knee_pole = Vector3(0, -1, -0.3)
		if _roll > 0.01:
			# Dead: legs stretched out along the ground.
			var dead_foot := Vector3(side * 0.2 + 0.05, 0.08, -0.95 if i == 0 else -0.85)
			foot = foot.lerp(dead_foot, _roll)
			knee_pole = knee_pole.lerp(Vector3(0, 1, 0), _roll)
		var knee := _ik(hip, foot, THIGH, SHIN, knee_pole)
		_place(_parts["thigh" + s], hip, knee)
		_place(_parts["shin" + s], knee, foot)
		var kp: MeshInstance3D = _parts["knee" + s]
		kp.transform = Transform3D(_parts["shin" + s].transform.basis, knee + (_parts["shin" + s].transform.basis.z * -0.07))
		var toe := Vector3(_move_dir.x * 0.3, 0, -1).normalized() if not player.is_downed else Vector3(0, -1, 0.2).normalized()
		if _roll > 0.01:
			toe = toe.lerp(Vector3(0, 1, 0.3).normalized(), _roll).normalized()
		var boot: MeshInstance3D = _parts["boot" + s]
		var bx := Vector3.UP.cross(-toe)
		if bx.length_squared() < 0.001:
			bx = Vector3.RIGHT
		bx = bx.normalized()
		var by := (-toe).cross(bx).normalized()
		boot.transform = Transform3D(Basis(bx, by, -toe), foot + toe * 0.06 + Vector3(0, -0.01, 0))


func _pose_arms_and_gun(spine_t: Transform3D, delta: float) -> void:
	var carbine := _weapon == 0
	_carbine.visible = carbine
	_pistol.visible = not carbine
	var gun := _carbine if carbine else _pistol
	muzzle = _carbine_muzzle if carbine else _pistol_muzzle

	var shoulder_l := spine_t * Vector3(-SHOULDER_WIDTH, 0.47, 0)
	var shoulder_r := spine_t * Vector3(SHOULDER_WIDTH, 0.47, 0)
	var chest := spine_t * Vector3(0, 0.35, 0)

	# Where the gun points: at the look direction when aiming, low-ready otherwise.
	var want_pitch := player.look_pitch
	var ready_pitch := -0.55 if carbine else -0.75
	var pitch := lerpf(ready_pitch, want_pitch, _aim)
	if _sprint > 0.01:
		pitch = lerpf(pitch, -0.35, _sprint)
	_gun_pitch = lerp_angle(_gun_pitch, pitch, 1.0 - exp(-20.0 * delta))
	var gun_basis := Basis(Vector3.RIGHT, _gun_pitch)
	var grip: Vector3
	if carbine:
		var shoulder_pos := Vector3(0.14, chest.y + 0.1, chest.z - 0.12)
		var ready_pos := Vector3(0.12, chest.y - 0.12, chest.z - 0.3)
		grip = ready_pos.lerp(shoulder_pos, _aim)
		if _sprint > 0.01:
			# Rifle held across the chest while running.
			grip = grip.lerp(Vector3(0.14, chest.y - 0.08, chest.z - 0.22), _sprint)
			gun_basis = gun_basis.slerp(Basis(Vector3.UP, 0.7) * Basis(Vector3.RIGHT, -0.35), _sprint)
	else:
		var out := Vector3(0.05, chest.y + 0.06, chest.z - 0.5)
		var low := Vector3(0.1, chest.y - 0.18, chest.z - 0.32)
		grip = low.lerp(out, _aim)
	# Swapping weapons: lower the gun out of the way.
	grip += Vector3(0.06, -0.25, 0.1) * _swap_lower
	gun_basis = gun_basis.slerp(Basis(Vector3.RIGHT, -1.1), _swap_lower * 0.8)
	# Healing: gun hangs low, both hands at the chest.
	var healing := _action == PlayerCombat.Action.HEAL
	var reloading := _action == PlayerCombat.Action.RELOAD
	if healing:
		grip = grip.lerp(Vector3(0.2, chest.y - 0.32, chest.z - 0.1), 0.85)
		gun_basis = gun_basis.slerp(Basis(Vector3.RIGHT, -1.3), 0.85)
	if reloading:
		gun_basis = gun_basis.slerp(Basis(Vector3.RIGHT, -0.25) * Basis(Vector3.FORWARD, 0.5), 0.7)
		grip = grip.lerp(Vector3(0.1, chest.y - 0.05, chest.z - 0.3), 0.6)
	gun_basis = gun_basis.orthonormalized()
	gun.transform = Transform3D(gun_basis, grip)

	# Right hand on the grip, left hand on the handguard (or around the pistol grip).
	var hand_r := grip + gun_basis * Vector3(0, -0.02, 0.0)
	var hand_l := grip + gun_basis * (Vector3(0, 0.02, -0.38) if carbine else Vector3(-0.03, -0.02, 0.02))
	if reloading:
		# Left hand: down to the belt for a fresh mag, back up, into the gun.
		var t := fposmod(_action_t, 1.4) / 1.4
		var belt := spine_t * Vector3(-0.12, 0.12, -0.2)
		var mag_well := grip + gun_basis * Vector3(0, -0.05, -0.2 if carbine else 0.0)
		var w := sin(clampf(t, 0.0, 1.0) * PI)
		hand_l = mag_well.lerp(belt, w)
	if healing:
		var t2 := _action_t * 5.0
		hand_l = chest + Vector3(-0.08 + sin(t2) * 0.03, -0.04, -0.28)
		hand_r = chest + Vector3(0.08 - sin(t2) * 0.03, -0.06, -0.28)
	if player.is_downed:
		# Crawling: left hand on the ground, right arm clutching the gun close.
		var reach := sin(_phase) * 0.15 * _stride
		hand_l = Vector3(-0.22, 0.06, -0.35 + reach)
		var hip_hand := spine_t * Vector3(0.18, 0.15, -0.15)
		hand_r = hip_hand
		gun.transform = Transform3D(Basis(Vector3.RIGHT, -1.2) * Basis(Vector3.UP, 0.3), hand_r)
	if _roll > 0.01:
		hand_l = hand_l.lerp(spine_t * Vector3(-0.45, 0.35, 0.05), _roll)
		hand_r = hand_r.lerp(spine_t * Vector3(0.5, 0.3, 0.1), _roll)
		gun.transform = gun.transform.orthonormalized().interpolate_with(Transform3D(Basis(Vector3.RIGHT, PI / 2) * Basis(Vector3.UP, 1.2), spine_t * Vector3(0.65, 0.05, 0.25)), _roll)

	for i in 2:
		var s := "L" if i == 0 else "R"
		var sh := shoulder_l if i == 0 else shoulder_r
		var hand := hand_l if i == 0 else hand_r
		var side := -1.0 if i == 0 else 1.0
		var pole := Vector3(side * 0.8, -1.0, 0.4)
		var elbow := _ik(sh, hand, UPPER_ARM, FOREARM, pole)
		_place(_parts["upper" + s], sh, elbow)
		_place(_parts["fore" + s], elbow, hand)
		var hm: MeshInstance3D = _parts["hand" + s]
		var fore_dir := (hand - elbow).normalized()
		hm.transform = Transform3D(_parts["fore" + s].transform.basis, hand + fore_dir * 0.02)
		var pad: MeshInstance3D = _parts["pad" + s]
		pad.transform = Transform3D(spine_t.basis, sh + spine_t.basis * Vector3(side * 0.02, 0.03, 0))
		if i == 0:
			var band: MeshInstance3D = _parts["bandL"]
			band.transform = Transform3D(_parts["upper" + s].transform.basis, sh.lerp(elbow, 0.45))


## Centre of the head, in world space (tests check it sits in the head hit area).
func head_center() -> Vector3:
	return _head.global_transform * Vector3(0, NECK, 0)
