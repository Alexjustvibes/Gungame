class_name RangeMap
extends GameMap
## The firing-range proving ground for offline practice (and automated tests).
## Preserves all hardcoded test coordinates while upgrading surfaces to an
## overcast proving ground with yardage lines, culvert styling, platform
## railings, backstop berm, and an overhead shooting shed (non-colliding, y >= 3.5m).

## Player spawn points: [position, facing yaw]. Two at each end of the range.
const SPAWNS := [
	[Vector3(-3, 0.1, 24), 0.0],
	[Vector3(3, 0.1, 24), 0.0],
	[Vector3(-3, 0.1, -26), PI],
	[Vector3(3, 0.1, -26), PI],
]

var mat_asphalt: StandardMaterial3D
var mat_gravel: StandardMaterial3D
var mat_steel_dark: StandardMaterial3D
var mat_hazard: StandardMaterial3D
var mat_paint: StandardMaterial3D
var mat_strap: StandardMaterial3D
var mat_berm: StandardMaterial3D


func spawn_point(team: int, slot: int) -> Array:
	return SPAWNS[team * 2 + clampi(slot, 0, 1)]


func zone_name(pos: Vector3) -> String:
	if pos.x <= -16.5 and pos.z >= -6.5 and pos.z <= 2.5:
		return "Crawl Culvert"
	if pos.x >= 15.0 and pos.z >= -7.0 and pos.z <= 9.5:
		return "Observation Platform"
	if pos.z >= 14.0:
		return "Shooting Deck"
	if pos.z >= 8.0 and pos.z < 14.0:
		return "Low Cover Line"
	return "Downrange"


func _env_settings() -> Dictionary:
	return {"sky_top": Color(0.35, 0.40, 0.45), "sky_horizon": Color(0.62, 0.65, 0.66),
		"ground_horizon": Color(0.34, 0.35, 0.33), "ground_bottom": Color(0.14, 0.14, 0.13),
		"fog": Color(0.56, 0.59, 0.60), "fog_density": 0.011, "fog_aerial": 0.38,
		"ambient": 0.72, "sun_rot": Vector3(-42, -32, 0),
		"sun_color": Color(0.98, 0.95, 0.88), "sun_energy": 0.95, "sun_angle_max": 22.0,
		"saturation": 0.76, "contrast": 1.08, "glow_intensity": 0.3}


func _make_materials() -> void:
	super()
	mat_ground = MapArt.pbr_material("asphalt", Color(0.28, 0.28, 0.27), 0.92, 0.0, Vector3(0.26, 0.26, 0.26), true, &"dirt")
	mat_asphalt = MapArt.pbr_material("asphalt", Color(0.24, 0.25, 0.25), 0.86, 0.0, Vector3(0.32, 0.32, 0.32), true, &"concrete")
	mat_gravel = MapArt.pbr_material("cinder", Color(0.34, 0.31, 0.27), 1.0, 0.0, Vector3(0.45, 0.45, 0.45), true, &"dirt")
	mat_steel_dark = MapArt.pbr_material("rusted_steel", Color(0.20, 0.22, 0.23), 0.55, 0.55, Vector3(0.6, 0.6, 0.6), true, &"metal")
	mat_hazard = MapArt.pbr_material("hazard", Color(0.86, 0.78, 0.50), 0.75, 0.0, Vector3(0.5, 0.5, 0.5), true, &"concrete")
	mat_paint = mat(Color(0.82, 0.80, 0.72), 0.85, &"concrete")
	mat_strap = MapArt.pbr_material("rusted_steel", Color(0.16, 0.17, 0.18), 0.45, 0.7, Vector3(0.8, 0.8, 0.8), true, &"metal")
	mat_berm = MapArt.pbr_material("cinder", Color(0.30, 0.26, 0.21), 1.0, 0.0, Vector3(0.35, 0.35, 0.35), true, &"dirt")


func _make_geometry() -> void:
	# Ground and perimeter (exact original footprints).
	box(Vector3(0, -0.5, 0), Vector3(60, 1, 60), mat_ground)
	for s in [-1, 1]:
		box(Vector3(30 * s, 1.75, 0), Vector3(1, 3.5, 60), mat_concrete)
		box(Vector3(0, 1.75, 30 * s), Vector3(60, 3.5, 1), mat_concrete)

	# Waist-high cover lane (crouch behind these).
	for i in 5:
		var b := box(Vector3(-8 + i * 4, 0.5, 10), Vector3(2.2, 1.0, 0.5), mat_concrete)
		MapArt.dress_jersey_barrier(b.get_child(0) as MeshInstance3D, Vector3(2.2, 1.0, 0.5), mat_concrete, mat_steel_dark)
	# Shoulder-high cover (standing peek / crouch hides fully).
	for i in 3:
		var c := box(Vector3(-6 + i * 6, 0.7, 2), Vector3(1.6, 1.4, 1.6), mat_wood)
		MapArt.dress_pallet_crate(c.get_child(0) as MeshInstance3D, Vector3(1.6, 1.4, 1.6), mat_wood, mat_strap)
	# Full-height walls with gaps.
	for wall_spec in [
		[Vector3(-10, 1.3, -6), Vector3(8, 2.6, 0.4)],
		[Vector3(10, 1.3, -6), Vector3(8, 2.6, 0.4)],
		[Vector3(0, 1.3, -12), Vector3(0.4, 2.6, 8)],
	]:
		var w := box(wall_spec[0], wall_spec[1], mat_concrete)
		_dress_baffle_wall(w.get_child(0) as MeshInstance3D, wall_spec[1])

	# Crawl tunnel: ceiling at 1.5 m, too low to stand (tests auto-stay-crouched).
	box(Vector3(-20, 0.75, -2), Vector3(0.4, 1.5, 8), mat_metal)
	box(Vector3(-17.6, 0.75, -2), Vector3(0.4, 1.5, 8), mat_metal)
	var roof := box(Vector3(-18.8, 1.65, -2), Vector3(2.8, 0.3, 8), mat_metal)
	_dress_culvert(roof.get_child(0) as MeshInstance3D)

	# Ramp up to a raised platform.
	var ramp := box(Vector3(18, 0.6, 6), Vector3(3, 0.3, 7), mat_wood)
	ramp.rotation_degrees.x = 12.0
	box(Vector3(18, 0.75, -2), Vector3(5, 1.5, 9), mat_concrete)
	_dress_observation_platform()

	# Scattered crates along the long lane.
	for p in [Vector3(-14, 0.4, 16), Vector3(14, 0.4, 14), Vector3(-4, 0.4, -20), Vector3(6, 0.4, -22)]:
		var sc := box(p, Vector3(0.8, 0.8, 0.8), mat_wood)
		MapArt.dress_pallet_crate(sc.get_child(0) as MeshInstance3D, Vector3(0.8, 0.8, 0.8), mat_wood, mat_strap)

	_dress_proving_ground()


func _dress_baffle_wall(mesh_parent: MeshInstance3D, size: Vector3) -> void:
	var along_x := size.x >= size.z
	var len := size.x if along_x else size.z
	MapArt._add_box(mesh_parent, Vector3(0, size.y * 0.5 + 0.04, 0),
		Vector3(size.x + 0.1, 0.08, size.z + 0.1), mat_steel_dark, Vector3.ZERO, false)
	for s in [-1.0, 0.0, 1.0]:
		var off := Vector3(s * (len * 0.44), 0, 0) if along_x else Vector3(0, 0, s * (len * 0.44))
		var post := Vector3(0.18, size.y + 0.06, size.z + 0.14) if along_x else Vector3(size.x + 0.14, size.y + 0.06, 0.18)
		MapArt._add_box(mesh_parent, off, post, mat_steel_dark, Vector3.ZERO, false)


func _dress_culvert(roof_mesh: MeshInstance3D) -> void:
	# External arched steel ribs on TOP of the tunnel roof (y >= 1.8m) so interior 1.5m clearance is untouched.
	for rz in [-3.4, -1.7, 0.0, 1.7, 3.4]:
		MapArt._add_box(roof_mesh, Vector3(0, 0.22, rz), Vector3(2.96, 0.14, 0.18), mat_steel_dark)
	for sx in [-1.46, 1.46]:
		MapArt._add_box(roof_mesh, Vector3(sx, -0.75, 0), Vector3(0.1, 1.5, 8.1), mat_steel_dark, Vector3.ZERO, false)
	MapArt._add_box(roof_mesh, Vector3(0, 0.16, 4.02), Vector3(2.9, 0.12, 0.08), mat_hazard, Vector3.ZERO, false)
	MapArt._add_box(roof_mesh, Vector3(0, 0.16, -4.02), Vector3(2.9, 0.12, 0.08), mat_hazard, Vector3.ZERO, false)


func _dress_observation_platform() -> void:
	# Hazard curb + non-colliding steel safety rails around outer edges (entry at z=+2.5 stays open).
	deco(Vector3(18, 1.508, 2.38), Vector3(5.0, 0.02, 0.22), mat_hazard)
	for sx in [15.58, 20.42]:
		deco(Vector3(sx, 2.35, -2.0), Vector3(0.07, 0.07, 8.9), mat_steel_dark)
		deco(Vector3(sx, 1.92, -2.0), Vector3(0.05, 0.05, 8.9), mat_steel_dark)
		for pz in [-6.3, -3.5, -0.5, 2.3]:
			deco(Vector3(sx, 1.95, pz), Vector3(0.08, 0.9, 0.08), mat_steel_dark)
	deco(Vector3(18.0, 2.35, -6.38), Vector3(4.9, 0.07, 0.07), mat_steel_dark)
	deco(Vector3(18.0, 1.92, -6.38), Vector3(4.9, 0.05, 0.05), mat_steel_dark)
	# Ramp traction cleats + side stringers.
	for sx in [16.45, 19.55]:
		deco(Vector3(sx, 0.6, 6.0), Vector3(0.12, 0.34, 7.0), mat_steel_dark, Vector3(12, 0, 0))
	for k in 8:
		var t := (float(k) + 0.5) / 8.0 - 0.5
		var p := Vector3(18.0, 0.76, 6.0) + Vector3(0, -t * 7.0 * sin(deg_to_rad(12.0)), t * 7.0 * cos(deg_to_rad(12.0)))
		deco(p, Vector3(2.8, 0.03, 0.08), mat_steel_dark, Vector3(12, 0, 0))


func _dress_proving_ground() -> void:
	# Asphalt shooting deck + downrange gravel pit.
	deco(Vector3(0, 0.008, 21.0), Vector3(58, 0.016, 17.5), mat_asphalt)
	deco(Vector3(0, 0.004, -8.5), Vector3(58, 0.008, 41.5), mat_gravel)
	deco(Vector3(0, 0.014, 12.2), Vector3(58, 0.02, 0.35), mat_hazard)

	# 10m / 20m / 30m / 40m painted yardage lines (relative to 22m shooting line).
	for z in [12.0, 2.0, -8.0, -18.0]:
		deco(Vector3(0, 0.012, z), Vector3(24.0, 0.01, 0.14), mat_paint)
		for sx in [-12.5, 12.5]:
			deco(Vector3(sx, 0.45, z), Vector3(0.16, 0.9, 0.16), mat_steel_dark)
			deco(Vector3(sx, 0.95, z), Vector3(0.45, 0.28, 0.08), mat_hazard)

	# Backstop earthen/timber berm against the far -Z wall.
	deco(Vector3(0, 0.9, -28.6), Vector3(56, 1.8, 1.8), mat_berm, Vector3(25, 0, 0))
	deco(Vector3(0, 1.8, -29.2), Vector3(56, 0.2, 0.7), mat_wood)

	# Overhead shooting shed canopy (non-colliding, y >= 3.55m so SpringArm3D never snags).
	MapArt.build_roof_truss(self, Vector3(0, 3.65, 22.0), 27.0, 9.0, mat_steel_dark, mat_metal, 4)
	for sx in [-13.2, 13.2]:
		for pz in [17.8, 26.2]:
			deco(Vector3(sx, 1.82, pz), Vector3(0.24, 3.65, 0.24), mat_steel_dark)
