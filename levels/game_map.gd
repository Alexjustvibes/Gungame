class_name GameMap
extends Node3D
## Base for every level: building blocks (boxes, walls with doors and windows),
## sky/fog/light, spawn points, the walkable-area mesh, zone callouts, and cover
## metadata for bots.
## A map overrides _make_geometry(), spawn_point(), team_area(), zone_name(),
## and half_extents.

## Spots next to waist-high-or-taller cover, on walkable ground (for bots).
var cover_points: Array[Vector3] = []
## Rich tactical cover metadata: {pos, normal, height_class, peek_left, peek_right}.
var cover_nodes: Array[Dictionary] = []
var nav_region: NavigationRegion3D
## How far the playable area goes from the centre (x, z).
var half_extents := Vector2(27, 27)

var mat_ground: StandardMaterial3D
var mat_concrete: StandardMaterial3D
var mat_wood: StandardMaterial3D
var mat_metal: StandardMaterial3D
var _cover_boxes: Array = []        # [position, size]
var _cover_candidates: Array = []   # [{spot, normal, top_y}]


func _ready() -> void:
	add_to_group("nav_source")
	add_to_group("map")
	_make_materials()
	_make_environment()
	_make_geometry()
	_bake_navigation()
	_make_cover_points()
	_filter_cover_points.call_deferred()


# --- map registry & factory -------------------------------------------------------------

static func map_ids() -> Array[String]:
	return ["yard", "sluice", "range"]


static func map_info(id: String) -> Dictionary:
	match id:
		"yard":
			return {
				"id": "yard",
				"name": "Cinder Yard",
				"subtitle": "Dusk Freight Depot",
				"description": "Derelict rail yard at dusk. Warehouse crossfire, brick offices, and long boxcar lanes.",
				"palette": [Color(0.27, 0.3, 0.35), Color(0.62, 0.54, 0.46), Color(0.38, 0.22, 0.15)],
			}
		"sluice":
			return {
				"id": "sluice",
				"name": "Sluiceway",
				"subtitle": "Misty Canal Lock",
				"description": "Cold concrete spillway at dawn. Elevated pipe levee, verdigris lock gates, and pump-house alley.",
				"palette": [Color(0.32, 0.42, 0.50), Color(0.68, 0.72, 0.70), Color(0.24, 0.38, 0.34)],
			}
		"range":
			return {
				"id": "range",
				"name": "Proving Ground",
				"subtitle": "Overcast Firing Range",
				"description": "Open ballistic range with cover lines, crawl culvert, and elevation ramp.",
				"palette": [Color(0.38, 0.42, 0.45), Color(0.55, 0.57, 0.55), Color(0.46, 0.45, 0.42)],
			}
		_:
			return map_info("yard")


static func create_map(id: String) -> GameMap:
	match id:
		"sluice":
			return Sluiceway.new()
		"range":
			return RangeMap.new()
		_:
			return CinderYard.new()


# --- to override -----------------------------------------------------------------------

func _make_geometry() -> void:
	pass


## [position, facing yaw] for a team's spawn slot (0 or 1).
func spawn_point(team: int, slot: int) -> Array:
	return [Vector3(0, 0.1, 0), 0.0]


## Middle of a team's home area (bots head for the enemy's when they know nothing).
func team_area(team: int) -> Vector3:
	return Vector3(0, 0, 20.0 if team == 0 else -20.0)


## Tactical zone callout for a world position.
func zone_name(pos: Vector3) -> String:
	if pos.z > half_extents.y * 0.7:
		return "ASH Spawn"
	if pos.z < -half_extents.y * 0.7:
		return "RUST Spawn"
	return "Mid"


## True for competitive maps built with 180-degree point symmetry.
func is_symmetric() -> bool:
	return false


## Mid-map waypoints representing distinct left, middle, and right routes.
func route_waypoints() -> Dictionary:
	return {}


## Elevated or exposed vantage spots that must not see into enemy spawn.
func vantage_points() -> Array[Vector3]:
	return []


## Named walkable positions across the map verified by map_test.
func area_targets() -> Dictionary:
	return {}


## Subset of area_targets() keys walked end-to-end by a real Player in map_test.
func walk_targets() -> Array[String]:
	var out: Array[String] = []
	for k in area_targets().keys():
		if out.size() < 4:
			out.append(k)
	return out


# --- look ----------------------------------------------------------------------------

func _make_materials() -> void:
	mat_ground = MapArt.pbr_material("cinder", Color(0.32, 0.30, 0.27), 1.0, 0.0, Vector3(0.28, 0.28, 0.28), true, &"dirt")
	mat_concrete = MapArt.pbr_material("concrete", Color(0.56, 0.55, 0.52), 0.95, 0.0, Vector3(0.4, 0.4, 0.4), true, &"concrete")
	mat_wood = MapArt.pbr_material("wood", Color(0.42, 0.32, 0.22), 0.92, 0.0, Vector3(0.45, 0.45, 0.45), true, &"wood")
	mat_metal = MapArt.pbr_material("corrugated_steel", Color(0.36, 0.39, 0.38), 0.58, 0.45, Vector3(0.5, 0.5, 0.5), true, &"metal")


func mat(color: Color, roughness: float, surface_tag := &"concrete") -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = roughness
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.set_meta("surface", surface_tag)
	return m


## Override to change the mood.
func _env_settings() -> Dictionary:
	return {"sky_top": Color(0.38, 0.42, 0.45), "sky_horizon": Color(0.62, 0.63, 0.6),
		"ground_horizon": Color(0.4, 0.39, 0.35), "ground_bottom": Color(0.15, 0.14, 0.12),
		"fog": Color(0.55, 0.57, 0.55), "fog_density": 0.012, "fog_aerial": 0.42,
		"ambient": 0.7, "sun_rot": Vector3(-38, -30, 0),
		"sun_color": Color(1.0, 0.95, 0.85), "sun_energy": 0.9, "sun_angle_max": 24.0,
		"saturation": 0.76, "contrast": 1.08, "glow_intensity": 0.35}


func _make_environment() -> void:
	var e := _env_settings()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = e.sky_top
	sky_mat.sky_horizon_color = e.sky_horizon
	sky_mat.ground_horizon_color = e.get("ground_horizon", Color(0.4, 0.39, 0.35))
	sky_mat.ground_bottom_color = e.get("ground_bottom", Color(0.15, 0.14, 0.12))
	sky_mat.sun_angle_max = e.get("sun_angle_max", 24.0)
	sky_mat.sun_curve = e.get("sun_curve", 0.16)
	var sky := Sky.new()
	sky.sky_material = sky_mat

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = e.ambient
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.ssao_enabled = true
	env.ssao_radius = 1.2
	env.ssao_intensity = 1.35
	env.glow_enabled = true
	env.glow_intensity = e.get("glow_intensity", 0.35)
	env.glow_strength = 0.75
	env.glow_bloom = 0.08
	env.glow_hdr_threshold = 1.05
	env.fog_enabled = true
	env.fog_light_color = e.fog
	env.fog_light_energy = e.get("fog_energy", 1.0)
	env.fog_density = e.fog_density
	env.fog_aerial_perspective = e.get("fog_aerial", 0.42)
	env.fog_sky_affect = e.get("fog_sky_affect", 0.65)
	env.adjustment_enabled = true
	env.adjustment_saturation = e.saturation
	env.adjustment_contrast = e.contrast

	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = e.sun_rot
	sun.light_color = e.sun_color
	sun.light_energy = e.sun_energy
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 115.0
	sun.shadow_bias = 0.03
	sun.shadow_normal_bias = 1.1
	add_child(sun)


# --- building blocks & symmetric helpers -----------------------------------------------

static func mirror(p: Vector3) -> Vector3:
	return Vector3(-p.x, p.y, -p.z)


static func mirror_rot(rot: Vector3) -> Vector3:
	return Vector3(rot.x, rot.y + PI, rot.z)


## A solid box you can collide with, shoot at and hide behind.
func box(pos: Vector3, size: Vector3, material: Material, rot_z := 0.0,
		provides_cover := true, surface := &"", rot_x := 0.0) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.position = pos
	body.rotation_degrees = Vector3(rot_x, 0.0, rot_z)
	var surf := surface if surface != &"" else _infer_surface(material)
	body.set_meta("surface", surf)
	var mesh := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	bm.material = material
	mesh.mesh = bm
	body.add_child(mesh)
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	col.shape = shape
	body.add_child(col)
	add_child(body)
	var bottom := pos.y - size.y * 0.5
	if provides_cover and maxf(size.x, size.z) >= 0.75 and size.y >= 0.9 \
			and size.x < 50.0 and size.z < 50.0 and bottom < 2.5 \
			and absf(rot_z) < 0.05 and absf(rot_x) < 0.05:
		_cover_boxes.append([pos, size])
	return body


func _infer_surface(material: Material) -> StringName:
	if material != null and material.has_meta("surface"):
		return material.get_meta("surface")
	if material == mat_wood:
		return &"wood"
	if material == mat_metal:
		return &"metal"
	if material == mat_ground:
		return &"dirt"
	return &"concrete"


## Looks only: no collision (stains, rails, markings).
func deco(pos: Vector3, size: Vector3, material: Material, rot := Vector3.ZERO) -> MeshInstance3D:
	var mesh := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	bm.material = material
	mesh.mesh = bm
	mesh.position = pos
	mesh.rotation_degrees = rot
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mesh)
	return mesh


func pair_box(pos: Vector3, size: Vector3, material: Material, rot_z := 0.0,
		provides_cover := true, surface := &"", rot_x := 0.0) -> Array[StaticBody3D]:
	var a := box(pos, size, material, rot_z, provides_cover, surface, rot_x)
	var b := box(mirror(pos), size, material, -rot_z, provides_cover, surface, -rot_x)
	return [a, b]


func pair_deco(pos: Vector3, size: Vector3, material: Material, rot := Vector3.ZERO) -> Array[MeshInstance3D]:
	var a := deco(pos, size, material, rot)
	var b := deco(mirror(pos), size, material, Vector3(-rot.x, rot.y, -rot.z))
	return [a, b]


## Practical light pair (shadows off so Mac/laptops stay fast).
func pair_light(pos: Vector3, color: Color, energy := 1.2, light_range := 10.0,
		spot_dir := Vector3.ZERO, spot_angle := 55.0) -> Array[Light3D]:
	var lights: Array[Light3D] = []
	for side in [0, 1]:
		var p := pos if side == 0 else mirror(pos)
		var l: Light3D
		if spot_dir != Vector3.ZERO:
			var sl := SpotLight3D.new()
			sl.spot_range = light_range
			sl.spot_angle = spot_angle
			sl.spot_attenuation = 1.2
			var d := spot_dir if side == 0 else Vector3(-spot_dir.x, spot_dir.y, -spot_dir.z)
			add_child(sl)
			sl.look_at_from_position(p, p + d, Vector3.UP if absf(d.normalized().y) < 0.95 else Vector3.FORWARD)
			l = sl
		else:
			var ol := OmniLight3D.new()
			ol.omni_range = light_range
			ol.omni_attenuation = 1.4
			ol.position = p
			add_child(ol)
			l = ol
		l.light_color = color
		l.light_energy = energy
		l.shadow_enabled = false
		lights.append(l)
	return lights


## A wall along x (at depth z) from x0 to x1. openings: [[from, to, "door" or "window"]].
## Doors are 2.3 m tall; windows run from 1.0 m (cover height) to 2.0 m.
func wall_x(z: float, x0: float, x1: float, openings: Array, material: Material,
		height := 3.0, thick := 0.4, surface := &"") -> void:
	_wall(Vector3(1, 0, 0), Vector3(0, 0, z), x0, x1, openings, material, height, thick, surface)


## A wall along z (at x) from z0 to z1.
func wall_z(x: float, z0: float, z1: float, openings: Array, material: Material,
		height := 3.0, thick := 0.4, surface := &"") -> void:
	_wall(Vector3(0, 0, 1), Vector3(x, 0, 0), z0, z1, openings, material, height, thick, surface)


func pair_wall_x(z: float, x0: float, x1: float, openings: Array, material: Material,
		height := 3.0, thick := 0.4, surface := &"") -> void:
	wall_x(z, x0, x1, openings, material, height, thick, surface)
	wall_x(-z, -x1, -x0, openings.map(func(o): return [-o[1], -o[0], o[2]]), material, height, thick, surface)


func pair_wall_z(x: float, z0: float, z1: float, openings: Array, material: Material,
		height := 3.0, thick := 0.4, surface := &"") -> void:
	wall_z(x, z0, z1, openings, material, height, thick, surface)
	wall_z(-x, -z1, -z0, openings.map(func(o): return [-o[1], -o[0], o[2]]), material, height, thick, surface)


func _wall(along: Vector3, base: Vector3, a0: float, a1: float, openings: Array,
		material: Material, height: float, thick: float, surface := &"") -> void:
	var ops := openings.duplicate()
	ops.sort_custom(func(p, q): return p[0] < q[0])
	var cursor := a0
	for o in ops:
		_wall_piece(along, base, cursor, o[0], 0.0, height, material, thick, surface)
		if o[2] == "door":
			_wall_piece(along, base, o[0], o[1], 2.3, height, material, thick, surface)
		else:
			_wall_piece(along, base, o[0], o[1], 0.0, 1.0, material, thick, surface)
			_wall_piece(along, base, o[0], o[1], 2.0, height, material, thick, surface)
		cursor = o[1]
	_wall_piece(along, base, cursor, a1, 0.0, height, material, thick, surface)


func _wall_piece(along: Vector3, base: Vector3, a0: float, a1: float, y0: float, y1: float,
		material: Material, thick: float, surface := &"") -> void:
	if a1 - a0 < 0.01 or y1 - y0 < 0.01:
		return
	var mid := (a0 + a1) * 0.5
	var size := along * (a1 - a0) + Vector3(0, y1 - y0, 0) + (Vector3(1, 0, 1) - along) * thick
	box(base + along * mid + Vector3(0, (y0 + y1) * 0.5, 0), size, material, 0.0, true, surface)


# --- for bots --------------------------------------------------------------------------

## Walkable-area mesh for bot pathfinding, built from the level's colliders.
## Low ceilings (crawl spaces) are left out: bots don't crawl through them.
func _bake_navigation() -> void:
	var nm := NavigationMesh.new()
	nm.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_STATIC_COLLIDERS
	nm.geometry_collision_mask = Hitbox.LAYER_WORLD
	nm.geometry_source_geometry_mode = NavigationMesh.SOURCE_GEOMETRY_GROUPS_WITH_CHILDREN
	nm.geometry_source_group_name = &"nav_source"
	nm.cell_size = 0.25
	nm.cell_height = 0.25
	nm.agent_radius = 0.5
	nm.agent_height = 1.75
	nm.agent_max_climb = 0.25
	nm.agent_max_slope = 40.0
	nav_region = NavigationRegion3D.new()
	nav_region.name = "Navigation"
	nav_region.navigation_mesh = nm
	add_child(nav_region)
	nav_region.bake_navigation_mesh(false)


func _make_cover_points() -> void:
	cover_points.clear()
	cover_nodes.clear()
	_cover_candidates.clear()
	for b in _cover_boxes:
		var pos: Vector3 = b[0]
		var size: Vector3 = b[1]
		var base_y := maxf(0.0, pos.y - size.y * 0.5)
		var top_y := pos.y + size.y * 0.5
		var hx := size.x * 0.5 + 0.55
		var hz := size.z * 0.5 + 0.55
		# Along each face, every ~1.6 m.
		for face in [[Vector3(hx, 0, 0), size.z], [Vector3(-hx, 0, 0), size.z],
				[Vector3(0, 0, hz), size.x], [Vector3(0, 0, -hz), size.x]]:
			var off: Vector3 = face[0]
			var length: float = face[1]
			var normal := Vector3(signf(off.x), 0.0, signf(off.z))
			var along := Vector3(0, 0, 1) if off.x != 0.0 else Vector3(1, 0, 0)
			var n := maxi(1, int(length / 1.6))
			for i in n:
				var t := (float(i) + 0.5) / n - 0.5
				var spot := Vector3(pos.x, base_y, pos.z) + off + along * t * length
				if absf(spot.x) < half_extents.x + 1.5 and absf(spot.z) < half_extents.y + 1.5:
					cover_points.append(spot)
					_cover_candidates.append({"spot": spot, "normal": normal, "top_y": top_y})


## Drop spots inside geometry, snap elevated spots to real floor, and verify navmesh peeks.
func _filter_cover_points() -> void:
	if not is_inside_tree():
		return
	await get_tree().physics_frame
	if not is_inside_tree():
		return
	var nav_rid := get_world_3d().navigation_map
	# The baked mesh reaches the navigation server a few frames after baking
	# (the iteration id can tick before our region is in). Wait until a spot we
	# know is walkable, the spawn, really sits on the navigation map.
	var probe: Vector3 = spawn_point(0, 0)[0]
	var tries := 0
	while tries < 120:
		if NavigationServer3D.map_get_iteration_id(nav_rid) > 0:
			var np := NavigationServer3D.map_get_closest_point(nav_rid, probe)
			if Vector2(np.x - probe.x, np.z - probe.z).length() < 1.5:
				break
		await get_tree().physics_frame
		if not is_inside_tree():
			return
		tries += 1

	var space := get_world_3d().direct_space_state
	var q := PhysicsShapeQueryParameters3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = 0.35
	q.shape = sphere
	q.collision_mask = Hitbox.LAYER_WORLD

	var keep: Array[Vector3] = []
	var nodes: Array[Dictionary] = []
	var has_nav := NavigationServer3D.map_get_iteration_id(nav_rid) > 0
	var drops := {"floor": 0, "relh": 0, "shape": 0, "nav": 0}

	for c in _cover_candidates:
		var spot: Vector3 = c.spot
		var normal: Vector3 = c.normal
		var top_y: float = c.top_y

		# Snap spot onto the floor beneath it (handles elevated docks/levees and edges).
		var floor_hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(
			spot + Vector3(0, 0.35, 0), Vector3(spot.x, -0.5, spot.z), Hitbox.LAYER_WORLD))
		if floor_hit.is_empty() or floor_hit.normal.y < 0.85:
			drops.floor += 1
			continue
		spot.y = floor_hit.position.y
		var rel_h := top_y - spot.y
		if rel_h < 0.75:
			drops.relh += 1
			continue

		q.transform = Transform3D(Basis(), spot + Vector3(0, 0.9, 0))
		if not space.intersect_shape(q, 1).is_empty():
			drops.shape += 1
			continue

		if has_nav:
			var np := NavigationServer3D.map_get_closest_point(nav_rid, spot)
			if Vector2(np.x - spot.x, np.z - spot.z).length() > 0.65 or absf(np.y - spot.y) > 0.5:
				drops.nav += 1
				continue

		var height_class := "low" if rel_h < 1.25 else ("mid" if rel_h < 1.9 else "tall")
		var right_dir := (-normal).cross(Vector3.UP).normalized()
		var left_dir := -right_dir
		var peek_l := _find_peek_pos(spot, left_dir, q, space, nav_rid, has_nav)
		var peek_r := _find_peek_pos(spot, right_dir, q, space, nav_rid, has_nav)

		keep.append(spot)
		nodes.append({
			"pos": spot,
			"normal": normal,
			"height_class": height_class,
			"peek_left": peek_l,
			"peek_right": peek_r,
		})

	cover_points = keep
	cover_nodes = nodes


func _find_peek_pos(spot: Vector3, dir: Vector3, q: PhysicsShapeQueryParameters3D,
		space: PhysicsDirectSpaceState3D, nav_rid: RID, has_nav: bool) -> Vector3:
	for step: float in [0.95, 1.25, 0.7]:
		var cand: Vector3 = spot + dir * step
		var floor_hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(
			cand + Vector3(0, 0.4, 0), cand + Vector3(0, -0.45, 0), Hitbox.LAYER_WORLD))
		if floor_hit.is_empty() or floor_hit.normal.y < 0.85:
			continue
		cand.y = floor_hit.position.y
		q.transform = Transform3D(Basis(), cand + Vector3(0, 0.9, 0))
		if not space.intersect_shape(q, 1).is_empty():
			continue
		var ray := PhysicsRayQueryParameters3D.create(
			spot + Vector3(0, 0.9, 0), cand + Vector3(0, 0.9, 0), Hitbox.LAYER_WORLD)
		if not space.intersect_ray(ray).is_empty():
			continue
		if has_nav:
			var np := NavigationServer3D.map_get_closest_point(nav_rid, cand)
			if Vector2(np.x - cand.x, np.z - cand.z).length() > 0.45 or absf(np.y - cand.y) > 0.45:
				continue
			return np
		return cand
	return Vector3.INF
