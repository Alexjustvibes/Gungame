class_name Player
extends CharacterBody3D
## Third-person, over-the-shoulder player.
## Feel goals: heavy and grounded, not twitchy. Speed builds up and bleeds off,
## the body turns with weight, sprinting is fast but loud and committed,
## aiming slows you to a careful walk, crouching keeps you low and quiet.
## All tuning values are exported so we can adjust them after playtests.

signal stance_changed(stance: int)
signal team_ping(sender_name: String, pos: Vector3, kind: int, team_id: int)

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
const ThrowableRef := preload("res://combat/throwable.gd")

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

# Match state (set by the Match on every computer).
var team := -1                ## 0 = ASH, 1 = RUST, -1 = no team
var is_bot := false           ## driven by a BotBrain on the host
var frozen := false           ## round countdown: you can look around but not move
var is_downed := false

# Reviving a teammate / finishing an enemy (hold interact next to them).
const INTERACT_RANGE := 1.9
const REVIVE_TIME := 3.5
const FINISH_TIME := 1.5
const REVIVE_HP := 30.0
const CRAWL_SPEED := 0.7
var interact_target: Player = null
var interact_kind := ""       ## "revive" or "finish"
var interact_progress := 0.0  ## seconds held

# Network state. The owner writes these every tick; the MultiplayerSynchronizer
# in player.tscn sends them to everyone else, whose copies just follow along.
var net_pos := Vector3.ZERO
var net_vel := Vector3.ZERO
var net_body_yaw := 0.0
var net_stance := 0
var net_gear := 0             ## weapon + 8 * action + 64 * interact, for the soldier's animation
var net_loadout := 0          ## primary_idx + 8 * secondary_idx + 64 * tactical_idx
var net_spawn_seq := 0

var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")
var _bob_time := 0.0
var _cam_height := 1.65
var _crouch_lerp := 0.0
var _pop_lerp := 0.0
var _down_lerp := 0.0
var _cam_punch := Vector2.ZERO
var _cam_punch_vel := Vector2.ZERO
var _cam_roll := 0.0
var _cam_roll_vel := 0.0
var _fov_kick := 0.0
var _land_dip := 0.0
var _was_on_floor := true
var _aim_toggled := false
var _sprint_toggled := false
var _applied_loadout := 0
var _expected_spawn_seq := 0
var _last_puppet_spawn_seq := 0
var _next_seq_id := 0
var _supply_serial := 0
var _suppress_health_broadcast := false
var _name_tag: Label3D
var soldier: Soldier
var audio_listener: AudioListener3D

@onready var body: Node3D = $Body
@onready var collision: CollisionShape3D = $CollisionShape3D
@onready var cam_yaw: Node3D = $CameraYaw
@onready var cam_pitch: Node3D = $CameraYaw/CameraPitch
@onready var spring: SpringArm3D = $CameraYaw/CameraPitch/SpringArm3D
@onready var camera: Camera3D = $CameraYaw/CameraPitch/SpringArm3D/Camera3D


func _ready() -> void:
	# Never ride along on another player (standing on a head, then they move).
	platform_floor_layers = Hitbox.LAYER_WORLD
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
	health.went_down.connect(_on_went_down)
	health.got_up.connect(_on_got_up)
	health.went_down.connect(func(_f): _broadcast_health())
	health.got_up.connect(_broadcast_health)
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
	add_to_group("players")
	soldier = Soldier.new()
	soldier.name = "Soldier"
	body.add_child(soldier)
	soldier.setup(self)
	audio_listener = AudioListener3D.new()
	audio_listener.name = "AudioListener3D"
	audio_listener.position = Vector3(0, 1.55, 0)
	add_child(audio_listener)
	if is_local:
		add_to_group("local_player")
		shoulder_side = 1.0 if Settings.default_shoulder >= 0 else -1.0
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		audio_listener.make_current()
		_sync_audio_listener()


## True for copies of other people's players: they follow network updates
## instead of simulating.
func is_puppet() -> bool:
	return not is_multiplayer_authority()


# --- input ---------------------------------------------------------------------

var _mouse_look := Vector2.ZERO
var _pending_crouch := false
var _pending_reload := false
var _pending_swap_shoulder := false
var _pending_swap_weapon := false
var _pending_weapon_slot := -1
var _pending_ping := false
var _pending_melee := false
var _pending_tactical_released := false

func _unhandled_input(event: InputEvent) -> void:
	if not is_local:
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED \
			and not input_blocked:
		_mouse_look += event.relative * Controls.mouse_sensitivity
		return
	if input_blocked:
		return
	# Latch one-shot actions (especially mouse wheel up/down, which releases in the
	# same frame before _physics_process can poll Input.is_action_just_pressed).
	if event.is_action_pressed("switch_weapon"):
		_pending_swap_weapon = true
	elif InputMap.has_action("slot_1") and event.is_action_pressed("slot_1"):
		_pending_weapon_slot = 0
	elif InputMap.has_action("slot_2") and event.is_action_pressed("slot_2"):
		_pending_weapon_slot = 1
	if event.is_action_pressed("crouch"):
		_pending_crouch = true
	if event.is_action_pressed("reload"):
		_pending_reload = true
	if event.is_action_pressed("swap_shoulder"):
		_pending_swap_shoulder = true
	if InputMap.has_action("ping") and event.is_action_pressed("ping"):
		_pending_ping = true
	if InputMap.has_action("melee") and event.is_action_pressed("melee"):
		_pending_melee = true
	if InputMap.has_action("tactical") and event.is_action_released("tactical"):
		_pending_tactical_released = true


func _gather_local_input(delta: float) -> void:
	var i := PlayerInput.new()
	i.move = Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var aim_hold := bool(_setting("aim_hold", true))
	if aim_hold:
		i.aim = Input.is_action_pressed("aim")
		_aim_toggled = i.aim
	else:
		if Input.is_action_just_pressed("aim"):
			_aim_toggled = not _aim_toggled
		if is_dead or is_downed or input_blocked:
			_aim_toggled = false
		i.aim = _aim_toggled

	var mouse_ok := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED or Controls.using_gamepad
	i.fire = Input.is_action_pressed("fire") and mouse_ok

	var sprint_hold := bool(_setting("sprint_hold", true))
	if sprint_hold:
		i.sprint = Input.is_action_pressed("sprint")
		_sprint_toggled = i.sprint
	else:
		if Input.is_action_just_pressed("sprint"):
			_sprint_toggled = not _sprint_toggled
		if i.move.y >= -0.3 or i.move.length() <= 0.5 or i.aim or is_dead or is_downed or combat.is_healing():
			_sprint_toggled = false
		i.sprint = _sprint_toggled

	var crouch_toggle := bool(_setting("crouch_toggle", true))
	if crouch_toggle:
		i.crouch_pressed = _pending_crouch or Input.is_action_just_pressed("crouch")
	else:
		var want_crouch := Input.is_action_pressed("crouch")
		i.crouch_pressed = want_crouch != (stance == Stance.CROUCH)

	i.reload_pressed = _pending_reload or Input.is_action_just_pressed("reload")
	i.interact = Input.is_action_pressed("interact")
	i.swap_shoulder_pressed = _pending_swap_shoulder or Input.is_action_just_pressed("swap_shoulder")
	i.swap_weapon_pressed = _pending_swap_weapon or Input.is_action_just_pressed("switch_weapon")
	i.heal = Input.is_action_pressed("heal")

	if _pending_weapon_slot >= 0:
		i.weapon_slot = _pending_weapon_slot
	elif InputMap.has_action("slot_1") and Input.is_action_just_pressed("slot_1"):
		i.weapon_slot = 0
	elif InputMap.has_action("slot_2") and Input.is_action_just_pressed("slot_2"):
		i.weapon_slot = 1
	if InputMap.has_action("tactical"):
		i.tactical_held = Input.is_action_pressed("tactical")
		i.tactical_released = _pending_tactical_released or Input.is_action_just_released("tactical")
	if InputMap.has_action("ping"):
		i.ping_pressed = _pending_ping or Input.is_action_just_pressed("ping")
	if InputMap.has_action("melee"):
		i.melee_pressed = _pending_melee or Input.is_action_just_pressed("melee")

	_pending_crouch = false
	_pending_reload = false
	_pending_swap_shoulder = false
	_pending_swap_weapon = false
	_pending_weapon_slot = -1
	_pending_ping = false
	_pending_melee = false
	_pending_tactical_released = false

	var ads_sens := float(_setting("ads_sensitivity_scale", aim_look_scale))
	var w_aim_look := combat.weapon().aim_look_scale if combat else 1.0
	var look_scale := (ads_sens * w_aim_look) if i.aim else 1.0
	# Controller aim slowdown: the stick slows while the reticle is on an enemy.
	# (No pull or snapping, it just makes small corrections easier.)
	var stick_scale := look_scale
	var slowdown := bool(_setting("aim_assist_slowdown", true))
	if i.aim and combat.reticle_on_target and slowdown:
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
	elif frozen:
		var look_only := PlayerInput.new()
		look_only.look = input.look
		input = look_only
	if is_downed:
		# Down: you can only crawl, look around, and ping.
		input.aim = false
		input.fire = false
		input.sprint = false
		input.heal = false
		input.reload_pressed = false
		input.swap_weapon_pressed = false
		input.crouch_pressed = false
		input.weapon_slot = -1
		input.tactical_held = false
		input.tactical_released = false
		input.melee_pressed = false
	_update_interact(delta)
	_update_look()
	_update_stance()
	# Aim state is decided before shooting, so aiming and firing on the same
	# tick fires an aimed shot.
	is_aiming = input.aim and not combat.is_healing() \
		and combat.action != PlayerCombat.Action.MELEE \
		and combat.action != PlayerCombat.Action.THROW \
		and interact_progress <= 0.0
	combat.tick(delta)
	var pre_vel_y := velocity.y
	var was_floor := _was_on_floor
	_update_movement(delta)
	_was_on_floor = is_on_floor()
	if _was_on_floor and not was_floor and pre_vel_y < -2.5:
		var impact := clampf(-pre_vel_y / 10.0, 0.15, 1.0)
		_land_dip = -0.14 * impact
		add_camera_kick(-1.8 * impact, 0.0, 0.0, 0.0)
		var surf := &"concrete"
		var audio := get_node_or_null("/root/Audio")
		if audio and audio.has_method("surface_at"):
			surf = StringName(audio.call("surface_at", global_position))
		_call_audio(&"play_landing", [global_position, surf, impact])
	_update_facing(delta)
	_place_hitboxes()
	net_pos = global_position
	net_vel = velocity
	net_body_yaw = body.rotation.y
	net_stance = stance
	net_gear = gear()


## Current weapon, action, and interact state as one small number (see net_gear).
func gear() -> int:
	if is_puppet():
		return net_gear
	var ik := 1 if interact_kind == "revive" else (2 if interact_kind == "finish" else 0)
	return combat.current + 8 * combat.action + 64 * ik


func _puppet_update(delta: float) -> void:
	if net_loadout != _applied_loadout:
		_apply_net_loadout(net_loadout)
	# Ignore stale pre-respawn net_pos until the client's net_spawn_seq catches up.
	if net_spawn_seq >= _expected_spawn_seq:
		if net_spawn_seq != _last_puppet_spawn_seq:
			_last_puppet_spawn_seq = net_spawn_seq
			global_position = net_pos
		elif global_position.distance_to(net_pos) > 3.0:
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
	is_aiming = input.aim and not healing \
		and combat.action != PlayerCombat.Action.MELEE \
		and combat.action != PlayerCombat.Action.THROW \
		and interact_progress <= 0.0
	var move := input.move
	if interact_progress > 0.0:
		move = Vector2.ZERO  # hands busy: you stay put while reviving / finishing
	var wants_sprint := input.sprint and not is_aiming and not healing and not is_downed and stance == Stance.STAND \
		and move.y < -0.3 and move.length() > 0.5
	is_sprinting = wants_sprint

	var top_speed: float
	if is_sprinting:
		top_speed = sprint_speed
	elif stance == Stance.CROUCH:
		top_speed = aim_crouch_speed if is_aiming else crouch_speed
	else:
		top_speed = aim_walk_speed if is_aiming else walk_speed
	if is_aiming and combat:
		top_speed *= combat.weapon().aim_move_scale
	if healing:
		top_speed = minf(top_speed, crouch_speed * 0.8)  # patching up: barely moving
	if is_downed:
		top_speed = CRAWL_SPEED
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
	if not is_dead and not is_downed and is_inside_tree():
		_call_audio(&"play_stance", [global_position, s == Stance.CROUCH])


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

func add_camera_kick(pitch_deg: float, yaw_deg: float, roll_deg := 0.0, fov_deg := 0.0) -> void:
	_cam_punch.y += deg_to_rad(pitch_deg)
	_cam_punch.x += deg_to_rad(yaw_deg)
	_cam_roll += deg_to_rad(roll_deg)
	_fov_kick = clampf(_fov_kick + fov_deg, -10.0, 10.0)


func _process(delta: float) -> void:
	var k := 1.0 - exp(-10.0 * delta)
	var crouched := stance == Stance.CROUCH
	_crouch_lerp = lerpf(_crouch_lerp, 1.0 if crouched else 0.0, 1.0 - exp(-8.0 * delta))
	_cam_height = lerpf(cam_height_stand, cam_height_crouch, _crouch_lerp)
	_down_lerp = lerpf(_down_lerp, 1.0 if is_downed else 0.0, 1.0 - exp(-6.0 * delta))
	_cam_height = lerpf(_cam_height, 0.75, _down_lerp)

	_update_name_tag()

	# Spring-damped camera feel (visual only: never writes to look_yaw / look_pitch).
	_cam_punch_vel += (-180.0 * _cam_punch - 22.0 * _cam_punch_vel) * delta
	_cam_punch += _cam_punch_vel * delta
	_cam_roll_vel += (-160.0 * _cam_roll - 20.0 * _cam_roll_vel) * delta
	_cam_roll += _cam_roll_vel * delta
	_fov_kick = lerpf(_fov_kick, 0.0, 1.0 - exp(-12.0 * delta))
	_land_dip = lerpf(_land_dip, 0.0, 1.0 - exp(-11.0 * delta))

	cam_yaw.rotation.y = look_yaw + combat.view_offset.x + _cam_punch.x
	cam_pitch.rotation.x = clampf(look_pitch + combat.view_offset.y + _cam_punch.y,
		deg_to_rad(-85.0), deg_to_rad(85.0))
	camera.rotation.z = _cam_roll

	# Crouch-aiming pops your head up so you can see (and shoot) over low cover.
	var pop := 0.2 if (crouched and is_aiming) else 0.0
	_pop_lerp = lerpf(_pop_lerp, pop, 1.0 - exp(-10.0 * delta))
	cam_yaw.position.y = _cam_height + _pop_lerp + _land_dip

	var base_fov := float(_setting("fov_normal", fov_normal))
	var fov_scale := base_fov / maxf(fov_normal, 1.0)
	var weapon_aim_fov := combat.weapon().aim_fov * fov_scale if combat else fov_aim * fov_scale
	var want_fov := weapon_aim_fov if is_aiming else ((base_fov + (fov_sprint - fov_normal)) if is_sprinting else base_fov)
	want_fov += _fov_kick

	var want_dist := cam_distance_aim if is_aiming else cam_distance
	var want_shoulder := (cam_shoulder_aim if is_aiming else cam_shoulder) * shoulder_side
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
	amp *= clampf(float(_setting("head_bob_scale", 1.0)), 0.0, 2.0)
	camera.position.y = lerpf(camera.position.y, absf(sin(_bob_time)) * amp, k)
	camera.position.x = lerpf(camera.position.x, sin(_bob_time * 0.5) * amp * 0.6, k)

	if audio_listener:
		audio_listener.global_basis = camera.global_basis
		if camera.current and not audio_listener.is_current():
			audio_listener.make_current()
			_sync_audio_listener()


## Where the camera is looking (for the crosshair and, next step, for shooting).
func aim_ray(length: float = 200.0) -> Dictionary:
	var from := camera.global_position
	var to := from - camera.global_basis.z * length
	var q := PhysicsRayQueryParameters3D.create(from, to, Hitbox.SHOT_MASK)
	q.collide_with_areas = true
	q.exclude = own_rids()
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
	# The dead can't be hit, and their bodies don't stop bullets.
	var layer := 0 if is_dead else Hitbox.LAYER_HITBOX
	for h in hitboxes:
		h.collision_layer = layer
	var crouched := stance == Stance.CROUCH
	var popped := crouched and is_aiming  # popping up over cover exposes you
	var body_shape := (hitboxes[0].get_child(0) as CollisionShape3D).shape as CapsuleShape3D
	hitboxes[0].transform = Transform3D()
	hitboxes[1].position = Vector3.ZERO
	if is_downed:
		# Crawling: the body lies along the ground, legs trailing behind.
		var yaw := Basis(Vector3.UP, body.rotation.y)
		body_shape.height = 1.2
		hitboxes[0].transform = Transform3D(yaw * Basis(Vector3.RIGHT, PI / 2), Vector3(0, 0.3, 0) + yaw * Vector3(0, 0, 0.3))
		hitboxes[1].position = Vector3(0, 0.58, 0) + yaw * Vector3(0, 0, -0.07)
	elif not crouched:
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
	return soldier.muzzle.global_position


func _on_died(_from: Node) -> void:
	is_dead = true
	is_downed = false  # finished while down: no longer "down", just out
	is_aiming = false
	is_sprinting = false
	_aim_toggled = false
	_sprint_toggled = false
	if multiplayer.is_server() and is_inside_tree():
		var m := get_tree().get_first_node_in_group("match") as Match
		if m == null or not (m.phase in [Match.Phase.ROUND_OVER, Match.Phase.MATCH_OVER]):
			_supply_serial += 1
			var drop_name := "Supply_%s_%d" % [name, _supply_serial]
			var drop := ThrowableRef.spawn_supply(combat.world_parent(), global_position, drop_name, true)
			if drop and Net.is_online():
				rpc("_rpc_spawn_supply", drop.global_position, drop_name)


func revive_full() -> void:
	health.reset()
	combat.refill()
	is_dead = false
	if stance == Stance.CROUCH:
		_set_stance(Stance.STAND)


func _on_revived() -> void:
	is_dead = false
	is_downed = health.downed


# --- network messages ------------------------------------------------------------
# "any_peer" lets the host call these on a player it doesn't own; each one
# checks who actually sent it.

func sync_health_to(peer_id: int) -> void:
	if multiplayer.is_server() and Net.is_online():
		rpc_id(peer_id, "_rpc_health_state", health.hp, health.dead, health.downed)


func sync_net_loadout() -> void:
	if combat == null or combat.weapons.size() < 2:
		return
	var p_idx := WeaponData.index_of_primary(combat.weapons[0].id)
	var s_idx := WeaponData.index_of_secondary(combat.weapons[1].id)
	var t_idx := 1 if combat.tactical_id == &"frag" else 0
	net_loadout = p_idx + 8 * s_idx + 64 * t_idx
	_applied_loadout = net_loadout


func _apply_net_loadout(packed: int) -> void:
	_applied_loadout = packed
	var p_idx := packed % 8
	var s_idx := (packed / 8) % 8
	var t_idx := (packed / 64) % 8
	var primaries := WeaponData.primaries()
	var secondaries := WeaponData.secondaries()
	var p_id := primaries[clampi(p_idx, 0, primaries.size() - 1)].id
	var s_id := secondaries[clampi(s_idx, 0, secondaries.size() - 1)].id
	var t_id := &"frag" if t_idx == 1 else &"smoke"
	combat.set_loadout(p_id, s_id, t_id)


func set_loadout(primary_id: Variant, secondary_id: Variant, tact_id: Variant = &"smoke") -> void:
	if combat == null:
		return
	combat.set_loadout(StringName(str(primary_id)), StringName(str(secondary_id)), StringName(str(tact_id)))


func request_loadout(primary_id: StringName, secondary_id: StringName, tact_id: StringName = &"smoke") -> void:
	set_loadout(primary_id, secondary_id, tact_id)
	if not multiplayer.is_server() and Net.is_online():
		rpc_id(1, "_rpc_request_loadout", primary_id, secondary_id, tact_id)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_loadout(primary_id: StringName, secondary_id: StringName, tact_id: StringName) -> void:
	if not multiplayer.is_server() or multiplayer.get_remote_sender_id() != get_multiplayer_authority():
		return
	combat.set_loadout(primary_id, secondary_id, tact_id)


func next_spawn_seq() -> int:
	_next_seq_id = maxi(_next_seq_id + 1, net_spawn_seq + 1)
	_expected_spawn_seq = _next_seq_id
	return _next_seq_id


func _broadcast_health() -> void:
	if _suppress_health_broadcast:
		return
	if multiplayer.is_server() and Net.is_online():
		rpc("_rpc_health_state", health.hp, health.dead, health.downed)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_health_state(hp: float, dead: bool, downed: bool) -> void:
	if multiplayer.get_remote_sender_id() != 1:
		return
	health.apply_state(hp, dead, downed)


func send_damage_cue(from_pos: Vector3, amount: float, is_head: bool) -> void:
	var owner_id := get_multiplayer_authority()
	if owner_id == multiplayer.get_unique_id() or not Net.is_online():
		_apply_damage_cue(from_pos, amount, is_head)
	else:
		rpc_id(owner_id, "_rpc_damage_cue", from_pos, amount, is_head)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_damage_cue(from_pos: Vector3, amount: float, is_head: bool) -> void:
	if multiplayer.get_remote_sender_id() != 1:
		return
	_apply_damage_cue(from_pos, amount, is_head)


func _apply_damage_cue(from_pos: Vector3, amount: float, is_head: bool) -> void:
	if is_local or camera.current:
		var local_dir := cam_yaw.global_basis.inverse() * (from_pos - global_position)
		local_dir.y = 0.0
		var side := clampf(-local_dir.normalized().x, -1.0, 1.0) if local_dir.length_squared() > 0.001 else 0.0
		var s := clampf(amount / 40.0, 0.4, 2.0)
		add_camera_kick(-1.4 * s, randf_range(-1.0, 1.0) * s, side * 3.5 * s, 2.0 * s)
	if soldier and soldier.has_method("on_hit"):
		var dir_local := Vector3.BACK
		var delta_w := from_pos - global_position
		if delta_w.length_squared() > 0.001:
			dir_local = (global_basis.inverse() * delta_w).normalized()
		soldier.call("on_hit", dir_local, is_head)
	_call_audio(&"play_player_state", [global_position, &"hurt", clampf(amount / 40.0, 0.25, 1.5)])
	health.damage_cue.emit(from_pos, amount, is_head)


## Client -> host: "I fired from here in this direction."
@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_shot(origin: Vector3, dir: Vector3, weapon_index: int) -> void:
	if not multiplayer.is_server() or multiplayer.get_remote_sender_id() != get_multiplayer_authority():
		return
	if is_dead or is_downed or frozen or origin.distance_to(global_position) > 3.0 or not dir.is_normalized():
		return  # ignore impossible shots
	combat.server_resolve_shot(origin, dir, weapon_index)


## Host -> shooter: "you hit someone."
@rpc("any_peer", "call_remote", "reliable")
func _rpc_hit_confirm(is_head: bool, killed: bool) -> void:
	if multiplayer.get_remote_sender_id() == 1:
		combat.hit_confirmed.emit(is_head, killed)


## Host -> everyone else: draw this player's shot.
@rpc("any_peer", "call_remote", "unreliable")
func _rpc_shot_fx(end: Vector3, normal: Vector3, impact: int, weapon_index: int,
		is_head: bool, surface: StringName, exit_pos: Vector3) -> void:
	if multiplayer.get_remote_sender_id() != 1:
		return
	combat.play_remote_shot_fx(end, normal, impact, weapon_index, is_head, surface, exit_pos)


## Client -> host: "I finished using a health kit."
@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_heal(amount: float) -> void:
	if not multiplayer.is_server() or multiplayer.get_remote_sender_id() != get_multiplayer_authority():
		return
	if not health.is_up() or frozen:
		return
	health.heal(minf(amount, combat.heal_amount))


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_throw(origin: Vector3, vel: Vector3, kind: StringName) -> void:
	if not multiplayer.is_server() or multiplayer.get_remote_sender_id() != get_multiplayer_authority():
		return
	if is_dead or is_downed or frozen or origin.distance_to(global_position) > 3.0:
		return
	combat.server_spawn_throwable(origin, vel, kind)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_spawn_throwable(origin: Vector3, vel: Vector3, kind: StringName) -> void:
	if multiplayer.get_remote_sender_id() != 1:
		return
	ThrowableRef.spawn(combat.world_parent(), kind, origin, vel, self, false)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_melee(origin: Vector3, dir: Vector3) -> void:
	if not multiplayer.is_server() or multiplayer.get_remote_sender_id() != get_multiplayer_authority():
		return
	if is_dead or is_downed or frozen or origin.distance_to(global_position) > 3.0 or not dir.is_normalized():
		return
	combat.server_resolve_melee(origin, dir)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_ping(pos: Vector3, kind: int) -> void:
	if not multiplayer.is_server() or multiplayer.get_remote_sender_id() != get_multiplayer_authority():
		return
	if is_dead:
		return
	server_ping(pos, kind)


func server_ping(pos: Vector3, kind: int) -> void:
	if Net.is_online():
		for n in get_tree().get_nodes_in_group("players"):
			var p := n as Player
			if p == null or (team >= 0 and p.team != team):
				continue
			var pid := p.get_multiplayer_authority()
			if pid == 1 and p.is_local:
				_deliver_team_ping(display_name, pos, kind, team)
			elif pid > 1:
				rpc_id(pid, "_rpc_team_ping", display_name, pos, kind, team)
	else:
		_deliver_team_ping(display_name, pos, kind, team)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_team_ping(sender_name: String, pos: Vector3, kind: int, team_id: int) -> void:
	if multiplayer.get_remote_sender_id() != 1:
		return
	_deliver_team_ping(sender_name, pos, kind, team_id)


func _deliver_team_ping(sender_name: String, pos: Vector3, kind: int, team_id: int) -> void:
	team_ping.emit(sender_name, pos, kind, team_id)
	if Fx.has_method("ping_marker"):
		Fx.call("ping_marker", pos, kind, sender_name)
	var audio := get_node_or_null("/root/Audio")
	if audio and audio.has_method("play_match_cue"):
		audio.call("play_match_cue", &"ping")
	elif audio and audio.has_method("play_ping"):
		_call_audio(&"play_ping", [pos, kind])
	for h in get_tree().get_nodes_in_group("hud"):
		if h.has_method("show_ping"):
			h.call("show_ping", sender_name, pos, kind)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_spawn_supply(pos: Vector3, drop_name: String) -> void:
	if multiplayer.get_remote_sender_id() != 1:
		return
	var drop := ThrowableRef.spawn_supply(combat.world_parent(), pos, drop_name, false)
	if drop:
		drop.global_position = pos


@rpc("any_peer", "call_remote", "reliable")
func _rpc_despawn_supply(drop_name: String) -> void:
	if multiplayer.get_remote_sender_id() != 1:
		return
	for n in get_tree().get_nodes_in_group("supply_drops"):
		if str(n.name) == drop_name and is_instance_valid(n):
			n.queue_free()


@rpc("any_peer", "call_remote", "reliable")
func _rpc_supply_pickup() -> void:
	if multiplayer.get_remote_sender_id() != 1:
		return
	combat.apply_supply_drop()


## Host -> owner: put your player back at this spawn point.
@rpc("any_peer", "call_local", "reliable")
func respawn_at(pos: Vector3, yaw: float, seq: int = -1) -> void:
	if multiplayer.get_remote_sender_id() not in [0, 1]:
		return
	if seq >= 0:
		if seq < net_spawn_seq:
			return
		net_spawn_seq = seq
	else:
		net_spawn_seq += 1
	_expected_spawn_seq = net_spawn_seq
	_last_puppet_spawn_seq = net_spawn_seq
	global_position = pos
	velocity = Vector3.ZERO
	net_pos = pos
	net_vel = Vector3.ZERO
	look_yaw = yaw
	look_pitch = 0.0
	body.rotation.y = yaw
	net_body_yaw = yaw
	interact_progress = 0.0
	interact_target = null
	interact_kind = ""
	_cam_punch = Vector2.ZERO
	_cam_punch_vel = Vector2.ZERO
	_cam_roll = 0.0
	_cam_roll_vel = 0.0
	_fov_kick = 0.0
	_land_dip = 0.0
	_aim_toggled = false
	_sprint_toggled = false
	combat.refill()
	if stance == Stance.CROUCH:
		_set_stance(Stance.STAND)


# --- downed, revive and finish -----------------------------------------------------

func _on_went_down(_from: Node) -> void:
	is_downed = true
	is_aiming = false
	is_sprinting = false
	interact_progress = 0.0
	if stance == Stance.STAND:
		_set_stance(Stance.CROUCH)


func _on_got_up() -> void:
	is_downed = false


func _update_interact(delta: float) -> void:
	var target := _find_interact_target() if (input.interact and health.is_up()) else null
	if target == null or target != interact_target:
		interact_progress = 0.0
	interact_target = target
	if target == null:
		interact_kind = ""
		return
	interact_kind = "revive" if (team >= 0 and target.team == team) else "finish"
	interact_progress += delta
	if interact_progress >= interact_duration():
		interact_progress = 0.0
		if multiplayer.is_server():
			server_interact(target, interact_kind)
		else:
			rpc_id(1, "_rpc_request_interact", str(target.name), interact_kind)


func interact_duration() -> float:
	return REVIVE_TIME if interact_kind == "revive" else FINISH_TIME


func _find_interact_target() -> Player:
	var best: Player = null
	var best_d := INTERACT_RANGE
	for n in get_tree().get_nodes_in_group("players"):
		var p := n as Player
		if p == self or not p.health.downed:
			continue
		var d := p.global_position.distance_to(global_position)
		if d < best_d:
			best = p
			best_d = d
	return best


## Host only: carry out a finished revive / finish.
func server_interact(target: Player, kind: String) -> void:
	var m := get_tree().get_first_node_in_group("match") as Match
	if m != null and m.phase != Match.Phase.LIVE:
		return
	if not is_instance_valid(target) or not target.health.downed or not health.is_up():
		return
	if target.global_position.distance_to(global_position) > INTERACT_RANGE + 0.6:
		return
	var same_team := team >= 0 and target.team == team
	if kind == "revive" and same_team:
		target.health.revive_from_downed(REVIVE_HP)
		_match_event("%s revived %s" % [display_name, target.display_name])
		_match_hit_event("revive", target)
	elif kind == "finish" and not same_team:
		target.health.kill(self)
		_match_event("%s finished %s" % [display_name, target.display_name])
		_match_hit_event("finish", target)


func _match_event(text: String) -> void:
	var m := get_tree().get_first_node_in_group("match")
	if m:
		m.call("announce_event", text)


func _match_hit_event(kind: String, target: Player) -> void:
	var m := get_tree().get_first_node_in_group("match")
	if m and m.has_method("record_hit_event"):
		m.call("record_hit_event", kind, self, target)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_interact(target_name: String, kind: String) -> void:
	if not multiplayer.is_server() or multiplayer.get_remote_sender_id() != get_multiplayer_authority():
		return
	var target := get_parent().get_node_or_null(target_name) as Player
	if target:
		server_interact(target, kind)


# --- team look ---------------------------------------------------------------------

const TEAM_COLORS := [Color(0.42, 0.52, 0.6), Color(0.62, 0.36, 0.24)]

func set_team(t: int) -> void:
	team = t
	soldier.set_team(t)


## Teammates get a name over their head (red "DOWN" when they need a revive).
## Enemies get nothing: you have to spot them.
func _update_name_tag() -> void:
	var local := get_tree().get_first_node_in_group("local_player") as Player
	var want_tag := local != null and local != self and team >= 0 and local.team == team \
		and not is_dead and not camera.current
	if want_tag and _name_tag == null:
		_name_tag = Label3D.new()
		_name_tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		_name_tag.no_depth_test = true
		_name_tag.fixed_size = true
		_name_tag.pixel_size = 0.0012
		_name_tag.font_size = 28
		_name_tag.outline_size = 8
		add_child(_name_tag)
	if _name_tag:
		_name_tag.visible = want_tag
		if want_tag:
			_name_tag.position.y = 1.0 if is_downed else 2.05
			_name_tag.text = ("DOWN  " + display_name) if is_downed else display_name
			_name_tag.modulate = Color(0.95, 0.35, 0.3) if is_downed else Color(0.85, 0.9, 0.95)


func _setting(prop: String, default_val: Variant) -> Variant:
	var s := get_node_or_null("/root/Settings")
	if s != null and prop in s:
		return s.get(prop)
	return default_val


func set_audio_listener_active(active: bool) -> void:
	if audio_listener == null:
		return
	if active:
		audio_listener.make_current()
		_sync_audio_listener()
	else:
		audio_listener.clear_current()


func _sync_audio_listener() -> void:
	var audio := get_node_or_null("/root/Audio")
	if audio == null:
		return
	for mname in ["set_active_listener", "set_listener", "activate_listener", "bind_listener"]:
		if audio.has_method(mname):
			audio.call(mname, audio_listener)
			return


func _call_audio(method: StringName, args: Array) -> void:
	var audio := get_node_or_null("/root/Audio")
	if audio == null or not audio.has_method(method):
		return
	var argc := args.size()
	for info in audio.get_method_list():
		if info.name == String(method):
			argc = mini(args.size(), info.args.size())
			break
	audio.callv(method, args.slice(0, argc))
