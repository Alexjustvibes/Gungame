class_name CinderYard
extends GameMap
## CINDER YARD: a derelict freight yard at dusk, built for 2v2.
## Every piece is mirrored through the centre (x, z -> -x, -z), so both teams
## get exactly the same map. Neither spawn can see the other.
##
##   RUST spawn (z = -24), behind a blast wall
##        office (their left) .... boxcars + loading dock (their right)
##                    WAREHOUSE (centre, doors + windows)
##        boxcars + loading dock (ASH right) .... office (ASH left)
##   ASH spawn (z = +24), behind a blast wall
##
## Lanes: tight (office + alley), middle (warehouse, mixed cover),
## long (between the boxcars, and the outside lane past the loading dock).

var mat_brick: StandardMaterial3D
var mat_rust: StandardMaterial3D
var mat_stain: StandardMaterial3D
var mat_rail: StandardMaterial3D


func _init() -> void:
	half_extents = Vector2(29.5, 26.5)


func spawn_point(team: int, slot: int) -> Array:
	var x := -2.5 if slot == 0 else 2.5
	if team == 0:
		return [Vector3(x, 0.1, 24.0), 0.0]
	return [Vector3(-x, 0.1, -24.0), PI]


## The spawn pocket: bots that know nothing go and check it, then search around it.
func team_area(team: int) -> Vector3:
	return Vector3(0, 0, 23.0 if team == 0 else -23.0)


func _env_settings() -> Dictionary:
	# Dusk: low warm sun, long shadows, cold haze, washed-out colour.
	return {"sky_top": Color(0.27, 0.3, 0.35), "sky_horizon": Color(0.62, 0.54, 0.46),
		"fog": Color(0.5, 0.47, 0.43), "fog_density": 0.017, "ambient": 0.55,
		"sun_rot": Vector3(-20, 125, 0), "sun_color": Color(1.0, 0.78, 0.58), "sun_energy": 1.0,
		"saturation": 0.62, "contrast": 1.12}


func _make_materials() -> void:
	super()
	mat_ground = mat(Color(0.2, 0.19, 0.17), 1.0)
	mat_brick = mat(Color(0.4, 0.3, 0.26), 0.95)
	mat_rust = mat(Color(0.38, 0.22, 0.15), 0.8)
	mat_rust.metallic = 0.3
	mat_stain = mat(Color(0.1, 0.1, 0.09), 0.4)
	mat_rail = mat(Color(0.3, 0.27, 0.24), 0.5)
	mat_rail.metallic = 0.6


# --- mirrored building blocks ------------------------------------------------------------

static func mirror(p: Vector3) -> Vector3:
	return Vector3(-p.x, p.y, -p.z)


func pair_box(pos: Vector3, size: Vector3, material: Material) -> void:
	box(pos, size, material)
	box(mirror(pos), size, material)


func pair_deco(pos: Vector3, size: Vector3, material: Material) -> void:
	deco(pos, size, material)
	deco(mirror(pos), size, material)


func pair_wall_x(z: float, x0: float, x1: float, openings: Array, material: Material) -> void:
	wall_x(z, x0, x1, openings, material)
	wall_x(-z, -x1, -x0, openings.map(func(o): return [-o[1], -o[0], o[2]]), material)


func pair_wall_z(x: float, z0: float, z1: float, openings: Array, material: Material) -> void:
	wall_z(x, z0, z1, openings, material)
	wall_z(-x, -z1, -z0, openings.map(func(o): return [-o[1], -o[0], o[2]]), material)


# --- the yard ---------------------------------------------------------------------------

func _make_geometry() -> void:
	# Ground and perimeter.
	box(Vector3(0, -0.5, 0), Vector3(64, 1, 58), mat_ground)
	for s in [-1, 1]:
		box(Vector3(30.5 * s, 2.0, 0), Vector3(1, 4, 58), mat_concrete)
		box(Vector3(0, 2.0, 27.5 * s), Vector3(62, 4, 1), mat_concrete)

	_spawns()
	_warehouse()
	_office()
	_rail_line()
	_loading_dock()
	_scatter()


func _spawns() -> void:
	# Blast wall in front of each spawn: nobody sees into a spawn from across the map.
	pair_box(Vector3(0, 1.5, 20), Vector3(12, 3, 0.6), mat_concrete)
	# Side wings: a pocket you leave by the back corners, so no long angle sees in.
	pair_box(Vector3(-6.3, 1.5, 21.5), Vector3(0.6, 3, 3.6), mat_concrete)
	pair_box(Vector3(6.3, 1.5, 21.5), Vector3(0.6, 3, 3.6), mat_concrete)
	# Team markings on the ground.
	var ash := mat(Color(0.42, 0.52, 0.6), 0.9)
	var rust := mat(Color(0.62, 0.36, 0.24), 0.9)
	deco(Vector3(0, 0.01, 24), Vector3(9, 0.02, 3.5), ash)
	deco(Vector3(0, 0.01, -24), Vector3(9, 0.02, 3.5), rust)


func _warehouse() -> void:
	# Open-roofed shell in the middle: doors on every side, windows at cover height.
	pair_wall_x(4.5, -7, 7, [[-4.8, -3.0, "door"], [1.0, 3.5, "window"]], mat_concrete)
	pair_wall_z(7, -4.5, 4.5, [[0.6, 2.4, "door"]], mat_concrete)
	box(Vector3(0, 1.5, 0), Vector3(0.6, 3, 0.6), mat_concrete)           # centre pillar
	pair_box(Vector3(-3, 0.7, 1.5), Vector3(1.6, 1.4, 1.6), mat_wood)     # crates inside
	pair_box(Vector3(2.5, 0.5, 2.3), Vector3(2.2, 1.0, 0.5), mat_concrete)


func _office() -> void:
	# Brick site office on each team's left, with an alley behind it.
	pair_wall_x(21, -25, -14, [[-20.2, -18.6, "door"]], mat_brick)
	pair_wall_x(12, -25, -14, [[-23.0, -21.0, "window"], [-17.6, -16.0, "door"]], mat_brick)
	pair_wall_z(-25, 12, 21, [[15.5, 17.5, "window"]], mat_brick)
	pair_wall_z(-14, 12, 21, [[13.4, 15.0, "door"], [17.5, 19.5, "window"]], mat_brick)
	pair_box(Vector3(-19.5, 0.7, 16.5), Vector3(1.6, 1.4, 1.6), mat_wood)
	pair_box(Vector3(-22.5, 0.5, 14), Vector3(2.0, 1.0, 1.0), mat_wood)
	pair_box(Vector3(-27.5, 0.7, 8), Vector3(1.6, 1.4, 1.6), mat_wood)    # in the alley


func _rail_line() -> void:
	# Two tracks with abandoned boxcars: long lanes with hard cover.
	for x in [14.0, 22.0]:
		for r in [-0.75, 0.75]:
			pair_deco(Vector3(x + r, 0.03, 0), Vector3(0.12, 0.06, 52), mat_rail)
	pair_box(Vector3(14, 1.4, 11), Vector3(3, 2.8, 10), mat_rust)
	pair_box(Vector3(22, 1.4, 5), Vector3(3, 2.8, 8), mat_rust)


func _loading_dock() -> void:
	# Raised dock on each team's right: height advantage, one ramp up, a low rail to duck behind.
	pair_box(Vector3(25, 0.6, 20.5), Vector3(9, 1.2, 7), mat_concrete)
	pair_box(Vector3(25, 1.7, 17.15), Vector3(9, 1.0, 0.3), mat_metal)
	pair_box(Vector3(27, 1.9, 22), Vector3(1.4, 1.4, 1.4), mat_wood)
	var slope := rad_to_deg(atan2(1.2, 6.0))
	var ramp := box(Vector3(17.45, 0.47, 22.5), Vector3(6.2, 0.3, 3), mat_wood)
	ramp.rotation_degrees.z = slope
	var ramp2 := box(mirror(Vector3(17.45, 0.47, 22.5)), Vector3(6.2, 0.3, 3), mat_wood)
	ramp2.rotation_degrees.z = -slope


func _scatter() -> void:
	# Between spawn and warehouse.
	pair_box(Vector3(-5, 0.5, 11), Vector3(2.2, 1.0, 0.5), mat_concrete)
	pair_box(Vector3(4, 0.5, 14), Vector3(2.2, 1.0, 0.5), mat_concrete)
	pair_box(Vector3(0, 0.7, 8.5), Vector3(1.6, 1.4, 1.6), mat_wood)
	pair_box(Vector3(-9.5, 0.5, 7), Vector3(0.5, 1.0, 2.2), mat_concrete)
	pair_box(Vector3(8.5, 0.7, 16), Vector3(1.6, 1.4, 1.6), mat_wood)
	pair_box(Vector3(10, 1.3, 14), Vector3(0.4, 2.6, 6), mat_concrete)    # fence by the tracks
	pair_box(Vector3(10.5, 0.5, 6), Vector3(2.2, 1.0, 0.5), mat_concrete)
	# Office side, towards the middle.
	pair_box(Vector3(-17, 0.6, 0), Vector3(6, 1.2, 0.4), mat_concrete)    # low wall on the halfway line
	pair_box(Vector3(-21, 0.7, 6), Vector3(1.6, 1.4, 1.6), mat_wood)
	pair_box(Vector3(-11, 0.7, 2), Vector3(1.6, 1.4, 1.6), mat_wood)
	pair_box(Vector3(-26.5, 0.5, 1), Vector3(0.5, 1.0, 2.2), mat_concrete)
	# Outside lane past the dock.
	pair_box(Vector3(27, 0.7, 11), Vector3(1.6, 1.4, 1.6), mat_wood)
	pair_box(Vector3(26.5, 0.5, 3), Vector3(2.2, 1.0, 0.5), mat_concrete)
	# Grime.
	pair_deco(Vector3(-6, 0.015, 13), Vector3(3, 0.02, 2), mat_stain)
	pair_deco(Vector3(18, 0.015, -6), Vector3(2.5, 0.02, 4), mat_stain)
	pair_deco(Vector3(-2, 0.015, 6), Vector3(1.5, 0.02, 1.2), mat_stain)
