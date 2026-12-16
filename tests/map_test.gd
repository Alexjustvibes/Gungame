extends Node3D
## Symmetric 2v2 map verification (Cinder Yard & Sluiceway):
##   Godot_console.exe --headless --path . res://tests/map_test.tscn --fixed-fps 60 [-- --map=yard|sluice]

const PLAYER_SCENE := preload("res://player/player.tscn")

var map: GameMap
var failures := 0


func _ready() -> void:
	var targets: Array[String] = []
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--map="):
			targets.append(a.trim_prefix("--map="))
	if targets.is_empty():
		for id in GameMap.map_ids():
			if id != "range":
				targets.append(id)

	for id in targets:
		await _run_map(id)

	print("\nRESULT: %s (%d failure(s))" % ["ALL PASS" if failures == 0 else "FAIL", failures])
	get_tree().quit(failures)


func _run_map(map_id: String) -> void:
	var info := GameMap.map_info(map_id)
	print("\n=== MAP: %s (%s) ===" % [info.name, map_id])
	map = GameMap.create_map(map_id)
	add_child(map)
	var probe := 0
	var nav_rid := get_world_3d().navigation_map
	while (NavigationServer3D.map_get_iteration_id(nav_rid) == 0 \
			or _path(map.spawn_point(0, 0)[0], map.spawn_point(1, 0)[0]).is_empty()) and probe < 300:
		await get_tree().physics_frame
		probe += 1
	while map.cover_nodes.is_empty() and probe < 320:
		await get_tree().physics_frame
		probe += 1
	await _run(map_id)
	map.queue_free()
	map = null
	await _ticks(4)


func _ticks(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func _check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s  %s" % ["PASS" if ok else "FAIL", name, ("(%s)" % detail) if detail != "" else ""])
	if not ok:
		failures += 1


func _clear(a: Vector3, b: Vector3) -> bool:
	var q := PhysicsRayQueryParameters3D.create(a, b, Hitbox.LAYER_WORLD)
	return get_world_3d().direct_space_state.intersect_ray(q).is_empty()


func _path(from: Vector3, to: Vector3) -> PackedVector3Array:
	return NavigationServer3D.map_get_path(get_world_3d().navigation_map, from, to, true)


func _length(path: PackedVector3Array) -> float:
	var l := 0.0
	for i in range(1, path.size()):
		l += path[i - 1].distance_to(path[i])
	return l


func _run(map_id: String) -> void:
	# --- fairness: everything mirrored ---
	var bodies := map.get_children().filter(func(c): return c is StaticBody3D)
	var unmatched := []
	var bad_shapes := 0
	for b in bodies:
		var col := b.get_child(1) as CollisionShape3D
		if col == null or not (col.shape is BoxShape3D):
			bad_shapes += 1
			continue
		var size: Vector3 = (col.shape as BoxShape3D).size
		var want := GameMap.mirror(b.position)
		var found := false
		for o in bodies:
			var ocol := o.get_child(1) as CollisionShape3D
			if ocol == null or not (ocol.shape is BoxShape3D):
				continue
			var osize: Vector3 = (ocol.shape as BoxShape3D).size
			if o.position.distance_to(want) < 0.01 and osize.distance_to(size) < 0.01 \
					and absf(o.rotation.z + b.rotation.z) < 0.001 \
					and absf(o.rotation.x + b.rotation.x) < 0.001:
				found = true
				break
		if not found:
			unmatched.append(b.position)
	_check("[%s] both halves are mirror images (fair for both teams)" % map_id,
		map.is_symmetric() and bad_shapes == 0 and unmatched.is_empty(),
		"%d solid pieces, bad_shapes %d, unmatched %s" % [bodies.size(), bad_shapes, unmatched])
	var spawns_mirrored := true
	for s in 2:
		var a: Array = map.spawn_point(0, s)
		var b: Array = map.spawn_point(1, s)
		if GameMap.mirror(a[0]).distance_to(b[0]) > 0.01:
			spawns_mirrored = false
	_check("[%s] spawns are mirror twins" % map_id, spawns_mirrored)

	# --- no spawn can see the other ---
	var seen := 0
	var rays := 0
	var example := ""
	for x0 in range(-6, 7):
		for z0 in [21.0, 22.5, 24.0, 25.5, 26.5]:
			for h0 in [1.0, 1.6]:
				for x1 in range(-6, 7, 2):
					for z1 in [-21.0, -24.0, -26.0]:
						var a := Vector3(x0, h0, z0)
						var b := Vector3(x1, 1.6, z1)
						rays += 1
						if _clear(a, b):
							seen += 1
							example = "%s -> %s" % [a, b]
	_check("[%s] no line of sight between the two spawn areas" % map_id, seen == 0,
		"%d of %d lines clear %s" % [seen, rays, example])

	var vantages := map.vantage_points()
	var vantage_seen := 0
	var vantage_example := []
	for vp in vantages:
		for x1 in [-5, -3, -1, 1, 3, 5]:
			for z1 in [-21.0, -24.0, -26.0]:
				if _clear(vp, Vector3(x1, 1.6, z1)):
					vantage_seen += 1
					vantage_example.append("%s->(%d,%d)" % [vp.snapped(Vector3.ONE * 0.1), x1, z1])
	_check("[%s] vantage points cannot see into enemy spawn" % map_id, vantage_seen == 0,
		"%d clear %s" % [vantage_seen, vantage_example.slice(0, 3)])

	# --- you can get everywhere ---
	var ash: Vector3 = map.spawn_point(0, 0)[0]
	var places := map.area_targets()
	var bad := []
	for name in places:
		var goal: Vector3 = places[name]
		var p := _path(ash, goal)
		var end: Vector3 = p[p.size() - 1] if not p.is_empty() else Vector3.INF
		if p.is_empty() or Vector2(end.x - goal.x, end.z - goal.z).length() > 0.6 or absf(end.y - goal.y) > 0.8:
			bad.append("%s (ends %s)" % [name, p[p.size() - 1] if not p.is_empty() else "none"])
	_check("[%s] bots can path from spawn to every area" % map_id, bad.is_empty(), ", ".join(bad))
	var direct := _length(_path(ash, map.spawn_point(1, 0)[0]))
	_check("[%s] spawn to spawn is a sensible walk (45-75 m)" % map_id,
		direct > 45.0 and direct < 75.0, "%.0f m" % direct)

	# Three different ways across: forcing a route through left, middle and right.
	var lanes := map.route_waypoints()
	var lane_info := []
	var lanes_ok := lanes.size() >= 3
	for name in lanes:
		var via: Vector3 = lanes[name]
		var l := _length(_path(ash, via)) + _length(_path(via, map.spawn_point(1, 0)[0]))
		lane_info.append("%s %.0f m" % [name, l])
		lanes_ok = lanes_ok and l < direct * 1.45
	_check("[%s] three routes across, none much longer than quickest" % map_id, lanes_ok, ", ".join(lane_info))

	# --- cover is never far away + cover_nodes metadata ---
	var samples := 0
	var near := 0
	var hx := int(map.half_extents.x) - 1
	var hz := int(map.half_extents.y) - 1
	for x in range(-hx, hx + 1, 4):
		for z in range(-hz, hz + 1, 4):
			var g := NavigationServer3D.map_get_closest_point(get_world_3d().navigation_map, Vector3(x, 0, z))
			if g.y > 0.8 or Vector2(g.x - x, g.z - z).length() > 1.0:
				continue
			samples += 1
			for c in map.cover_points:
				if c.distance_to(Vector3(x, 0, z)) < 6.0:
					near += 1
					break
	_check("[%s] cover within 6 m of almost everywhere" % map_id,
		near >= samples * 0.9, "%d of %d spots, %d cover spots" % [near, samples, map.cover_points.size()])

	var valid_classes := true
	var peek_count := 0
	var elevated_count := 0
	for cn in map.cover_nodes:
		if not (cn.height_class in ["low", "mid", "tall"]):
			valid_classes = false
		if cn.pos.y > 0.8:
			elevated_count += 1
		if cn.peek_left != Vector3.INF or cn.peek_right != Vector3.INF:
			peek_count += 1
	_check("[%s] cover_nodes metadata valid with elevated & peek spots" % map_id,
		not map.cover_nodes.is_empty() and valid_classes and peek_count > 0 and elevated_count > 0,
		"%d nodes, %d with peeks, %d elevated" % [map.cover_nodes.size(), peek_count, elevated_count])

	var zones_ok := map.zone_name(map.spawn_point(0, 0)[0]) == "ASH Spawn" \
		and map.zone_name(map.spawn_point(1, 0)[0]) == "RUST Spawn"
	_check("[%s] tactical zone_name() returns valid callouts" % map_id, zones_ok)

	# --- a real player can walk the routes (ramps, doors, gaps) ---
	for name in map.walk_targets():
		var took := await _walk(ash, places[name])
		_check("[%s] a player can walk from spawn to %s" % [map_id, name],
			took >= 0.0, "%.1f s" % took if took >= 0.0 else "didn't arrive")


## Walks a fresh player along the bot path to goal, steering like a stick. Returns seconds or -1.
func _walk(from: Vector3, goal: Vector3) -> float:
	var p: Player = PLAYER_SCENE.instantiate()
	p.is_local = false
	p.position = from
	add_child(p)
	await _ticks(3)
	var path := _path(from, goal)
	var i := 0
	var t := 0
	var result := -1.0
	while t < 60 * 40:
		while i < path.size() and Vector2(path[i].x - p.global_position.x, path[i].z - p.global_position.z).length() < 0.5:
			i += 1
		if i >= path.size():
			if p.global_position.distance_to(goal) < 1.0:
				result = t / 60.0
			else:
				print("  walk missed: goal=%s end_pos=%s" % [goal, p.global_position])
			break
		var d := Vector3(path[i].x - p.global_position.x, 0, path[i].z - p.global_position.z).normalized()
		var inp := PlayerInput.new()
		inp.look = Vector2(-wrapf(atan2(-d.x, -d.z) - p.look_yaw, -PI, PI), 0)
		var local := Basis(Vector3.UP, p.look_yaw).inverse() * d
		inp.move = Vector2(local.x, local.z)
		inp.sprint = true
		p.input = inp
		await get_tree().physics_frame
		t += 1
	p.queue_free()
	await _ticks(2)
	return result
