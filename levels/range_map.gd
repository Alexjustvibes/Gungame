class_name RangeMap
extends GameMap
## The firing-range greybox for offline practice (and the tests).
## Has waist-high cover, shoulder-high cover, full walls, a crawl tunnel,
## a ramp and a long lane.

## Player spawn points: [position, facing yaw]. Two at each end of the range.
const SPAWNS := [
	[Vector3(-3, 0.1, 24), 0.0],
	[Vector3(3, 0.1, 24), 0.0],
	[Vector3(-3, 0.1, -26), PI],
	[Vector3(3, 0.1, -26), PI],
]


func spawn_point(team: int, slot: int) -> Array:
	return SPAWNS[team * 2 + clampi(slot, 0, 1)]


func _make_geometry() -> void:
	# Ground and perimeter.
	box(Vector3(0, -0.5, 0), Vector3(60, 1, 60), mat_ground)
	for s in [-1, 1]:
		box(Vector3(30 * s, 1.75, 0), Vector3(1, 3.5, 60), mat_concrete)
		box(Vector3(0, 1.75, 30 * s), Vector3(60, 3.5, 1), mat_concrete)

	# Waist-high cover lane (crouch behind these).
	for i in 5:
		box(Vector3(-8 + i * 4, 0.5, 10), Vector3(2.2, 1.0, 0.5), mat_concrete)
	# Shoulder-high cover (standing peek / crouch hides fully).
	for i in 3:
		box(Vector3(-6 + i * 6, 0.7, 2), Vector3(1.6, 1.4, 1.6), mat_wood)
	# Full-height walls with gaps.
	box(Vector3(-10, 1.3, -6), Vector3(8, 2.6, 0.4), mat_concrete)
	box(Vector3(10, 1.3, -6), Vector3(8, 2.6, 0.4), mat_concrete)
	box(Vector3(0, 1.3, -12), Vector3(0.4, 2.6, 8), mat_concrete)

	# Crawl tunnel: ceiling at 1.5 m, too low to stand (tests auto-stay-crouched).
	box(Vector3(-20, 0.75, -2), Vector3(0.4, 1.5, 8), mat_metal)
	box(Vector3(-17.6, 0.75, -2), Vector3(0.4, 1.5, 8), mat_metal)
	box(Vector3(-18.8, 1.65, -2), Vector3(2.8, 0.3, 8), mat_metal)

	# Ramp up to a raised platform.
	var ramp := box(Vector3(18, 0.6, 6), Vector3(3, 0.3, 7), mat_wood)
	ramp.rotation_degrees.x = 12.0
	box(Vector3(18, 0.75, -2), Vector3(5, 1.5, 9), mat_concrete)

	# Scattered crates along the long lane.
	for p in [Vector3(-14, 0.4, 16), Vector3(14, 0.4, 14), Vector3(-4, 0.4, -20), Vector3(6, 0.4, -22)]:
		box(p, Vector3(0.8, 0.8, 0.8), mat_wood)
