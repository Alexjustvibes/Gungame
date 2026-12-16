class_name CinderYard
extends GameMap
## CINDER YARD: a derelict freight yard at dusk, built for 2v2.
## Every solid collider is mirrored through the centre (x, z -> -x, -z),
## preserving all 116 competitive footprints while dressing the yard with
## corrugated boxcars, rail ballast/ties, site offices, trusses, floodlights,
## and industrial skyline silhouettes.

var mat_brick: StandardMaterial3D
var mat_rust: StandardMaterial3D
var mat_stain: StandardMaterial3D
var mat_oil: StandardMaterial3D
var mat_rail: StandardMaterial3D
var mat_steel_dark: StandardMaterial3D
var mat_hazard: StandardMaterial3D
var mat_ballast: StandardMaterial3D
var mat_drum_a: StandardMaterial3D
var mat_drum_b: StandardMaterial3D
var mat_strap: StandardMaterial3D
var mat_sky_dark: StandardMaterial3D
var mat_sky_mid: StandardMaterial3D
var mat_glow_warm: StandardMaterial3D
var mat_glow_cool: StandardMaterial3D
var mat_beacon: StandardMaterial3D


func _init() -> void:
	half_extents = Vector2(29.5, 26.5)


func is_symmetric() -> bool:
	return true


func spawn_point(team: int, slot: int) -> Array:
	var x := -2.5 if slot == 0 else 2.5
	if team == 0:
		return [Vector3(x, 0.1, 24.0), 0.0]
	return [Vector3(-x, 0.1, -24.0), PI]


## The spawn pocket: bots that know nothing go and check it, then search around it.
func team_area(team: int) -> Vector3:
	return Vector3(0, 0, 23.0 if team == 0 else -23.0)


func zone_name(pos: Vector3) -> String:
	if pos.z >= 19.5 and absf(pos.x) <= 7.0:
		return "ASH Spawn"
	if pos.z <= -19.5 and absf(pos.x) <= 7.0:
		return "RUST Spawn"
	if absf(pos.x) <= 7.5 and absf(pos.z) <= 5.0:
		return "Warehouse"
	if (pos.x >= 19.5 and pos.z >= 16.5) or (pos.x <= -19.5 and pos.z <= -16.5):
		return "Loading Dock"
	if (pos.x <= -13.5 and pos.x >= -25.5 and pos.z >= 11.5 and pos.z <= 21.5) \
			or (pos.x >= 13.5 and pos.x <= 25.5 and pos.z <= -11.5 and pos.z >= -21.5):
		return "Office"
	if (pos.x < -25.5 and pos.z >= 5.0) or (pos.x > 25.5 and pos.z <= -5.0):
		return "Office Alley"
	if absf(pos.x) >= 11.5 and absf(pos.x) <= 24.5 and absf(pos.z) <= 16.5:
		return "Boxcars"
	if absf(pos.x) >= 24.5 and absf(pos.z) < 16.5:
		return "Outer Lane"
	return "Mid"


func area_targets() -> Dictionary:
	return {
		"enemy spawn": spawn_point(1, 0)[0],
		"warehouse centre": Vector3(1.5, 0, -1.5),
		"own office inside": Vector3(-19, 0, 14),
		"enemy office inside": Vector3(19, 0, -14),
		"own loading dock": Vector3(25, 1.2, 21),
		"enemy loading dock": Vector3(-25, 1.2, -21),
		"own alley": Vector3(-27.5, 0, 14),
		"between the boxcars": Vector3(18, 0, 3),
	}


func route_waypoints() -> Dictionary:
	return {
		"office side": Vector3(-20, 0, 2),
		"warehouse": Vector3(0, 0, -1.5),
		"boxcar side": Vector3(18, 0, 3),
	}


func walk_targets() -> Array[String]:
	return ["own loading dock", "warehouse centre", "own office inside", "enemy spawn"]


func vantage_points() -> Array[Vector3]:
	var pts: Array[Vector3] = []
	for x0 in [21.0, 24.0, 28.0]:
		for z0 in [17.5, 20.0, 23.0]:
			pts.append(Vector3(x0, 2.8, z0))
	return pts


func _env_settings() -> Dictionary:
	# Dusk: low warm sun, long shadows, cold haze, balanced atmospheric contrast.
	return {"sky_top": Color(0.24, 0.28, 0.36), "sky_horizon": Color(0.64, 0.54, 0.45),
		"ground_horizon": Color(0.32, 0.29, 0.26), "ground_bottom": Color(0.11, 0.1, 0.09),
		"fog": Color(0.49, 0.46, 0.42), "fog_density": 0.014, "fog_aerial": 0.48,
		"ambient": 0.55, "sun_rot": Vector3(-19, 125, 0),
		"sun_color": Color(1.0, 0.78, 0.56), "sun_energy": 1.05, "sun_angle_max": 28.0,
		"saturation": 0.72, "contrast": 1.12, "glow_intensity": 0.38}


func _make_materials() -> void:
	super()
	mat_ground = MapArt.pbr_material("cinder", Color(0.28, 0.26, 0.23), 1.0, 0.0, Vector3(0.24, 0.24, 0.24), true, &"dirt")
	mat_concrete = MapArt.pbr_material("concrete", Color(0.55, 0.53, 0.49), 0.95, 0.0, Vector3(0.35, 0.35, 0.35), true, &"concrete")
	mat_brick = MapArt.pbr_material("brick", Color(0.52, 0.38, 0.33), 0.95, 0.0, Vector3(0.45, 0.45, 0.45), true, &"brick")
	mat_rust = MapArt.pbr_material("corrugated_rust", Color(0.52, 0.34, 0.24), 0.85, 0.25, Vector3(0.55, 0.55, 0.55), true, &"metal")
	mat_metal = MapArt.pbr_material("corrugated_steel", Color(0.36, 0.40, 0.39), 0.55, 0.45, Vector3(0.55, 0.55, 0.55), true, &"metal")
	mat_rail = MapArt.pbr_material("rusted_steel", Color(0.38, 0.34, 0.31), 0.52, 0.65, Vector3(0.6, 0.6, 0.6), true, &"metal")
	mat_steel_dark = MapArt.pbr_material("rusted_steel", Color(0.20, 0.21, 0.22), 0.55, 0.55, Vector3(0.6, 0.6, 0.6), true, &"metal")
	mat_hazard = MapArt.pbr_material("hazard", Color(0.85, 0.76, 0.52), 0.78, 0.0, Vector3(0.5, 0.5, 0.5), true, &"concrete")
	mat_ballast = MapArt.pbr_material("cinder", Color(0.35, 0.33, 0.30), 1.0, 0.0, Vector3(0.55, 0.55, 0.55), true, &"dirt")
	mat_stain = MapArt.pbr_material("grime", Color(0.32, 0.30, 0.28), 0.9, 0.0, Vector3.ONE, false, &"dirt")
	mat_oil = MapArt.pbr_material("oil", Color(0.18, 0.18, 0.20), 0.28, 0.1, Vector3.ONE, false, &"dirt")
	mat_drum_a = MapArt.pbr_material("rusted_steel", Color(0.26, 0.38, 0.44), 0.6, 0.35, Vector3(0.7, 0.7, 0.7), true, &"metal")
	mat_drum_b = MapArt.pbr_material("rusted_steel", Color(0.56, 0.30, 0.20), 0.72, 0.3, Vector3(0.7, 0.7, 0.7), true, &"metal")
	mat_strap = MapArt.pbr_material("rusted_steel", Color(0.16, 0.17, 0.18), 0.45, 0.7, Vector3(0.8, 0.8, 0.8), true, &"metal")
	mat_sky_dark = mat(Color(0.15, 0.16, 0.18), 0.9, &"metal")
	mat_sky_mid = mat(Color(0.22, 0.23, 0.24), 0.88, &"concrete")
	mat_glow_warm = MapArt.emissive_material(Color(1.0, 0.72, 0.40), 2.8)
	mat_glow_cool = MapArt.emissive_material(Color(0.70, 0.88, 1.0), 2.5)
	mat_beacon = MapArt.emissive_material(Color(1.0, 0.26, 0.16), 3.4)


# --- the yard ---------------------------------------------------------------------------

func _make_geometry() -> void:
	# Ground and perimeter (exact original footprints).
	box(Vector3(0, -0.5, 0), Vector3(64, 1, 58), mat_ground)
	for s in [-1, 1]:
		box(Vector3(30.5 * s, 2.0, 0), Vector3(1, 4, 58), mat_concrete)
		box(Vector3(0, 2.0, 27.5 * s), Vector3(62, 4, 1), mat_concrete)

	_dress_perimeter()
	_spawns()
	_warehouse()
	_office()
	_rail_line()
	_loading_dock()
	_scatter()
	_exterior_backdrop()


func _dress_perimeter() -> void:
	# Coping caps, buttress pilasters, and chain-link extension above perimeter walls (y >= 4m).
	for s in [-1.0, 1.0]:
		deco(Vector3(30.5 * s, 4.06, 0), Vector3(1.16, 0.14, 58.2), mat_steel_dark)
		deco(Vector3(0, 4.06, 27.5 * s), Vector3(62.2, 0.14, 1.16), mat_steel_dark)
		# Fence extension top rail + posts (outside play area).
		deco(Vector3(30.5 * s, 5.15, 0), Vector3(0.08, 0.08, 58.0), mat_steel_dark)
		deco(Vector3(0, 5.15, 27.5 * s), Vector3(61.0, 0.08, 0.08), mat_steel_dark)
		for pz in range(-25, 26, 5):
			deco(Vector3(30.5 * s, 4.6, float(pz)), Vector3(0.1, 1.15, 0.1), mat_steel_dark)
			deco(Vector3(29.95 * s, 2.0, float(pz)), Vector3(0.24, 4.0, 0.45), mat_concrete)
		for px in range(-28, 29, 7):
			deco(Vector3(float(px), 4.6, 27.5 * s), Vector3(0.1, 1.15, 0.1), mat_steel_dark)
			deco(Vector3(float(px), 2.0, 26.95 * s), Vector3(0.45, 4.0, 0.24), mat_concrete)


func _spawns() -> void:
	# Blast wall in front of each spawn: nobody sees into a spawn from across the map.
	pair_box(Vector3(0, 1.5, 20), Vector3(12, 3, 0.6), mat_concrete)
	# Side wings: a pocket you leave by the back corners, so no long angle sees in.
	pair_box(Vector3(-6.3, 1.5, 21.5), Vector3(0.6, 3, 3.6), mat_concrete)
	pair_box(Vector3(6.3, 1.5, 21.5), Vector3(0.6, 3, 3.6), mat_concrete)
	# Coping caps & corner pilasters on spawn blast pockets + bulkhead lights.
	pair_deco(Vector3(0, 3.06, 20), Vector3(13.2, 0.14, 0.76), mat_steel_dark)
	pair_deco(Vector3(-6.3, 3.06, 21.5), Vector3(0.76, 0.14, 3.7), mat_steel_dark)
	pair_deco(Vector3(6.3, 3.06, 21.5), Vector3(0.76, 0.14, 3.7), mat_steel_dark)
	pair_deco(Vector3(-6.3, 1.55, 20.0), Vector3(0.78, 3.1, 0.78), mat_concrete)
	pair_deco(Vector3(6.3, 1.55, 20.0), Vector3(0.78, 3.1, 0.78), mat_concrete)
	pair_deco(Vector3(0, 2.55, 20.38), Vector3(0.45, 0.22, 0.12), mat_glow_warm)
	pair_light(Vector3(0, 2.5, 21.4), Color(1.0, 0.74, 0.44), 1.15, 9.5)

	# Team markings on the ground.
	var ash := mat(Color(0.42, 0.52, 0.6), 0.9, &"concrete")
	var rust := mat(Color(0.62, 0.36, 0.24), 0.9, &"concrete")
	deco(Vector3(0, 0.01, 24), Vector3(9, 0.02, 3.5), ash)
	deco(Vector3(0, 0.01, -24), Vector3(9, 0.02, 3.5), rust)


func _warehouse() -> void:
	# Open-roofed shell in the middle: doors on every side, windows at cover height.
	var ops_x := [[-4.8, -3.0, "door"], [1.0, 3.5, "window"]]
	var ops_z := [[0.6, 2.4, "door"]]
	pair_wall_x(4.5, -7, 7, ops_x, mat_concrete)
	pair_wall_z(7, -4.5, 4.5, ops_z, mat_concrete)
	box(Vector3(0, 1.5, 0), Vector3(0.6, 3, 0.6), mat_concrete)           # centre pillar
	var crates := pair_box(Vector3(-3, 0.7, 1.5), Vector3(1.6, 1.4, 1.6), mat_wood)
	var barriers := pair_box(Vector3(2.5, 0.5, 2.3), Vector3(2.2, 1.0, 0.5), mat_concrete)

	# Dress interior props & centre column.
	for c in crates:
		MapArt.dress_pallet_crate(c.get_child(0) as MeshInstance3D, Vector3(1.6, 1.4, 1.6), mat_wood, mat_strap)
	for b in barriers:
		MapArt.dress_jersey_barrier(b.get_child(0) as MeshInstance3D, Vector3(2.2, 1.0, 0.5), mat_concrete, mat_steel_dark)
	deco(Vector3(0, 0.22, 0), Vector3(0.8, 0.44, 0.8), mat_hazard)
	deco(Vector3(0, 3.04, 0), Vector3(0.8, 0.14, 0.8), mat_steel_dark)

	# Fix corner overlap seams with pilasters & coping caps + foundation plinth.
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			deco(Vector3(sx * 7.0, 1.54, sz * 4.5), Vector3(0.56, 3.08, 0.56), mat_concrete)
	pair_deco(Vector3(0, 3.06, 4.5), Vector3(14.5, 0.12, 0.56), mat_steel_dark)
	pair_deco(Vector3(7.0, 3.06, 0), Vector3(0.56, 0.12, 9.5), mat_steel_dark)

	# Steel door/window frames & lintels + high steel roof trusses (y = 3.38m).
	MapArt.add_wall_opening_frames(self, Vector3(1, 0, 0), Vector3(0, 0, 4.5), ops_x, 0.4, mat_steel_dark, mat_concrete)
	MapArt.add_wall_opening_frames(self, Vector3(1, 0, 0), Vector3(0, 0, -4.5),
		ops_x.map(func(o): return [-o[1], -o[0], o[2]]), 0.4, mat_steel_dark, mat_concrete)
	MapArt.add_wall_opening_frames(self, Vector3(0, 0, 1), Vector3(7, 0, 0), ops_z, 0.4, mat_steel_dark, mat_concrete)
	MapArt.add_wall_opening_frames(self, Vector3(0, 0, 1), Vector3(-7, 0, 0),
		ops_z.map(func(o): return [-o[1], -o[0], o[2]]), 0.4, mat_steel_dark, mat_concrete)
	MapArt.build_roof_truss(self, Vector3(0, 3.38, 0), 14.4, 9.4, mat_steel_dark, mat_rust, 4)

	# Warm amber bulkhead lights inside the warehouse.
	pair_deco(Vector3(-3.9, 2.56, 4.22), Vector3(0.4, 0.2, 0.12), mat_glow_warm)
	pair_deco(Vector3(6.72, 2.56, 1.5), Vector3(0.12, 0.2, 0.4), mat_glow_warm)
	pair_light(Vector3(-2.8, 2.6, 2.6), Color(1.0, 0.72, 0.42), 1.35, 11.5)


func _office() -> void:
	# Brick site office on each team's left, with an alley behind it.
	var ops_back := [[-20.2, -18.6, "door"]]
	var ops_front := [[-23.0, -21.0, "window"], [-17.6, -16.0, "door"]]
	var ops_west := [[15.5, 17.5, "window"]]
	var ops_east := [[13.4, 15.0, "door"], [17.5, 19.5, "window"]]
	pair_wall_x(21, -25, -14, ops_back, mat_brick)
	pair_wall_x(12, -25, -14, ops_front, mat_brick)
	pair_wall_z(-25, 12, 21, ops_west, mat_brick)
	pair_wall_z(-14, 12, 21, ops_east, mat_brick)
	var lockers := pair_box(Vector3(-19.5, 0.7, 16.5), Vector3(1.6, 1.4, 1.6), mat_wood)
	var desks := pair_box(Vector3(-22.5, 0.5, 14), Vector3(2.0, 1.0, 1.0), mat_wood)
	var alley := pair_box(Vector3(-27.5, 0.7, 8), Vector3(1.6, 1.4, 1.6), mat_wood)    # in the alley

	# Dress interior furniture & alley crate.
	for l in lockers:
		MapArt.dress_lockers(l.get_child(0) as MeshInstance3D, Vector3(1.6, 1.4, 1.6), mat_metal, mat_steel_dark)
	for d in desks:
		MapArt.dress_desk(d.get_child(0) as MeshInstance3D, Vector3(2.0, 1.0, 1.0), mat_wood, mat_steel_dark, mat_glow_cool)
	for a in alley:
		MapArt.dress_pallet_crate(a.get_child(0) as MeshInstance3D, Vector3(1.6, 1.4, 1.6), mat_wood, mat_strap)

	# Concrete floor slab inside office + foundation plinth + pilasters + coping caps.
	pair_deco(Vector3(-19.5, 0.025, 16.5), Vector3(10.8, 0.05, 8.8), mat_concrete)
	pair_deco(Vector3(-19.5, 0.14, 21.0), Vector3(11.4, 0.28, 0.52), mat_concrete)
	pair_deco(Vector3(-19.5, 0.14, 12.0), Vector3(11.4, 0.28, 0.52), mat_concrete)
	pair_deco(Vector3(-25.0, 0.14, 16.5), Vector3(0.52, 0.28, 9.4), mat_concrete)
	pair_deco(Vector3(-14.0, 0.14, 16.5), Vector3(0.52, 0.28, 9.4), mat_concrete)
	for cx in [-25.0, -14.0]:
		for cz in [12.0, 21.0]:
			pair_deco(Vector3(cx, 1.54, cz), Vector3(0.56, 3.08, 0.56), mat_concrete)
	pair_deco(Vector3(-19.5, 3.06, 21.0), Vector3(11.5, 0.12, 0.56), mat_steel_dark)
	pair_deco(Vector3(-19.5, 3.06, 12.0), Vector3(11.5, 0.12, 0.56), mat_steel_dark)
	pair_deco(Vector3(-25.0, 3.06, 16.5), Vector3(0.56, 0.12, 9.5), mat_steel_dark)
	pair_deco(Vector3(-14.0, 3.06, 16.5), Vector3(0.56, 0.12, 9.5), mat_steel_dark)

	# Window/door frames + corrugated metal awnings over exterior doors.
	_add_pair_frames(Vector3(1, 0, 0), Vector3(0, 0, 21), ops_back)
	_add_pair_frames(Vector3(1, 0, 0), Vector3(0, 0, 12), ops_front)
	_add_pair_frames(Vector3(0, 0, 1), Vector3(-25, 0, 0), ops_west)
	_add_pair_frames(Vector3(0, 0, 1), Vector3(-14, 0, 0), ops_east)
	pair_deco(Vector3(-19.4, 2.55, 21.75), Vector3(2.4, 0.08, 1.1), mat_rust, Vector3(10, 0, 0))
	pair_deco(Vector3(-16.8, 2.55, 11.25), Vector3(2.4, 0.08, 1.1), mat_rust, Vector3(-10, 0, 0))
	pair_deco(Vector3(-13.25, 2.55, 14.2), Vector3(1.1, 0.08, 2.4), mat_rust, Vector3(0, 0, -10))

	# Cool fluorescent interior lighting contrasting the warm dusk yard.
	pair_deco(Vector3(-19.5, 2.9, 16.5), Vector3(2.4, 0.08, 0.28), mat_glow_cool)
	pair_light(Vector3(-19.5, 2.75, 16.5), Color(0.68, 0.85, 1.0), 1.45, 10.5)


func _add_pair_frames(along: Vector3, base: Vector3, ops: Array) -> void:
	MapArt.add_wall_opening_frames(self, along, base, ops, 0.4, mat_steel_dark, mat_concrete)
	MapArt.add_wall_opening_frames(self, along, mirror(base),
		ops.map(func(o): return [-o[1], -o[0], o[2]]), 0.4, mat_steel_dark, mat_concrete)


func _rail_line() -> void:
	# Tracks run along +X in [-11.5, 26.2] and mirrored along -X in [-26.2, 11.5],
	# keeping the Site Office interior floor clean.
	for x in [14.0, 22.0]:
		MapArt.build_rail_track(self, x, -11.5, 26.2, mat_ballast, mat_wood, mat_hazard, false)
		MapArt.build_rail_track(self, -x, -26.2, 11.5, mat_ballast, mat_wood, mat_hazard, false)
		for r in [-0.75, 0.75]:
			deco(Vector3(x + r, 0.055, 7.35), Vector3(0.11, 0.07, 37.7), mat_rail)
			deco(Vector3(-x - r, 0.055, -7.35), Vector3(0.11, 0.07, 37.7), mat_rail)
		# End bumpers snug against the outer perimeter wall.
		pair_deco(Vector3(x, 0.35, 26.0), Vector3(1.7, 0.24, 0.25), mat_hazard)
		for rx in [-0.72, 0.72]:
			pair_deco(Vector3(x + rx, 0.22, 26.0), Vector3(0.12, 0.44, 0.45), mat_steel_dark)

	var cars_a := pair_box(Vector3(14, 1.4, 11), Vector3(3, 2.8, 10), mat_rust)
	var cars_b := pair_box(Vector3(22, 1.4, 5), Vector3(3, 2.8, 8), mat_rust)
	var mats_a := {"hull": mat_rust, "trim": mat_steel_dark, "door": mat_metal,
		"steel": mat_rail, "dark": mat_sky_dark, "stripe": mat_hazard, "wood": mat_wood}
	var mats_b := {"hull": mat_metal, "trim": mat_steel_dark, "door": mat_rust,
		"steel": mat_rail, "dark": mat_sky_dark, "stripe": mat_hazard, "wood": mat_wood}
	for c in cars_a:
		MapArt.dress_boxcar(c.get_child(0) as MeshInstance3D, Vector3(3, 2.8, 10), mats_a)
	for c in cars_b:
		MapArt.dress_boxcar(c.get_child(0) as MeshInstance3D, Vector3(3, 2.8, 8), mats_b)


func _loading_dock() -> void:
	# Raised dock on each team's right: height advantage, one ramp up, a low rail to duck behind.
	pair_box(Vector3(25, 0.6, 20.5), Vector3(9, 1.2, 7), mat_concrete)
	var rails := pair_box(Vector3(25, 1.7, 17.15), Vector3(9, 1.0, 0.3), mat_metal)
	var crates := pair_box(Vector3(27, 1.9, 22), Vector3(1.4, 1.4, 1.4), mat_wood)
	var slope := rad_to_deg(atan2(1.2, 6.0))
	pair_box(Vector3(17.45, 0.47, 22.5), Vector3(6.2, 0.3, 3), mat_wood, slope)

	# Dock hazard curb + ramp stringers/cleats + dressed rail + dock pallets.
	pair_deco(Vector3(25, 1.205, 17.08), Vector3(9.0, 0.04, 0.24), mat_hazard)
	pair_deco(Vector3(20.58, 1.205, 19.0), Vector3(0.24, 0.04, 4.0), mat_hazard)
	pair_deco(Vector3(22.6, 1.26, 22.4), Vector3(1.5, 0.12, 1.3), mat_wood)
	pair_deco(Vector3(17.45, 0.45, 20.92), Vector3(6.25, 0.28, 0.14), mat_steel_dark, Vector3(0, 0, slope))
	pair_deco(Vector3(17.45, 0.45, 24.08), Vector3(6.25, 0.28, 0.14), mat_steel_dark, Vector3(0, 0, slope))
	for k in 7:
		var t := (float(k) + 0.5) / 7.0 - 0.5
		var off := Vector3(t * 5.6, t * 1.12, 0)
		pair_deco(Vector3(17.45, 0.62, 22.5) + off, Vector3(0.08, 0.04, 2.8), mat_steel_dark, Vector3(0, 0, slope))
	for r in rails:
		var m := r.get_child(0) as MeshInstance3D
		MapArt._add_box(m, Vector3(0, 0.46, 0), Vector3(9.05, 0.1, 0.34), mat_hazard, Vector3.ZERO, false)
		for sx in [-4.2, -2.1, 0.0, 2.1, 4.2]:
			MapArt._add_box(m, Vector3(sx, 0.0, 0), Vector3(0.14, 1.04, 0.36), mat_steel_dark)
	for c in crates:
		MapArt.dress_pallet_crate(c.get_child(0) as MeshInstance3D, Vector3(1.4, 1.4, 1.4), mat_wood, mat_strap)


func _scatter() -> void:
	# Between spawn and warehouse.
	var j_list: Array[StaticBody3D] = []
	j_list.append_array(pair_box(Vector3(-5, 0.5, 11), Vector3(2.2, 1.0, 0.5), mat_concrete))
	j_list.append_array(pair_box(Vector3(4, 0.5, 14), Vector3(2.2, 1.0, 0.5), mat_concrete))
	var c_mid := pair_box(Vector3(0, 0.7, 8.5), Vector3(1.6, 1.4, 1.6), mat_wood)
	j_list.append_array(pair_box(Vector3(-9.5, 0.5, 7), Vector3(0.5, 1.0, 2.2), mat_concrete))
	var b_tracks := pair_box(Vector3(8.5, 0.7, 16), Vector3(1.6, 1.4, 1.6), mat_wood)
	var fences := pair_box(Vector3(10, 1.3, 14), Vector3(0.4, 2.6, 6), mat_concrete)    # fence by the tracks
	j_list.append_array(pair_box(Vector3(10.5, 0.5, 6), Vector3(2.2, 1.0, 0.5), mat_concrete))
	# Office side, towards the middle.
	var low_mid := pair_box(Vector3(-17, 0.6, 0), Vector3(6, 1.2, 0.4), mat_concrete)    # low wall on the halfway line
	var c_off := pair_box(Vector3(-21, 0.7, 6), Vector3(1.6, 1.4, 1.6), mat_wood)
	var c_ware := pair_box(Vector3(-11, 0.7, 2), Vector3(1.6, 1.4, 1.6), mat_wood)
	j_list.append_array(pair_box(Vector3(-26.5, 0.5, 1), Vector3(0.5, 1.0, 2.2), mat_concrete))
	# Outside lane past the dock.
	var b_outer := pair_box(Vector3(27, 0.7, 11), Vector3(1.6, 1.4, 1.6), mat_wood)
	j_list.append_array(pair_box(Vector3(26.5, 0.5, 3), Vector3(2.2, 1.0, 0.5), mat_concrete))

	for j in j_list:
		var sz: Vector3 = (j.get_child(1) as CollisionShape3D).shape.size
		MapArt.dress_jersey_barrier(j.get_child(0) as MeshInstance3D, sz, mat_concrete, mat_steel_dark)
	for c in c_mid + c_off + c_ware:
		MapArt.dress_pallet_crate(c.get_child(0) as MeshInstance3D, Vector3(1.6, 1.4, 1.6), mat_wood, mat_strap)
	for b in b_tracks + b_outer:
		MapArt.dress_barrel_pallet(b.get_child(0) as MeshInstance3D, Vector3(1.6, 1.4, 1.6),
			mat_wood, mat_drum_a, mat_drum_b, mat_steel_dark)
	for f in fences:
		MapArt.dress_fence(f.get_child(0) as MeshInstance3D, Vector3(0.4, 2.6, 6), mat_rust, mat_steel_dark)
	for w in low_mid:
		MapArt._add_box(w.get_child(0) as MeshInstance3D, Vector3(0, 0.62, 0), Vector3(6.1, 0.1, 0.5), mat_steel_dark, Vector3.ZERO, false)

	# Soft radial grime and oil decals.
	pair_deco(Vector3(-6, 0.012, 13), Vector3(3.4, 0.015, 2.6), mat_stain)
	pair_deco(Vector3(18, 0.012, -6), Vector3(3.0, 0.015, 4.2), mat_oil)
	pair_deco(Vector3(-2, 0.012, 6), Vector3(2.4, 0.015, 2.2), mat_stain)
	pair_deco(Vector3(14, 0.012, 11), Vector3(3.6, 0.015, 8.5), mat_oil)


func _exterior_backdrop() -> void:
	# 4 corner floodlight towers outside the yard walls.
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			var tower_pos := Vector3(sx * 32.5, 0, sz * 29.0)
			var target := Vector3(sx * 10.0, 0.5, sz * 8.0)
			MapArt.build_floodlight_tower(self, tower_pos, target, mat_steel_dark,
				mat_glow_warm, Color(1.0, 0.78, 0.52), 2.8, 44.0)

	MapArt.build_skyline(self, "yard", mat_sky_dark, mat_sky_mid, mat_beacon)

	if not MapArt.is_headless():
		_make_ash_particles()


func _make_ash_particles() -> void:
	var p := GPUParticles3D.new()
	p.name = "DuskAsh"
	p.position = Vector3(0, 4.5, 0)
	p.amount = 140
	p.lifetime = 8.0
	p.preprocess = 3.0
	p.visibility_aabb = AABB(Vector3(-32, -5, -28), Vector3(64, 12, 56))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(28, 3.5, 25)
	pm.direction = Vector3(0.6, -0.25, 0.35)
	pm.spread = 25.0
	pm.initial_velocity_min = 0.5
	pm.initial_velocity_max = 1.4
	pm.gravity = Vector3(0, -0.08, 0)
	pm.scale_min = 0.7
	pm.scale_max = 1.4
	p.process_material = pm
	var quad := BoxMesh.new()
	quad.size = Vector3(0.04, 0.04, 0.04)
	var qm := StandardMaterial3D.new()
	qm.albedo_color = Color(0.85, 0.65, 0.48, 0.45)
	qm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	qm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	quad.material = qm
	p.draw_pass_1 = quad
	add_child(p)
