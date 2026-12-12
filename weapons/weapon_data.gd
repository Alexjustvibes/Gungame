class_name WeaponData
extends Resource
## Tuning for one gun. Every number here is a starting point for playtests.

@export var display_name := "Gun"
@export var damage := 40.0
@export var head_multiplier := 2.0
@export var falloff_start := 30.0       ## metres of full damage
@export var falloff_end := 60.0         ## damage reaches min_damage_scale here
@export var min_damage_scale := 0.6
@export var fire_interval := 0.4        ## seconds between shots (semi-auto)
@export var mag_size := 5
@export var start_reserve := 10
@export var max_reserve := 15
@export var reload_time := 2.3
@export var equip_time := 0.6
@export var recoil_pitch_deg := 2.4     ## upward kick per shot
@export var recoil_yaw_deg := 0.8       ## random sideways kick per shot
@export var recoil_kept := 0.45         ## share of the kick you must pull down yourself
@export var aim_spread_deg := 0.12      ## spread while aimed and still
@export var hip_spread_deg := 3.5       ## spread when firing without aiming
@export var move_spread_deg := 0.7      ## extra spread at full walk speed
@export var sway_scale := 1.0
@export var loudness := 1.0             ## sound volume scale


## Semi-auto rifle: hard-hitting, few rounds, slow to reload.
static func carbine() -> WeaponData:
	var w := WeaponData.new()
	w.display_name = "Drover Carbine"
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
	w.sway_scale = 1.0
	w.loudness = 1.0
	return w


## Sidearm: weaker, quicker, more rounds, but still no spray-and-pray.
static func pistol() -> WeaponData:
	var w := WeaponData.new()
	w.display_name = "Tally Pistol"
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
	w.sway_scale = 0.8
	w.loudness = 0.7
	return w


func damage_at(distance: float) -> float:
	if distance <= falloff_start:
		return damage
	var t := clampf((distance - falloff_start) / maxf(falloff_end - falloff_start, 0.01), 0.0, 1.0)
	return damage * lerpf(1.0, min_damage_scale, t)
