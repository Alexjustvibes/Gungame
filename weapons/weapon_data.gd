class_name WeaponData
extends Resource
## Tuning for one gun. Every number here is a starting point for playtests.

enum FireMode { SEMI, AUTO, BURST }

@export var id: StringName = &"carbine"
@export var display_name := "Gun"
@export var slot_type: int = 0          ## 0 = primary, 1 = secondary
@export var fire_mode: int = FireMode.SEMI
@export var burst_count: int = 3
@export var burst_interval: float = 0.08
@export var damage := 40.0
@export var head_multiplier := 2.0
@export var falloff_start := 30.0       ## metres of full damage
@export var falloff_end := 60.0         ## damage reaches min_damage_scale here
@export var min_damage_scale := 0.6
@export var fire_interval := 0.4        ## seconds between shots
@export var mag_size := 5
@export var start_reserve := 10
@export var max_reserve := 15
@export var reload_time := 2.3
@export var shell_reload := false       ## true = loads 1 round per reload_time
@export var equip_time := 0.6
@export var recoil_pitch_deg := 2.4     ## upward kick per shot
@export var recoil_yaw_deg := 0.8       ## random sideways kick per shot
@export var recoil_kept := 0.45         ## share of the kick you must pull down yourself
@export var aim_spread_deg := 0.12      ## spread while aimed and still
@export var hip_spread_deg := 3.5       ## spread when firing without aiming
@export var move_spread_deg := 0.7      ## extra spread at full walk speed
@export var pellets: int = 1
@export var pellet_spread_deg: float = 0.0
@export var bloom_per_shot_deg: float = 0.0
@export var bloom_decay: float = 3.0
@export var max_bloom_deg: float = 2.0
@export var penetration_power: float = 0.0
@export var sway_scale := 1.0
@export var aim_fov: float = 44.0
@export var aim_move_scale: float = 1.0
@export var aim_look_scale: float = 1.0
@export var cam_kick: float = 1.0
@export var loudness := 1.0             ## sound volume scale
@export var tracer_color: Color = Color(1.0, 0.85, 0.55)


## Semi-auto rifle: hard-hitting, few rounds, slow to reload.
static func carbine() -> WeaponData:
	var w := WeaponData.new()
	w.id = &"carbine"
	w.display_name = "Drover Carbine"
	w.slot_type = 0
	w.fire_mode = FireMode.SEMI
	w.damage = 40.0
	w.head_multiplier = 2.0
	w.falloff_start = 35.0
	w.falloff_end = 70.0
	w.fire_interval = 0.45
	w.mag_size = 5
	w.start_reserve = 10
	w.max_reserve = 15
	w.reload_time = 2.3
	w.equip_time = 0.7
	w.recoil_pitch_deg = 2.6
	w.recoil_yaw_deg = 0.9
	w.aim_spread_deg = 0.1
	w.hip_spread_deg = 4.0
	w.move_spread_deg = 0.8
	w.penetration_power = 0.6
	w.sway_scale = 1.0
	w.loudness = 1.0
	return w


## Pump shotgun: devastating up close, shell-by-shell reload, heavy kick.
static func shotgun() -> WeaponData:
	var w := WeaponData.new()
	w.id = &"shotgun"
	w.display_name = "Barrow Pump"
	w.slot_type = 0
	w.fire_mode = FireMode.SEMI
	w.pellets = 8
	w.pellet_spread_deg = 2.4
	w.damage = 11.0
	w.head_multiplier = 1.5
	w.falloff_start = 8.0
	w.falloff_end = 20.0
	w.min_damage_scale = 0.35
	w.fire_interval = 0.85
	w.mag_size = 5
	w.start_reserve = 10
	w.max_reserve = 20
	w.shell_reload = true
	w.reload_time = 0.55
	w.equip_time = 0.7
	w.recoil_pitch_deg = 4.2
	w.recoil_yaw_deg = 1.4
	w.aim_spread_deg = 0.6
	w.hip_spread_deg = 3.2
	w.move_spread_deg = 0.5
	w.penetration_power = 0.15
	w.aim_fov = 48.0
	w.cam_kick = 1.7
	w.sway_scale = 0.9
	w.loudness = 1.25
	w.tracer_color = Color(1.0, 0.78, 0.45)
	return w


## Submachine gun: automatic close-quarters suppression with progressive bloom.
static func smg() -> WeaponData:
	var w := WeaponData.new()
	w.id = &"smg"
	w.display_name = "Kestrel 9mm"
	w.slot_type = 0
	w.fire_mode = FireMode.AUTO
	w.damage = 18.0
	w.head_multiplier = 1.75
	w.falloff_start = 14.0
	w.falloff_end = 32.0
	w.min_damage_scale = 0.5
	w.fire_interval = 0.11
	w.mag_size = 20
	w.start_reserve = 40
	w.max_reserve = 60
	w.reload_time = 1.8
	w.equip_time = 0.55
	w.recoil_pitch_deg = 1.0
	w.recoil_yaw_deg = 0.7
	w.recoil_kept = 0.4
	w.aim_spread_deg = 0.35
	w.hip_spread_deg = 2.8
	w.move_spread_deg = 0.6
	w.bloom_per_shot_deg = 0.35
	w.bloom_decay = 3.2
	w.max_bloom_deg = 2.2
	w.penetration_power = 0.15
	w.aim_fov = 46.0
	w.aim_move_scale = 1.1
	w.cam_kick = 0.75
	w.sway_scale = 0.85
	w.loudness = 0.85
	w.tracer_color = Color(1.0, 0.88, 0.6)
	return w


## Bolt-action marksman rifle: 1-shot headshot, deep zoom, strong cover penetration.
static func marksman() -> WeaponData:
	var w := WeaponData.new()
	w.id = &"marksman"
	w.display_name = "Vesper .308"
	w.slot_type = 0
	w.fire_mode = FireMode.SEMI
	w.damage = 65.0
	w.head_multiplier = 2.0
	w.falloff_start = 50.0
	w.falloff_end = 90.0
	w.min_damage_scale = 0.75
	w.fire_interval = 1.15
	w.mag_size = 4
	w.start_reserve = 8
	w.max_reserve = 12
	w.reload_time = 2.6
	w.equip_time = 0.8
	w.recoil_pitch_deg = 3.8
	w.recoil_yaw_deg = 0.8
	w.aim_spread_deg = 0.04
	w.hip_spread_deg = 5.5
	w.move_spread_deg = 1.2
	w.penetration_power = 1.4
	w.aim_fov = 30.0
	w.aim_look_scale = 0.65
	w.aim_move_scale = 0.85
	w.sway_scale = 1.35
	w.cam_kick = 1.6
	w.loudness = 1.3
	w.tracer_color = Color(1.0, 0.92, 0.7)
	return w


## Sidearm: weaker, quicker, more rounds, but still no spray-and-pray.
static func pistol() -> WeaponData:
	var w := WeaponData.new()
	w.id = &"pistol"
	w.display_name = "Tally Pistol"
	w.slot_type = 1
	w.fire_mode = FireMode.SEMI
	w.damage = 22.0
	w.head_multiplier = 2.0
	w.falloff_start = 15.0
	w.falloff_end = 40.0
	w.min_damage_scale = 0.5
	w.fire_interval = 0.24
	w.mag_size = 8
	w.start_reserve = 16
	w.max_reserve = 24
	w.reload_time = 1.5
	w.equip_time = 0.45
	w.recoil_pitch_deg = 1.4
	w.recoil_yaw_deg = 0.6
	w.aim_spread_deg = 0.2
	w.hip_spread_deg = 3.0
	w.move_spread_deg = 0.6
	w.penetration_power = 0.15
	w.sway_scale = 0.8
	w.loudness = 0.7
	return w


## Heavy revolver sidearm: punchy, accurate, punches through thin wood.
static func revolver() -> WeaponData:
	var w := WeaponData.new()
	w.id = &"revolver"
	w.display_name = "Anvil .357"
	w.slot_type = 1
	w.fire_mode = FireMode.SEMI
	w.damage = 38.0
	w.head_multiplier = 2.1
	w.falloff_start = 18.0
	w.falloff_end = 45.0
	w.min_damage_scale = 0.55
	w.fire_interval = 0.48
	w.mag_size = 6
	w.start_reserve = 12
	w.max_reserve = 18
	w.reload_time = 2.1
	w.equip_time = 0.5
	w.recoil_pitch_deg = 2.8
	w.recoil_yaw_deg = 0.9
	w.aim_spread_deg = 0.14
	w.hip_spread_deg = 3.2
	w.move_spread_deg = 0.7
	w.penetration_power = 0.5
	w.cam_kick = 1.4
	w.sway_scale = 0.95
	w.loudness = 1.05
	w.tracer_color = Color(1.0, 0.82, 0.5)
	return w


static func primaries() -> Array[WeaponData]:
	return [carbine(), shotgun(), smg(), marksman()]


static func secondaries() -> Array[WeaponData]:
	return [pistol(), revolver()]


static func by_id(weapon_id: StringName) -> WeaponData:
	for w in primaries():
		if w.id == weapon_id:
			return w
	for w in secondaries():
		if w.id == weapon_id:
			return w
	return carbine()


static func index_of_primary(weapon_id: StringName) -> int:
	var list := primaries()
	for i in list.size():
		if list[i].id == weapon_id:
			return i
	return 0


static func index_of_secondary(weapon_id: StringName) -> int:
	var list := secondaries()
	for i in list.size():
		if list[i].id == weapon_id:
			return i
	return 0


func damage_at(distance: float) -> float:
	if distance <= falloff_start:
		return damage
	var t := clampf((distance - falloff_start) / maxf(falloff_end - falloff_start, 0.01), 0.0, 1.0)
	return damage * lerpf(1.0, min_damage_scale, t)
