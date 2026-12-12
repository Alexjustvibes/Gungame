class_name GameMap
extends Node3D
## Base for every level: building blocks (boxes, walls with doors and windows),
## sky/fog/light, spawn points, the walkable-area mesh and cover spots for bots.
## A map overrides _make_geometry(), spawn_point(), team_area() and half_extents.

## Spots next to waist-high-or-taller cover, on walkable ground (for bots).
var cover_points: Array[Vector3] = []
var nav_region: NavigationRegion3D
## How far the playable area goes from the centre (x, z).
var half_extents := Vector2(27, 27)

var mat_ground: StandardMaterial3D
var mat_concrete: StandardMaterial3D
var mat_wood: StandardMaterial3D
var mat_metal: StandardMaterial3D
var _cover_boxes: Array = []   # [position, size]


func _ready() -> void:
	add_to_group("nav_source")
	add_to_group("map")
	_make_materials()
	_make_environment()
	_make_geometry()
	_bake_navigation()
	_make_cover_points()
	_filter_cover_points.call_deferred()


# --- to override -----------------------------------------------------------------------

func _make_geometry() -> void:
	pass


## [position, facing yaw] for a team's spawn slot (0 or 1).
func spawn_point(team: int, slot: int) -> Array:
	return [Vector3(0, 0.1, 0), 0.0]


## Middle of a team's home area (bots head for the enemy's when they know nothing).
func team_area(team: int) -> Vector3:
	return Vector3(0, 0, 20.0 if team == 0 else -20.0)


# --- look ----------------------------------------------------------------------------

func _make_materials() -> void:
	mat_ground = mat(Color(0.22, 0.21, 0.18), 1.0)
	mat_concrete = mat(Color(0.46, 0.45, 0.42), 0.95)
	mat_wood = mat(Color(0.33, 0.25, 0.17), 0.9)
	mat_metal = mat(Color(0.28, 0.31, 0.3), 0.55)
	mat_metal.metallic = 0.4


func mat(color: Color, roughness: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = roughness
	m.uv1_triplanar = true
	return m


## Override to change the mood.
func _env_settings() -> Dictionary:
	return {"sky_top": Color(0.38, 0.42, 0.45), "sky_horizon": Color(0.62, 0.63, 0.6),
		"fog": Color(0.55, 0.57, 0.55), "fog_density": 0.012, "ambient": 0.7,
		"sun_rot": Vector3(-38, -30, 0), "sun_color": Color(1.0, 0.95, 0.85), "sun_energy": 0.9,
		"saturation": 0.72, "contrast": 1.08}


func _make_environment() -> void:
	var e := _env_settings()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = e.sky_top
	sky_mat.sky_horizon_color = e.sky_horizon
	sky_mat.ground_horizon_color = Color(0.4, 0.39, 0.35)
	sky_mat.ground_bottom_color = Color(0.15, 0.14, 0.12)
	var sky := Sky.new()
	sky.sky_material = sky_mat

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = e.ambient
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.ssao_enabled = true
	env.fog_enabled = true
	env.fog_light_color = e.fog
	env.fog_density = e.fog_density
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
	add_child(sun)


# --- building blocks -----------------------------------------------------------------

## A solid box you can collide with, shoot at and hide behind.
func box(pos: Vector3, size: Vector3, material: Material) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.position = pos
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
	if size.y >= 0.9 and size.x < 50.0 and size.z < 50.0 and pos.y - size.y * 0.5 < 0.2:
		_cover_boxes.append([pos, size])
	return body


## Looks only: no collision (stains, rails, markings).
func deco(pos: Vector3, size: Vector3, material: Material) -> MeshInstance3D:
	var mesh := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	bm.material = material
	mesh.mesh = bm
	mesh.position = pos
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mesh)
	return mesh


## A wall along x (at depth z) from x0 to x1. openings: [[from, to, "door" or "window"]].
## Doors are 2.3 m tall; windows run from 1.0 m (cover height) to 2.0 m.
func wall_x(z: float, x0: float, x1: float, openings: Array, material: Material, height := 3.0, thick := 0.4) -> void:
	_wall(Vector3(1, 0, 0), Vector3(0, 0, z), x0, x1, openings, material, height, thick)


## A wall along z (at x) from z0 to z1.
func wall_z(x: float, z0: float, z1: float, openings: Array, material: Material, height := 3.0, thick := 0.4) -> void:
	_wall(Vector3(0, 0, 1), Vector3(x, 0, 0), z0, z1, openings, material, height, thick)


func _wall(along: Vector3, base: Vector3, a0: float, a1: float, openings: Array, material: Material, height: float, thick: float) -> void:
	var ops := openings.duplicate()
	ops.sort_custom(func(p, q): return p[0] < q[0])
	var cursor := a0
	for o in ops:
		_wall_piece(along, base, cursor, o[0], 0.0, height, material, thick)
		if o[2] == "door":
			_wall_piece(along, base, o[0], o[1], 2.3, height, material, thick)
		else:
			_wall_piece(along, base, o[0], o[1], 0.0, 1.0, material, thick)
			_wall_piece(along, base, o[0], o[1], 2.0, height, material, thick)
		cursor = o[1]
	_wall_piece(along, base, cursor, a1, 0.0, height, material, thick)


func _wall_piece(along: Vector3, base: Vector3, a0: float, a1: float, y0: float, y1: float, material: Material, thick: float) -> void:
	if a1 - a0 < 0.01 or y1 - y0 < 0.01:
		return
	var mid := (a0 + a1) * 0.5
	var size := along * (a1 - a0) + Vector3(0, y1 - y0, 0) + (Vector3(1, 0, 1) - along) * thick
	box(base + along * mid + Vector3(0, (y0 + y1) * 0.5, 0), size, material)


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
	for b in _cover_boxes:
		var pos: Vector3 = b[0]
		var size: Vector3 = b[1]
		var hx := size.x * 0.5 + 0.55
		var hz := size.z * 0.5 + 0.55
		# Along each face, every ~1.6 m.
		for face in [[Vector3(hx, 0, 0), size.z], [Vector3(-hx, 0, 0), size.z],
				[Vector3(0, 0, hz), size.x], [Vector3(0, 0, -hz), size.x]]:
			var off: Vector3 = face[0]
			var length: float = face[1]
			var along := Vector3(0, 0, 1) if off.x != 0.0 else Vector3(1, 0, 0)
			var n := maxi(1, int(length / 1.6))
			for i in n:
				var t := (float(i) + 0.5) / n - 0.5
				var spot := Vector3(pos.x, 0.0, pos.z) + off + along * t * length
				if absf(spot.x) < half_extents.x + 1.5 and absf(spot.z) < half_extents.y + 1.5:
					cover_points.append(spot)


## Drop spots that ended up inside other geometry (wall corners, crates side by side).
func _filter_cover_points() -> void:
	await get_tree().physics_frame
	var space := get_world_3d().direct_space_state
	var q := PhysicsShapeQueryParameters3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = 0.35
	q.shape = sphere
	q.collision_mask = Hitbox.LAYER_WORLD
	var keep: Array[Vector3] = []
	for p in cover_points:
		q.transform = Transform3D(Basis(), p + Vector3(0, 0.9, 0))
		if space.intersect_shape(q, 1).is_empty():
			keep.append(p)
	cover_points = keep
