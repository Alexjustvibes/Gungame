class_name TargetDummy
extends Node3D
## A human-sized practice target with real head/body hitboxes and 100 HP,
## the same as a player. It falls over when killed and stands back up after
## a few seconds. It can strafe side to side for moving-target practice.

@export var strafe_distance := 0.0   ## metres each side (0 = stands still)
@export var strafe_speed := 2.2
@export var crouched := false        ## hides behind low cover with only its head up
@export var respawn_time := 3.0

var health: Health
var _body: StaticBody3D
var _visual: Node3D
var _mat: StandardMaterial3D
var _base := Vector3.ZERO
var _t := 0.0
var _flash := 0.0
var _down_time := 0.0


func _ready() -> void:
	_base = position
	health = Health.new()
	add_child(health)
	health.damaged.connect(func(_a, _h, _f): _flash = 1.0)
	health.died.connect(func(_f): _down_time = respawn_time)

	var height := 1.2 if crouched else 1.8
	_mat = StandardMaterial3D.new()
	_mat.albedo_color = Color(0.55, 0.42, 0.3)
	_mat.roughness = 0.9

	_body = StaticBody3D.new()
	_body.collision_layer = Hitbox.LAYER_CHARACTER
	_body.collision_mask = 0
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.35
	cap.height = height
	cs.shape = cap
	cs.position.y = height * 0.5
	_body.add_child(cs)
	add_child(_body)

	_visual = Node3D.new()
	add_child(_visual)
	var torso := MeshInstance3D.new()
	var tm := CapsuleMesh.new()
	tm.radius = 0.33
	tm.height = height - 0.3
	tm.material = _mat
	torso.mesh = tm
	torso.position.y = (height - 0.3) * 0.5
	_visual.add_child(torso)
	var head := MeshInstance3D.new()
	var hm := SphereMesh.new()
	hm.radius = 0.16
	hm.height = 0.32
	hm.material = _mat
	head.mesh = hm
	head.position.y = height - 0.2
	_visual.add_child(head)

	var body_shape := CapsuleShape3D.new()
	body_shape.radius = 0.35
	body_shape.height = height - 0.4
	var body_hb := Hitbox.make("body", body_shape, health, self)
	body_hb.position.y = (height - 0.4) * 0.5
	_visual.add_child(body_hb)
	var head_shape := SphereShape3D.new()
	head_shape.radius = 0.16
	var head_hb := Hitbox.make("head", head_shape, health, self)
	head_hb.position.y = height - 0.2
	_visual.add_child(head_hb)


func _physics_process(delta: float) -> void:
	if health.dead:
		_down_time -= delta
		_visual.rotation.x = lerpf(_visual.rotation.x, -1.45, 1.0 - exp(-8.0 * delta))
		_set_hitboxes_enabled(false)
		if _down_time <= 0.0:
			health.reset()
			_visual.rotation.x = 0.0
			_set_hitboxes_enabled(true)
		return
	if strafe_distance > 0.0:
		_t += delta
		var x := sin(_t * strafe_speed / strafe_distance) * strafe_distance
		position = _base + global_basis.x * x


func _process(delta: float) -> void:
	_flash = move_toward(_flash, 0.0, delta * 5.0)
	_mat.albedo_color = Color(0.55, 0.42, 0.3).lerp(Color(0.85, 0.2, 0.15), _flash)


func _set_hitboxes_enabled(on: bool) -> void:
	for c in _visual.get_children():
		if c is Hitbox:
			c.collision_layer = Hitbox.LAYER_HITBOX if on else 0
