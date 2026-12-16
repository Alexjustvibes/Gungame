class_name Throwable
extends Node3D
## Tactical throwables and death supply drops (SmokeCanister, FragGrenade, SupplyDrop).

const COLLISION_RADIUS := 0.08

var vel := Vector3.ZERO
var thrower: Player = null
var authoritative := true
var _spawn_round := -1
var _spawn_phase := -1
var _match_ref: Node = null


func _ready() -> void:
	add_to_group("throwables")
	_match_ref = get_tree().get_first_node_in_group("match")
	if _match_ref:
		_spawn_round = int(_match_ref.get("round_num"))
		_spawn_phase = int(_match_ref.get("phase"))


func _check_round_reset() -> bool:
	if _match_ref == null or not is_instance_valid(_match_ref):
		return false
	var r := int(_match_ref.get("round_num"))
	var ph := int(_match_ref.get("phase"))
	if r != _spawn_round or (_spawn_phase != Match.Phase.LOBBY and ph == Match.Phase.LOBBY):
		queue_free()
		return true
	return false


func _step_ballistics(delta: float, kind: StringName, bounce_cd: float) -> float:
	var grav: float = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	vel.y -= grav * delta
	var step := vel * delta
	var dist := step.length()
	if dist < 0.0001:
		return maxf(bounce_cd - delta, 0.0)
	var dir := step / dist
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(global_position, global_position + dir * (dist + COLLISION_RADIUS), Hitbox.LAYER_WORLD)
	var hit := space.intersect_ray(q)
	if hit.has("position"):
		var n: Vector3 = hit.normal
		global_position = hit.position + n * COLLISION_RADIUS
		vel = vel.bounce(n)
		if n.y > 0.6:
			vel.y *= 0.42
			vel.x *= 0.68
			vel.z *= 0.68
			if vel.length() < 0.55:
				vel = Vector3.ZERO
		else:
			vel *= 0.55
		if bounce_cd <= 0.0 and vel.length() > 0.9:
			_call_audio(&"play_throwable", [global_position, kind, &"bounce"])
			return 0.12
	else:
		global_position += step
	if global_position.y < -25.0:
		queue_free()
	return maxf(bounce_cd - delta, 0.0)


func _call_audio(method: StringName, args: Array) -> void:
	var audio := get_node_or_null("/root/Audio")
	if audio == null or not audio.has_method(method):
		return
	var argc := args.size()
	for m in audio.get_method_list():
		if m.name == String(method):
			argc = mini(args.size(), m.args.size())
			break
	audio.callv(method, args.slice(0, argc))


static func spawn(parent: Node, kind: StringName, origin: Vector3, velocity: Vector3, owner_player: Player = null, is_auth := true) -> Throwable:
	if parent == null:
		return null
	var node: Throwable = FragGrenade.new() if kind == &"frag" else SmokeCanister.new()
	node.vel = velocity
	node.thrower = owner_player
	node.authoritative = is_auth
	parent.add_child(node)
	node.global_position = origin
	return node


static func spawn_supply(parent: Node, pos: Vector3, drop_name := "", is_auth := true) -> SupplyDrop:
	if parent == null:
		return null
	var drop := SupplyDrop.new()
	if drop_name != "":
		drop.name = drop_name
	drop.authoritative = is_auth
	parent.add_child(drop)
	var landed := pos + Vector3(0, 0.14, 0)
	if parent.get_viewport() != null and parent.is_inside_tree():
		var w3d := parent.get_viewport().find_world_3d()
		if w3d:
			var q := PhysicsRayQueryParameters3D.create(pos + Vector3(0, 0.6, 0), pos + Vector3(0, -4.0, 0), Hitbox.LAYER_WORLD)
			var hit := w3d.direct_space_state.intersect_ray(q)
			if hit.has("position"):
				landed = hit.position + Vector3(0, 0.14, 0)
	drop.global_position = landed
	return drop


static func clear_all(tree: SceneTree) -> void:
	if tree == null:
		return
	for g in ["throwables", "supply_drops", "smoke_volumes", "frag_dangers"]:
		for n in tree.get_nodes_in_group(g):
			if is_instance_valid(n):
				n.queue_free()


class SmokeCanister extends Throwable:
	var radius := 6.0
	var active := false

	var _fuse := 1.1
	var _duration := 9.0
	var _bounce_cd := 0.0
	var _mesh: MeshInstance3D

	func _ready() -> void:
		super()
		_mesh = MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.045
		cyl.bottom_radius = 0.045
		cyl.height = 0.16
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.32, 0.36, 0.34)
		mat.roughness = 0.6
		cyl.material = mat
		_mesh.mesh = cyl
		add_child(_mesh)

	func _physics_process(delta: float) -> void:
		if _check_round_reset():
			return
		if vel.length_squared() > 0.01:
			_bounce_cd = _step_ballistics(delta, &"smoke", _bounce_cd)
			if _mesh:
				_mesh.rotate_x(delta * 8.0)
				_mesh.rotate_z(delta * 5.0)
		if not active:
			_fuse -= delta
			if _fuse <= 0.0:
				_pop()
		else:
			_duration -= delta
			if _duration <= 0.0:
				queue_free()

	func _pop() -> void:
		active = true
		add_to_group("smoke_volumes")
		if Fx.has_method("smoke_cloud"):
			Fx.call("smoke_cloud", global_position, radius, _duration)
		_call_audio(&"play_throwable", [global_position, &"smoke", &"pop"])


class FragGrenade extends Throwable:
	var radius := 5.5
	var max_damage := 85.0
	var fuse := 2.2

	var _bounce_cd := 0.0
	var _mesh: MeshInstance3D

	func _ready() -> void:
		super()
		add_to_group("frag_dangers")
		_mesh = MeshInstance3D.new()
		var sph := SphereMesh.new()
		sph.radius = 0.065
		sph.height = 0.14
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.24, 0.29, 0.2)
		mat.roughness = 0.75
		sph.material = mat
		_mesh.mesh = sph
		add_child(_mesh)

	func _physics_process(delta: float) -> void:
		if _check_round_reset():
			return
		if vel.length_squared() > 0.01:
			_bounce_cd = _step_ballistics(delta, &"frag", _bounce_cd)
			if _mesh:
				_mesh.rotate_x(delta * 10.0)
				_mesh.rotate_y(delta * 6.0)
		fuse -= delta
		if fuse <= 0.0:
			_detonate()

	func _detonate() -> void:
		if Fx.has_method("explosion"):
			Fx.call("explosion", global_position, radius)
		_call_audio(&"play_throwable", [global_position, &"frag", &"explode"])
		if authoritative and multiplayer.is_server():
			_apply_radial_damage()
		queue_free()

	func _apply_radial_damage() -> void:
		if _match_ref != null and is_instance_valid(_match_ref):
			var ph := int(_match_ref.get("phase"))
			if ph in [Match.Phase.ROUND_OVER, Match.Phase.MATCH_OVER]:
				return
		var space := get_world_3d().direct_space_state
		var q := PhysicsShapeQueryParameters3D.new()
		var sphere := SphereShape3D.new()
		sphere.radius = radius
		q.shape = sphere
		q.transform = Transform3D(Basis(), global_position)
		q.collision_mask = Hitbox.LAYER_HITBOX
		q.collide_with_areas = true
		q.collide_with_bodies = false
		var hits := space.intersect_shape(q, 32)
		var seen_health := {}
		var blast_origin := global_position + Vector3(0, 0.15, 0)
		for entry in hits:
			var hb := entry.get("collider") as Hitbox
			if hb == null or hb.health == null or hb.health.dead:
				continue
			if seen_health.has(hb.health):
				continue
			var victim := hb.entity as Player
			var friendly := victim != null and thrower != null and victim != thrower \
				and thrower.team >= 0 and victim.team == thrower.team
			if friendly:
				continue
			var target_pt := victim.global_position + Vector3(0, 0.9 if not victim.is_downed else 0.45, 0) if victim else hb.global_position
			var d := global_position.distance_to(target_pt)
			if d > radius:
				continue
			var los := PhysicsRayQueryParameters3D.create(blast_origin, target_pt, Hitbox.LAYER_WORLD)
			if not space.intersect_ray(los).is_empty():
				if victim == null:
					continue
				var head_pt := victim.global_position + Vector3(0, 1.55, 0)
				var los2 := PhysicsRayQueryParameters3D.create(blast_origin, head_pt, Hitbox.LAYER_WORLD)
				if not space.intersect_ray(los2).is_empty():
					continue
			seen_health[hb.health] = true
			var dmg := max_damage * (1.0 - clampf(d / radius, 0.0, 1.0))
			if dmg <= 0.5:
				continue
			var was_downed := hb.health.downed
			hb.health.take_damage(dmg, false, thrower)
			var killed := hb.health.dead or (hb.health.downed and not was_downed)
			if victim:
				_report_frag_hit(victim, was_downed, dmg, killed)
				victim.send_damage_cue(global_position, dmg, false)
			if is_instance_valid(thrower) and victim != thrower:
				var shooter := thrower.get_multiplayer_authority()
				if shooter == multiplayer.get_unique_id():
					thrower.combat.hit_confirmed.emit(false, killed)
				elif Net.is_online():
					thrower.rpc_id(shooter, "_rpc_hit_confirm", false, killed)

	func _report_frag_hit(victim: Player, was_downed: bool, dmg: float, killed: bool) -> void:
		if _match_ref == null or not is_instance_valid(_match_ref):
			return
		if is_instance_valid(thrower) and _match_ref.has_method("record_damage"):
			_match_ref.call("record_damage", thrower, victim, dmg, false)
		var attacker_name := thrower.display_name if is_instance_valid(thrower) else "Frag"
		var text := ""
		if victim.health.dead and was_downed:
			text = "%s finished %s" % [attacker_name, victim.display_name]
		elif victim.health.dead:
			text = "%s killed %s" % [attacker_name, victim.display_name]
		elif victim.health.downed and not was_downed:
			text = "%s downed %s" % [attacker_name, victim.display_name]
		if text == "":
			return
		if _match_ref.has_method("record_hit_event"):
			_match_ref.call("record_hit_event", thrower, victim, was_downed, "frag", false)
		elif _match_ref.has_method("announce_feed"):
			var kind := "finish" if (victim.health.dead and was_downed) else ("kill" if victim.health.dead else "down")
			_match_ref.call("announce_feed", kind, thrower, victim, "frag", false)
		if _match_ref.has_method("announce_event"):
			_match_ref.call("announce_event", text)


class SupplyDrop extends Throwable:
	const PICKUP_RADIUS := 1.4

	var _t := 0.0
	var _arm_delay := 0.25
	var _lifetime := 35.0
	var _picked := false
	var _visual: Node3D

	func _ready() -> void:
		super()
		add_to_group("supply_drops")
		_visual = Node3D.new()
		add_child(_visual)
		var box := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.38, 0.22, 0.26)
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.28, 0.34, 0.24)
		mat.roughness = 0.75
		bm.material = mat
		box.mesh = bm
		_visual.add_child(box)
		var strap := MeshInstance3D.new()
		var sm := BoxMesh.new()
		sm.size = Vector3(0.4, 0.05, 0.1)
		var smat := StandardMaterial3D.new()
		smat.albedo_color = Color(0.85, 0.72, 0.28)
		smat.roughness = 0.5
		sm.material = smat
		strap.mesh = sm
		strap.position.y = 0.1
		_visual.add_child(strap)

	func _process(delta: float) -> void:
		_t += delta
		if _visual:
			_visual.rotation.y += delta * 1.4
			_visual.position.y = sin(_t * 3.0) * 0.04

	func _physics_process(delta: float) -> void:
		if _check_round_reset() or _picked:
			return
		_lifetime -= delta
		if _lifetime <= 0.0:
			queue_free()
			return
		_arm_delay = maxf(_arm_delay - delta, 0.0)
		if not authoritative or not multiplayer.is_server() or _arm_delay > 0.0:
			return
		for n in get_tree().get_nodes_in_group("players"):
			var p := n as Player
			if p == null or not p.health.is_up():
				continue
			if p.global_position.distance_to(global_position) <= PICKUP_RADIUS:
				_grant(p)
				return

	func _grant(p: Player) -> void:
		_picked = true
		p.combat.apply_supply_drop()
		if Net.is_online():
			var pid := p.get_multiplayer_authority()
			if pid > 1:
				p.rpc_id(pid, "_rpc_supply_pickup")
			p.rpc("_rpc_despawn_supply", str(name))
		_call_audio(&"play_pickup", [global_position])
		queue_free()
