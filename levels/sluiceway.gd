class_name Sluiceway
extends GameMap
## SLUICEWAY: a misty dawn concrete canal lock & pump station built for 2v2.
## Strictly point-mirrored (x, z -> -x, -z) with three tactical lanes:
##  - Left flank (-X for ASH): elevated 1.2 m pipe spillway levee + outer pipe sightline
##  - Center: open sluice gate with staggered 2.8 m verdigris lock piers & 1.4 m turbine deck
##  - Right flank (+X for ASH): two-room brick/concrete pump house + 3.2 m exterior service alley

var mat_canal: StandardMaterial3D
var mat_verdigris: StandardMaterial3D
var mat_brick: StandardMaterial3D
var mat_hazard: StandardMaterial3D
var mat_steel_dark: StandardMaterial3D
var mat_pipe: StandardMaterial3D
var mat_strap: StandardMaterial3D
var mat_drum_a: StandardMaterial3D
var mat_drum_b: StandardMaterial3D
var mat_stain: StandardMaterial3D
var mat_water: StandardMaterial3D
var mat_sky_dark: StandardMaterial3D
var mat_sky_mid: StandardMaterial3D
var mat_glow_warm: StandardMaterial3D
var mat_glow_cool: StandardMaterial3D
var mat_beacon: StandardMaterial3D


func _init() -> void:
	half_extents = Vector2(28, 27)


func is_symmetric() -> bool:
	return true


func spawn_point(team: int, slot: int) -> Array:
	var x := -2.5 if slot == 0 else 2.5
	if team == 0:
		return [Vector3(x, 0.1, 24.0), 0.0]
	return [Vector3(-x, 0.1, -24.0), PI]


func team_area(team: int) -> Vector3:
	return Vector3(0, 0, 23.0 if team == 0 else -23.0)


func zone_name(pos: Vector3) -> String:
	if pos.z >= 19.5 and absf(pos.x) <= 7.2:
		return "ASH Spawn"
	if pos.z <= -19.5 and absf(pos.x) <= 7.2:
		return "RUST Spawn"
	if absf(pos.x) <= 9.0 and absf(pos.z) <= 7.0:
		return "Sluice Gate"
	if absf(pos.x) >= 18.0 and absf(pos.x) <= 24.0 and absf(pos.z) <= 13.0:
		return "Spillway"
	if absf(pos.x) >= 24.4 and absf(pos.z) <= 26.0:
		return "Service Alley" if (pos.x * pos.z > 0.0) else "Pipe Wall"
	if (pos.x >= 11.2 and pos.x <= 24.6 and pos.z >= 16.6 and pos.z <= 25.4) \
			or (pos.x <= -11.2 and pos.x >= -24.6 and pos.z <= -16.6 and pos.z >= -25.4):
		return "Pump House"
	return "Mid"


func area_targets() -> Dictionary:
	return {
		"enemy spawn": spawn_point(1, 0)[0],
		"sluice gate": Vector3(0.0, 0.0, -2.2),
		"own pipe levee": Vector3(-21.0, 1.2, 0.0),
		"enemy pipe levee": Vector3(21.0, 1.2, 0.0),
		"own pump house": Vector3(15.0, 0.0, 19.5),
		"own boiler room": Vector3(21.0, 0.0, 19.5),
		"own service alley": Vector3(26.2, 0.0, 20.0),
		"outer pipe wall": Vector3(-25.0, 0.0, 0.0),
	}


func route_waypoints() -> Dictionary:
	return {
		"pipe spillway": Vector3(-21.0, 1.2, 0.0),
		"sluice gate": Vector3(-1.8, 0.0, 2.5),
		"service alley": Vector3(25.2, 0.0, 0.0),
	}


func vantage_points() -> Array[Vector3]:
	var pts: Array[Vector3] = []
	for x0 in [-22.5, -21.0, -19.5]:
		for z0 in [-8.0, 0.0, 8.0]:
			pts.append(Vector3(x0, 2.8, z0))
	for z0 in [-6.0, 0.0, 6.0]:
		pts.append(Vector3(-25.0, 2.0, z0))
	return pts


func walk_targets() -> Array[String]:
	return ["own pipe levee", "sluice gate", "own boiler room", "own service alley", "enemy spawn"]


func _env_settings() -> Dictionary:
	# Misty dawn: cool slate mist, pale golden-white low morning sun, crisp water-canal sheen.
	return {"sky_top": Color(0.30, 0.40, 0.48), "sky_horizon": Color(0.68, 0.72, 0.69),
		"ground_horizon": Color(0.34, 0.38, 0.39), "ground_bottom": Color(0.12, 0.14, 0.15),
		"fog": Color(0.55, 0.61, 0.60), "fog_density": 0.015, "fog_aerial": 0.50,
		"ambient": 0.64, "sun_rot": Vector3(-18, -50, 0),
		"sun_color": Color(1.0, 0.89, 0.74), "sun_energy": 0.95, "sun_angle_max": 24.0,
		"saturation": 0.74, "contrast": 1.09, "glow_intensity": 0.34}


func _make_materials() -> void:
	super()
	mat_ground = MapArt.pbr_material("canal_concrete", Color(0.38, 0.41, 0.41), 0.92, 0.0, Vector3(0.28, 0.28, 0.28), true, &"concrete")
	mat_concrete = MapArt.pbr_material("canal_concrete", Color(0.52, 0.55, 0.54), 0.88, 0.0, Vector3(0.38, 0.38, 0.38), true, &"concrete")
	mat_canal = MapArt.pbr_material("verdigris", Color(0.42, 0.48, 0.46), 0.78, 0.0, Vector3(0.42, 0.42, 0.42), true, &"concrete")
	mat_verdigris = MapArt.pbr_material("verdigris_steel", Color(0.28, 0.42, 0.38), 0.56, 0.42, Vector3(0.5, 0.5, 0.5), true, &"metal")
	mat_brick = MapArt.pbr_material("brick", Color(0.46, 0.36, 0.33), 0.94, 0.0, Vector3(0.45, 0.45, 0.45), true, &"brick")
	mat_metal = MapArt.pbr_material("corrugated_steel", Color(0.34, 0.38, 0.39), 0.52, 0.48, Vector3(0.55, 0.55, 0.55), true, &"metal")
	mat_steel_dark = MapArt.pbr_material("rusted_steel", Color(0.18, 0.21, 0.22), 0.52, 0.58, Vector3(0.6, 0.6, 0.6), true, &"metal")
	mat_pipe = MapArt.pbr_material("corrugated_steel", Color(0.32, 0.38, 0.40), 0.45, 0.55, Vector3(0.5, 0.5, 0.5), true, &"metal")
	mat_hazard = MapArt.pbr_material("hazard", Color(0.86, 0.78, 0.50), 0.75, 0.0, Vector3(0.5, 0.5, 0.5), true, &"concrete")
	mat_strap = MapArt.pbr_material("rusted_steel", Color(0.16, 0.17, 0.18), 0.45, 0.7, Vector3(0.8, 0.8, 0.8), true, &"metal")
	mat_drum_a = MapArt.pbr_material("rusted_steel", Color(0.24, 0.38, 0.44), 0.58, 0.38, Vector3(0.7, 0.7, 0.7), true, &"metal")
	mat_drum_b = MapArt.pbr_material("rusted_steel", Color(0.54, 0.36, 0.22), 0.68, 0.32, Vector3(0.7, 0.7, 0.7), true, &"metal")
	mat_stain = MapArt.pbr_material("grime", Color(0.22, 0.28, 0.26), 0.42, 0.0, Vector3.ONE, false, &"concrete")
	mat_water = mat(Color(0.16, 0.25, 0.26), 0.14, &"concrete")
	mat_sky_dark = mat(Color(0.16, 0.19, 0.21), 0.9, &"concrete")
	mat_sky_mid = mat(Color(0.24, 0.28, 0.30), 0.86, &"concrete")
	mat_glow_warm = MapArt.emissive_material(Color(1.0, 0.68, 0.34), 2.8)
	mat_glow_cool = MapArt.emissive_material(Color(0.62, 0.88, 1.0), 2.5)
	mat_beacon = MapArt.emissive_material(Color(1.0, 0.42, 0.18), 3.0)


# --- the canal lock ---------------------------------------------------------------------

func _make_geometry() -> void:
	# Ground and concrete basin perimeter walls.
	box(Vector3(0, -0.5, 0), Vector3(60, 1, 58), mat_ground)
	for s in [-1.0, 1.0]:
		box(Vector3(28.5 * s, 2.25, 0), Vector3(1, 4.5, 58), mat_canal)
		box(Vector3(0, 2.25, 27.5 * s), Vector3(58, 4.5, 1), mat_canal)

	_dress_perimeter()
	_spawns()
	_pipe_spillway()
	_sluice_center()
	_pump_house()
	_scatter_and_decals()
	_exterior_backdrop()


func _dress_perimeter() -> void:
	for s in [-1.0, 1.0]:
		deco(Vector3(28.5 * s, 4.56, 0), Vector3(1.18, 0.14, 58.2), mat_steel_dark)
		deco(Vector3(0, 4.56, 27.5 * s), Vector3(58.2, 0.14, 1.18), mat_steel_dark)
		for pz in range(-24, 25, 6):
			deco(Vector3(27.95 * s, 2.25, float(pz)), Vector3(0.26, 4.5, 0.5), mat_concrete)
		for px in range(-24, 25, 6):
			deco(Vector3(float(px), 2.25, 26.95 * s), Vector3(0.5, 4.5, 0.26), mat_concrete)


func _spawns() -> void:
	# Lock-control blast bulkheads + wings + corner transition piers (0 spawn sightlines).
	pair_box(Vector3(0, 1.5, 20.0), Vector3(13.0, 3.0, 0.7), mat_concrete)
	pair_box(Vector3(-6.8, 1.5, 22.1), Vector3(0.7, 3.0, 4.8), mat_concrete)
	pair_box(Vector3(6.8, 1.5, 22.1), Vector3(0.7, 3.0, 4.8), mat_concrete)
	pair_box(Vector3(10.35, 1.5, 17.0), Vector3(2.3, 3.0, 1.0), mat_canal)

	# Pilasters, coping caps, and warm/cool lock-control bulkhead fixtures.
	pair_deco(Vector3(0, 3.06, 20.0), Vector3(14.2, 0.14, 0.86), mat_steel_dark)
	pair_deco(Vector3(-6.8, 3.06, 22.1), Vector3(0.86, 0.14, 4.9), mat_steel_dark)
	pair_deco(Vector3(6.8, 3.06, 22.1), Vector3(0.86, 0.14, 4.9), mat_steel_dark)
	pair_deco(Vector3(-6.8, 1.55, 20.0), Vector3(0.88, 3.1, 0.88), mat_canal)
	pair_deco(Vector3(6.8, 1.55, 20.0), Vector3(0.88, 3.1, 0.88), mat_canal)
	pair_deco(Vector3(10.35, 3.06, 17.0), Vector3(2.46, 0.14, 1.16), mat_steel_dark)
	pair_deco(Vector3(0, 2.58, 20.42), Vector3(0.5, 0.22, 0.12), mat_glow_cool)
	pair_light(Vector3(0, 2.5, 21.6), Color(0.68, 0.88, 1.0), 1.2, 10.0)

	var ash := mat(Color(0.38, 0.50, 0.58), 0.9, &"concrete")
	var rust := mat(Color(0.58, 0.35, 0.24), 0.9, &"concrete")
	deco(Vector3(0, 0.01, 24.0), Vector3(9.0, 0.02, 3.5), ash)
	deco(Vector3(0, 0.01, -24.0), Vector3(9.0, 0.02, 3.5), rust)


func _pipe_spillway() -> void:
	# Elevated 1.2 m concrete levee (x = ±21, z = -9.5..+9.5) with ramps at both ends.
	pair_box(Vector3(-21.0, 0.6, 0.0), Vector3(5.0, 1.2, 19.0), mat_canal)
	pair_box(Vector3(-21.0, 0.45, 12.25), Vector3(4.0, 0.3, 5.6), mat_concrete, 0.0, false, &"concrete", 12.5)
	pair_box(Vector3(-21.0, 0.45, -12.25), Vector3(4.0, 0.3, 5.6), mat_concrete, 0.0, false, &"concrete", -12.5)
	# Side walls on both ramps: you walk up from the bottom end, not onto the
	# slab's raised edge from the side (a ledge players can't step up).
	for rz in [12.25, -12.25]:
		for rx in [-18.9, -23.1]:
			pair_box(Vector3(rx, 0.7, rz), Vector3(0.2, 1.4, 5.6), mat_concrete, 0.0, false)

	# Elevated waist-high concrete parapet cover on top of the levee.
	var p1 := pair_box(Vector3(-19.0, 1.7, 3.5), Vector3(0.4, 1.0, 2.4), mat_concrete)
	var p2 := pair_box(Vector3(-22.8, 1.7, -4.0), Vector3(0.4, 1.0, 2.4), mat_concrete)
	for p in p1 + p2:
		MapArt.dress_jersey_barrier(p.get_child(0) as MeshInstance3D, Vector3(0.4, 1.0, 2.4), mat_concrete, mat_steel_dark)

	# Outer wall 1.4 m pipe supports + long carbine lane along x = ±25.5.
	pair_box(Vector3(-26.2, 0.7, 7.0), Vector3(1.4, 1.4, 1.2), mat_concrete)
	pair_box(Vector3(-26.2, 0.7, -4.5), Vector3(1.4, 1.4, 1.2), mat_concrete)

	# Non-colliding hazard edging, safety rails, and industrial spillway pipes along outer wall.
	pair_deco(Vector3(-18.6, 1.21, 0.0), Vector3(0.2, 0.03, 18.8), mat_hazard)
	pair_deco(Vector3(-23.4, 1.21, 0.0), Vector3(0.2, 0.03, 18.8), mat_hazard)
	for rz in [12.25, -12.25]:
		var sx := 12.5 if rz > 0.0 else -12.5
		pair_deco(Vector3(-23.1, 0.45, rz), Vector3(0.16, 0.3, 5.65), mat_steel_dark, Vector3(sx, 0, 0))
		pair_deco(Vector3(-18.9, 0.45, rz), Vector3(0.16, 0.3, 5.65), mat_steel_dark, Vector3(sx, 0, 0))
	# Twin pressurized pipes running along the outer concrete perimeter wall (z in [-10.5, +10.5]).
	for side in [-1.0, 1.0]:
		for py in [1.72, 2.42]:
			MapArt._add_cyl(self, Vector3(side * 27.3, py, 0), 0.28, 21.0, mat_pipe, Vector3(PI * 0.5, 0, 0), 12)
		for pz in [-9.0, -4.5, 0.0, 4.5, 7.0]:
			deco(Vector3(side * 27.2, 1.4, pz), Vector3(1.4, 2.8, 0.28), mat_steel_dark)


func _sluice_center() -> void:
	# Central 1.4 m turbine housing + twin 2.8 m staggered verdigris lock-gate piers.
	var turbine := box(Vector3(0, 0.7, 0), Vector3(2.8, 1.4, 2.8), mat_metal)
	MapArt.dress_turbine(turbine.get_child(0) as MeshInstance3D, Vector3(2.8, 1.4, 2.8),
		mat_steel_dark, mat_verdigris, mat_hazard)

	var piers_a := pair_box(Vector3(-4.8, 1.4, 5.2), Vector3(3.4, 2.8, 1.2), mat_verdigris)
	var piers_b := pair_box(Vector3(6.4, 1.4, 3.4), Vector3(3.2, 2.8, 1.2), mat_verdigris)
	for p in piers_a + piers_b:
		var m := p.get_child(0) as MeshInstance3D
		var sz: Vector3 = (p.get_child(1) as CollisionShape3D).shape.size
		MapArt._add_box(m, Vector3(0, sz.y * 0.5 + 0.06, 0), Vector3(sz.x + 0.18, 0.12, sz.z + 0.18), mat_steel_dark, Vector3.ZERO, false)
		MapArt._add_box(m, Vector3(0, -sz.y * 0.5 + 0.2, 0), Vector3(sz.x + 0.14, 0.4, sz.z + 0.14), mat_hazard, Vector3.ZERO, false)

	# Wet canal basin grate & sunken trough strips around turbine deck (visual only).
	pair_deco(Vector3(-9.5, 0.008, 0.0), Vector3(3.2, 0.016, 22.0), mat_water)
	pair_deco(Vector3(0.0, 0.012, 0.0), Vector3(4.8, 0.02, 4.8), mat_hazard)

	# Waist-high spillway baffles & crates around center.
	var b1 := pair_box(Vector3(-3.4, 0.5, 1.5), Vector3(2.2, 1.0, 0.5), mat_concrete)
	var b2 := pair_box(Vector3(0.0, 0.5, 11.5), Vector3(2.6, 1.0, 0.5), mat_concrete)
	var b3 := pair_box(Vector3(-11.5, 0.5, 8.0), Vector3(0.5, 1.0, 2.4), mat_concrete)
	var c1 := pair_box(Vector3(-12.5, 0.7, -2.0), Vector3(1.6, 1.4, 1.6), mat_wood)
	for b in b1 + b2 + b3:
		var sz: Vector3 = (b.get_child(1) as CollisionShape3D).shape.size
		MapArt.dress_jersey_barrier(b.get_child(0) as MeshInstance3D, sz, mat_concrete, mat_steel_dark)
	for c in c1:
		MapArt.dress_pallet_crate(c.get_child(0) as MeshInstance3D, Vector3(1.6, 1.4, 1.6), mat_wood, mat_strap)

	# Overhead lock-gate catwalk light beam (high at y = 3.55m, non-colliding).
	MapArt.build_roof_truss(self, Vector3(0, 3.55, 0), 14.0, 9.5, mat_steel_dark, mat_verdigris, 3)
	pair_light(Vector3(-4.8, 2.9, 4.2), Color(0.62, 0.86, 1.0), 1.1, 10.5)


func _pump_house() -> void:
	# Multi-room Brick/Concrete Pump House (+X, +Z for ASH) & 3.2 m exterior service alley.
	var ops_south := [[14.2, 16.2, "door"]]
	var ops_north := [[13.2, 15.4, "window"], [19.8, 21.8, "door"]]
	var ops_west := [[19.5, 21.5, "door"]]
	var ops_east := [[19.0, 21.0, "door"], [22.0, 23.8, "window"]]
	var ops_mid := [[20.0, 22.0, "door"]]
	pair_wall_x(25.0, 11.5, 24.4, ops_south, mat_brick)
	pair_wall_x(17.0, 11.5, 24.4, ops_north, mat_brick)
	pair_wall_z(11.5, 17.0, 25.0, ops_west, mat_brick)
	pair_wall_z(24.4, 17.0, 25.0, ops_east, mat_brick)
	pair_wall_z(17.8, 17.0, 25.0, ops_mid, mat_concrete)

	var boilers := pair_box(Vector3(21.2, 0.75, 22.8), Vector3(2.2, 1.5, 1.4), mat_metal)
	var consoles := pair_box(Vector3(14.6, 0.6, 21.2), Vector3(1.8, 1.2, 1.2), mat_concrete)
	for b in boilers:
		MapArt.dress_boiler(b.get_child(0) as MeshInstance3D, Vector3(2.2, 1.5, 1.4), mat_verdigris, mat_steel_dark, mat_glow_warm)
	for c in consoles:
		MapArt.dress_valve_console(c.get_child(0) as MeshInstance3D, Vector3(1.8, 1.2, 1.2), mat_concrete, mat_pipe, mat_hazard)

	# Concrete floor slab, foundation plinths, corner pilasters, coping caps, awnings.
	pair_deco(Vector3(17.95, 0.025, 21.0), Vector3(12.7, 0.05, 7.8), mat_concrete)
	for cx in [11.5, 17.8, 24.4]:
		for cz in [17.0, 25.0]:
			pair_deco(Vector3(cx, 1.54, cz), Vector3(0.56, 3.08, 0.56), mat_concrete)
	pair_deco(Vector3(17.95, 3.06, 25.0), Vector3(13.4, 0.12, 0.56), mat_steel_dark)
	pair_deco(Vector3(17.95, 3.06, 17.0), Vector3(13.4, 0.12, 0.56), mat_steel_dark)
	pair_deco(Vector3(11.5, 3.06, 21.0), Vector3(0.56, 0.12, 8.5), mat_steel_dark)
	pair_deco(Vector3(24.4, 3.06, 21.0), Vector3(0.56, 0.12, 8.5), mat_steel_dark)
	pair_deco(Vector3(17.8, 3.06, 21.0), Vector3(0.52, 0.12, 8.0), mat_steel_dark)

	_add_pair_frames(Vector3(1, 0, 0), Vector3(0, 0, 25.0), ops_south)
	_add_pair_frames(Vector3(1, 0, 0), Vector3(0, 0, 17.0), ops_north)
	_add_pair_frames(Vector3(0, 0, 1), Vector3(11.5, 0, 0), ops_west)
	_add_pair_frames(Vector3(0, 0, 1), Vector3(24.4, 0, 0), ops_east)
	_add_pair_frames(Vector3(0, 0, 1), Vector3(17.8, 0, 0), ops_mid)

	# Warm amber pump-house bulkhead lights contrasting misty dawn air.
	pair_deco(Vector3(14.6, 2.86, 21.0), Vector3(0.6, 0.12, 0.25), mat_glow_warm)
	pair_deco(Vector3(21.1, 2.86, 21.0), Vector3(0.6, 0.12, 0.25), mat_glow_warm)
	pair_deco(Vector3(24.75, 2.55, 20.0), Vector3(0.14, 0.2, 0.42), mat_glow_warm)
	pair_light(Vector3(14.6, 2.75, 21.0), Color(1.0, 0.68, 0.34), 1.5, 10.5)
	pair_light(Vector3(21.1, 2.75, 21.0), Color(1.0, 0.68, 0.34), 1.5, 10.5)


func _add_pair_frames(along: Vector3, base: Vector3, ops: Array) -> void:
	MapArt.add_wall_opening_frames(self, along, base, ops, 0.4, mat_steel_dark, mat_concrete)
	MapArt.add_wall_opening_frames(self, along, mirror(base),
		ops.map(func(o): return [-o[1], -o[0], o[2]]), 0.4, mat_steel_dark, mat_concrete)


func _scatter_and_decals() -> void:
	var j_alley := pair_box(Vector3(26.2, 0.5, 13.0), Vector3(0.5, 1.0, 2.2), mat_concrete)
	var j_mid := pair_box(Vector3(6.8, 0.5, 10.5), Vector3(2.4, 1.0, 0.5), mat_concrete)
	var j_basin := pair_box(Vector3(-18.5, 0.5, 19.5), Vector3(2.6, 1.0, 0.5), mat_concrete)
	var c_pump := pair_box(Vector3(14.5, 0.7, 13.0), Vector3(1.6, 1.4, 1.6), mat_wood)
	var c_ramp := pair_box(Vector3(-25.2, 0.7, 16.5), Vector3(1.6, 1.4, 1.6), mat_wood)
	var b_left := pair_box(Vector3(-11.0, 0.7, 17.5), Vector3(1.6, 1.4, 1.6), mat_wood)

	for j in j_alley + j_mid + j_basin:
		var sz: Vector3 = (j.get_child(1) as CollisionShape3D).shape.size
		MapArt.dress_jersey_barrier(j.get_child(0) as MeshInstance3D, sz, mat_concrete, mat_steel_dark)
	for c in c_pump + c_ramp:
		MapArt.dress_pallet_crate(c.get_child(0) as MeshInstance3D, Vector3(1.6, 1.4, 1.6), mat_wood, mat_strap)
	for b in b_left:
		MapArt.dress_barrel_pallet(b.get_child(0) as MeshInstance3D, Vector3(1.6, 1.4, 1.6),
			mat_wood, mat_drum_a, mat_drum_b, mat_steel_dark)

	# Algae/moisture puddle decals.
	pair_deco(Vector3(-14.0, 0.012, 8.0), Vector3(3.8, 0.015, 3.2), mat_stain)
	pair_deco(Vector3(16.0, 0.012, 14.0), Vector3(3.2, 0.015, 2.8), mat_stain)
	pair_deco(Vector3(26.0, 0.012, 20.0), Vector3(2.4, 0.015, 4.5), mat_stain)


func _exterior_backdrop() -> void:
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			var tower_pos := Vector3(sx * 31.0, 0, sz * 29.5)
			var target := Vector3(sx * 8.0, 0.5, sz * 7.0)
			MapArt.build_floodlight_tower(self, tower_pos, target, mat_steel_dark,
				mat_glow_cool, Color(0.75, 0.90, 1.0), 2.2, 42.0)
	MapArt.build_skyline(self, "sluice", mat_sky_dark, mat_sky_mid, mat_beacon)
