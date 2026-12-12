class_name Player
extends CharacterBody3D
## Third-person, over-the-shoulder player.
## Feel goals: heavy and grounded, not twitchy. Speed builds up and bleeds off,
## the body turns with weight, sprinting is fast but loud and committed,
## aiming slows you to a careful walk, crouching keeps you low and quiet.
## All tuning values are exported so we can adjust them after playtests.

signal stance_changed(stance: int)

enum Stance { STAND, CROUCH }

@export var is_local := true

@export_group("Speeds (m/s)")
@export var walk_speed := 3.3
@export var sprint_speed := 5.5
@export var crouch_speed := 1.7
@export var aim_walk_speed := 1.9
@export var aim_crouch_speed := 1.3

@export_group("Weight")
@export var accel := 9.0            ## m/s² toward walk/crouch speed
@export var sprint_accel := 5.0     ## slower build-up into a sprint
@export var decel := 12.0           ## how fast you stop
@export var turn_rate := 9.0        ## body turn speed while moving
@export var sprint_turn_rate := 5.5 ## wider turns while sprinting
@export var aim_turn_rate := 20.0   ## snap to camera while aiming

@export_group("Camera")
@export var cam_height_stand := 1.65
@export var cam_height_crouch := 1.05
@export var cam_distance := 3.2
@export var cam_distance_aim := 1.8
@export var cam_shoulder := 0.85
@export var cam_shoulder_aim := 0.95
@export var fov_normal := 60.0
@export var fov_aim := 44.0
@export var fov_sprint := 66.0
@export var aim_look_scale := 0.55   ## look sensitivity while aiming
@export var pitch_min_deg := -70.0
@export var pitch_max_deg := 60.0

const STAND_HEIGHT := 1.8
const CROUCH_HEIGHT := 1.2
const RADIUS := 0.35

var stance: int = Stance.STAND
var look_yaw := 0.0
var look_pitch := 0.0
var shoulder_side := 1.0   ## 1 = right shoulder, -1 = left
var is_aiming := false
var is_sprinting := false
var input := PlayerInput.new()
var is_dead := false
var health: Health
var combat: PlayerCombat
var hitboxes: Array[Hitbox] = []
## Pause menu open: this player ignores the controls (but still falls, stops, etc.).
var input_blocked := false
var display_name := "Player"

# Network state. The owner writes these every tick; the MultiplayerSynchronizer
# in player.tscn sends them to everyone else, whose copies just follow along.
var net_pos := Vector3.ZERO
var net_vel := Vector3.ZERO
var net_body_yaw := 0.0
var net_stance := 0

var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")
var _bob_time := 0.0
var _cam_height := 1.65
var _crouch_lerp := 0.0
var _pop_lerp := 0.0

@onready var body: Node3D = $Body
@onready var collision: CollisionShape3D = $CollisionShape3D
@onready var cam_yaw: Node3D = $CameraYaw
@onready var cam_pitch: Node3D = $CameraYaw/CameraPitch
@onready var spring: SpringArm3D = $CameraYaw/CameraPitch/SpringArm3D
@onready var camera: Camera3D = $CameraYaw/CameraPitch/SpringArm3D/Camera3D


func _ready() -> void:
	# The capsule shape is shared from the scene file; give this player its own
	# copy so crouching one player never shrinks another.
	collision.shape = collision.shape.duplicate()
	collision_layer = Hitbox.LAYER_CHARACTER
	collision_mask = Hitbox.LAYER_WORLD | Hitbox.LAYER_CHARACTER
	spring.add_excluded_object(get_rid())
	spring.collision_mask = Hitbox.LAYER_WORLD

	health = Health.new()
	health.name = "Health"
	add_child(health)
	health.died.connect(_on_died)
	health.revived.connect(_on_revived)
	# The host owns everyone's health and tells the other computers about changes.
	health.damaged.connect(func(_a, _h, _f): _broadcast_health())
	health.healed.connect(func(_a): _broadcast_health())
	health.died.connect(func(_f): _broadcast_health())
	health.revived.connect(_broadcast_health)
	combat = PlayerCombat.new()
	combat.name = "Combat"
	add_child(combat)
	combat.setup(self, health)
	_make_hitboxes()

	look_yaw = rotation.y
	rotation.y = 0.0
	body.rotation.y = look_yaw
	net_pos = global_position
	net_body_yaw = look_yaw
	_cam_height = cam_height_stand
	camera.current = is_local
	if is_local:
		add_to_group("local_player")
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## True for copies of other people's players: they follow network updates
## instead of simulating.
func is_puppet() -> bool:
	return not is_multiplayer_authority()


# --- input ---------------------------------------------------------------------

var _mouse_look := Vector2.ZERO

func _unhandled_input(event: InputEvent) -> void:
	if not is_local:
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED \
			and not input_blocked:
		_mouse_look += event.relative * Controls.mouse_sensitivity


func _gather_local_input(delta: float) -> void:
	var i := PlayerInput.new()
	i.move = Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	i.aim = Input.is_action_pressed("aim")
	var mouse_ok := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED or Controls.using_gamepad
	i.fire = Input.is_action_pressed("fire") and mouse_ok
	i.sprint = Input.is_action_pressed("sprint")
	i.crouch_pressed = Input.is_action_just_pressed("crouch")
	i.reload_pressed = Input.is_action_just_pressed("reload")
	i.interact = Input.is_action_pressed("interact")
	i.swap_shoulder_pressed = Input.is_action_just_pressed("swap_shoulder")
	i.swap_weapon_pressed = Input.is_action_just_pressed("switch_weapon")
	i.heal = Input.is_action_pressed("heal")
	var look_scale := aim_look_scale if i.aim else 1.0
	# Controller aim slowdown: the stick slows while the reticle is on an enemy.
	# (No pull or snapping, it just makes small corrections easier.)
	var stick_scale := look_scale
	if i.aim and combat.reticle_on_target:
		stick_scale *= 0.55
	i.look = _mouse_look * look_scale + Controls.stick_look(delta, stick_scale)
	_mouse_look = Vector2.ZERO
	input = i


# --- simulation ----------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if is_puppet():
		_puppet_update(delta)
		return
	if is_local:
		_gather_local_input(delta)
	if is_dead or input_blocked:
		input = PlayerInput.new()
	_update_look()
	_update_stance()
	# Aim state is decided before shooting, so aiming and firing on the same
	# tick fires an aimed shot.
	is_aiming = input.aim and not combat.is_healing()
	combat.tick(delta)
	_update_movement(delta)
	_update_facing(delta)
	_place_hitboxes()
	net_pos = global_position
	net_vel = velocity
	net_body_yaw = body.rotation.y
	net_stance = stance


func _puppet_update(delta: float) -> void:
	# Glide toward the latest network position (snap if it's far off, e.g. respawn).
	if global_position.distance_to(net_pos) > 3.0:
		global_position = net_pos
	else:
		global_position = global_position.lerp(net_pos + net_vel * 0.03, 1.0 - exp(-20.0 * delta))
	velocity = net_vel
	if net_stance != stance:
		_set_stance(net_stance)
	body.rotation.y = lerp_angle(body.rotation.y, net_body_yaw, 1.0 - exp(-20.0 * delta))
	_place_hitboxes()


func _update_look() -> void:
	look_yaw -= input.look.x
	look_pitch = clampf(look_pitch - input.look.y,
		deg_to_rad(pitch_min_deg), deg_to_rad(pitch_max_deg))
	if input.swap_shoulder_pressed:
		shoulder_side = -shoulder_side


func _update_stance() -> void:
	if input.crouch_pressed:
		if stance == Stance.STAND:
			_set_stance(Stance.CROUCH)
		elif _can_stand():
			_set_stance(Stance.STAND)
	# Sprinting stands you up (if there's room).
	if input.sprint and stance == Stance.CROUCH and input.move.length() > 0.2 \
			and not input.aim and _can_stand():
		_set_stance(Stance.STAND)


func _update_movement(delta: float) -> void:
	var healing := combat.is_healing()
	is_aiming = input.aim and not healing
	var move := input.move
	var wants_sprint := input.sprint and not is_aiming and not healing and stance == Stance.STAND \
		and move.y < -0.3 and move.length() > 0.5
	is_sprinting = wants_sprint

	var top_speed: float
	if is_sprinting:
		top_speed = sprint_speed
	elif stance == Stance.CROUCH:
		top_speed = aim_crouch_speed if is_aiming else crouch_speed
	else:
		top_speed = aim_walk_speed if is_aiming else walk_speed
	if healing:
		top_speed = minf(top_speed, crouch_speed * 0.8)  # patching up: barely moving
	# Analog stick: partial tilt = slower walk. Keyboard is always full.
	if not is_sprinting:
		top_speed *= clampf(move.length(), 0.0, 1.0)

	var dir := Basis(Vector3.UP, look_yaw) * Vector3(move.x, 0.0, move.y)
	if dir.length() > 1.0:
		dir = dir.normalized()
	var target := Vector3.ZERO
	if move.length() > 0.01:
		target = dir.normalized() * top_speed

	var horizontal := Vector3(velocity.x, 0.0, velocity.z)
	var rate := decel
	if target.length() > 0.01:
		rate = sprint_accel if is_sprinting else accel
		# Turning hard against your momentum feels heavy: brake first.
		if horizontal.length() > 0.5 and horizontal.normalized().dot(target.normalized()) < 0.0:
			rate = decel
	horizontal = horizontal.move_toward(target, rate * delta)

	velocity.x = horizontal.x
	velocity.z = horizontal.z
	if is_on_floor():
		velocity.y = -0.5
	else:
		velocity.y -= _gravity * delta
	move_and_slide()


func _update_facing(delta: float) -> void:
	var horizontal := Vector3(velocity.x, 0.0, velocity.z)
	if is_aiming or input.fire:
		body.rotation.y = lerp_angle(body.rotation.y, look_yaw, 1.0 - exp(-aim_turn_rate * delta))
	elif horizontal.length() > 0.3:
		var want := atan2(-horizontal.x, -horizontal.z)
		var r := sprint_turn_rate if is_sprinting else turn_rate
		body.rotation.y = lerp_angle(body.rotation.y, want, 1.0 - exp(-r * delta))


func _set_stance(s: int) -> void:
	if s == stance:
		return
	stance = s
	var capsule := collision.shape as CapsuleShape3D
	var h := CROUCH_HEIGHT if s == Stance.CROUCH else STAND_HEIGHT
	capsule.height = h
	collision.position.y = h * 0.5
	_place_hitboxes()
	stance_changed.emit(s)


func _can_stand() -> bool:
	var shape := CapsuleShape3D.new()
	shape.radius = RADIUS - 0.02
	shape.height = STAND_HEIGHT
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = shape
	q.transform = Transform3D(Basis(), global_position + Vector3(0, STAND_HEIGHT * 0.5 + 0.05, 0))
	q.exclude = [get_rid()]
	return get_world_3d().direct_space_state.intersect_shape(q, 1).is_empty()


# --- camera (visual only, runs every rendered frame) ---------------------------

func _process(delta: float) -> void:
	var k := 1.0 - exp(-10.0 * delta)
	var crouched := stance == Stance.CROUCH
	_crouch_lerp = lerpf(_crouch_lerp, 1.0 if crouched else 0.0, 1.0 - exp(-8.0 * delta))
	_cam_height = lerpf(cam_height_stand, cam_height_crouch, _crouch_lerp)

	# Body visual squashes down when crouched (placeholder until real animation).
	body.scale.y = lerpf(1.0, CROUCH_HEIGHT / STAND_HEIGHT, _crouch_lerp)
	body.rotation.x = lerp_angle(body.rotation.x, -1.35 if is_dead else 0.0, 1.0 - exp(-6.0 * delta))

	cam_yaw.rotation.y = look_yaw + combat.view_offset.x
	cam_pitch.rotation.x = look_pitch + combat.view_offset.y
	# Crouch-aiming pops your head up so you can see (and shoot) over low cover.
	var pop := 0.2 if (crouched and is_aiming) else 0.0
	_pop_lerp = lerpf(_pop_lerp, pop, 1.0 - exp(-10.0 * delta))
	cam_yaw.position.y = _cam_height + _pop_lerp

	var want_dist := cam_distance_aim if is_aiming else cam_distance
	var want_shoulder := (cam_shoulder_aim if is_aiming else cam_shoulder) * shoulder_side
	var want_fov := fov_aim if is_aiming else (fov_sprint if is_sprinting else fov_normal)
	spring.spring_length = lerpf(spring.spring_length, want_dist, k)
	spring.position.x = lerpf(spring.position.x, want_shoulder, k)
	camera.fov = lerpf(camera.fov, want_fov, 1.0 - exp(-8.0 * delta))

	# Heavy footfall bob: bigger and slower when sprinting, near nothing when aiming.
	var speed := Vector3(velocity.x, 0.0, velocity.z).length()
	if speed > 0.2 and is_on_floor():
		_bob_time += delta * (8.5 if is_sprinting else 6.5) * clampf(speed / walk_speed, 0.5, 1.4)
	var amp := 0.0
	if speed > 0.2:
		amp = 0.045 if is_sprinting else (0.008 if is_aiming else 0.02)
	camera.position.y = lerpf(camera.position.y, absf(sin(_bob_time)) * amp, k)
	camera.position.x = lerpf(camera.position.x, sin(_bob_time * 0.5) * amp * 0.6, k)


## Where the camera is looking (for the crosshair and, next step, for shooting).
func aim_ray(length: float = 200.0) -> Dictionary:
	var from := camera.global_position
	var to := from - camera.global_basis.z * length
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.exclude = [get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	return {"from": from, "to": hit.get("position", to), "hit": hit}


# --- combat helpers ------------------------------------------------------------

func _make_hitboxes() -> void:
	var body_shape := CapsuleShape3D.new()
	body_shape.radius = RADIUS
	body_shape.height = 1.4
	var head_shape := SphereShape3D.new()
	head_shape.radius = 0.16
	hitboxes = [
		Hitbox.make("body", body_shape, health, self),
		Hitbox.make("head", head_shape, health, self),
	]
	for h in hitboxes:
		add_child(h)
	_place_hitboxes()


func _place_hitboxes() -> void:
	if hitboxes.is_empty():
		return
	var crouched := stance == Stance.CROUCH
	var popped := crouched and is_aiming  # popping up over cover exposes you
	var body_shape := (hitboxes[0].get_child(0) as CollisionShape3D).shape as CapsuleShape3D
	if not crouched:
		body_shape.height = 1.4
		hitboxes[0].position.y = 0.75
		hitboxes[1].position.y = 1.6
	elif popped:
		body_shape.height = 1.15
		hitboxes[0].position.y = 0.65
		hitboxes[1].position.y = 1.3
	else:
		body_shape.height = 0.95
		hitboxes[0].position.y = 0.55
		hitboxes[1].position.y = 1.05


## Physics objects a player's own bullets must ignore.
func own_rids() -> Array[RID]:
	var rids: Array[RID] = [get_rid()]
	for h in hitboxes:
		rids.append(h.get_rid())
	return rids


func muzzle_position() -> Vector3:
	return ($Body/Gun/Muzzle as Marker3D).global_position


func _on_died(_from: Node) -> void:
	is_dead = true
	is_aiming = false
	is_sprinting = false


func revive_full() -> void:
	health.reset()
	combat.refill()
	is_dead = false
	if stance == Stance.CROUCH:
		_set_stance(Stance.STAND)


func _on_revived() -> void:
	is_dead = false


# --- network messages ------------------------------------------------------------
# "any_peer" lets the host call these on a player it doesn't own; each one
# checks who actually sent it.

func _broadcast_health() -> void:
	if multiplayer.is_server() and Net.is_online():
		rpc("_rpc_health_state", health.hp, health.dead)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_health_state(hp: float, dead: bool) -> void:
	if multiplayer.get_remote_sender_id() != 1:
		return
	health.apply_state(hp, dead)


## Client -> host: "I fired from here in this direction."
@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_shot(origin: Vector3, dir: Vector3, weapon_index: int) -> void:
	if not multiplayer.is_server() or multiplayer.get_remote_sender_id() != get_multiplayer_authority():
		return
	if is_dead or origin.distance_to(global_position) > 3.0 or not dir.is_normalized():
		return  # ignore impossible shots
	combat.server_resolve_shot(origin, dir, weapon_index)


## Host -> shooter: "you hit someone."
@rpc("any_peer", "call_remote", "reliable")
func _rpc_hit_confirm(is_head: bool, killed: bool) -> void:
	if multiplayer.get_remote_sender_id() == 1:
		combat.hit_confirmed.emit(is_head, killed)


## Host -> everyone else: draw this player's shot.
@rpc("any_peer", "call_remote", "unreliable")
func _rpc_shot_fx(end: Vector3, impact: int, weapon_index: int) -> void:
	if multiplayer.get_remote_sender_id() != 1:
		return
	var w := combat.weapons[clampi(weapon_index, 0, combat.weapons.size() - 1)]
	Fx.shot(muzzle_position(), end, impact, w.loudness)


## Client -> host: "I finished using a health kit."
@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_heal(amount: float) -> void:
	if not multiplayer.is_server() or multiplayer.get_remote_sender_id() != get_multiplayer_authority():
		return
	health.heal(minf(amount, combat.heal_amount))


## Host -> owner: put your player back at this spawn point.
@rpc("any_peer", "call_local", "reliable")
func respawn_at(pos: Vector3, yaw: float) -> void:
	if multiplayer.get_remote_sender_id() not in [0, 1]:
		return
	global_position = pos
	velocity = Vector3.ZERO
	net_pos = pos
	look_yaw = yaw
	look_pitch = 0.0
	body.rotation.y = yaw
	combat.refill()
	if stance == Stance.CROUCH:
		_set_stance(Stance.STAND)
