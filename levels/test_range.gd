extends Node3D
## Offline practice range: the range map, one local player, target dummies,
## strafe trolley rails, and an equipment bench near spawn.

const PLAYER_SCENE := preload("res://player/player.tscn")
const HUD_SCRIPT := preload("res://ui/hud.gd")
const PAUSE_SCRIPT := preload("res://ui/pause_menu.gd")
const SPAWN := Vector3(0, 0.1, 18)

var player: Player
var range_map: RangeMap
var _loadout_sig := ""


func _ready() -> void:
	range_map = RangeMap.new()
	add_child(range_map)
	Settings.apply_graphics_to(range_map)

	player = PLAYER_SCENE.instantiate()
	player.position = SPAWN
	player.rotation.y = 0.0
	add_child(player)
	_apply_loadout(true)
	player.health.died.connect(_on_player_died)
	if not Settings.changed.is_connected(_on_settings_changed):
		Settings.changed.connect(_on_settings_changed)
	_make_dummies()
	_make_range_props()

	var hud := CanvasLayer.new()
	hud.set_script(HUD_SCRIPT)
	add_child(hud)
	hud.call("set_player", player)
	hud.call("set_extra_hint", "K  Hurt yourself 25   ·   H  Refill ammo & gear")

	var pause := CanvasLayer.new()
	pause.set_script(PAUSE_SCRIPT)
	add_child(pause)


func _exit_tree() -> void:
	if Settings.changed.is_connected(_on_settings_changed):
		Settings.changed.disconnect(_on_settings_changed)


func _apply_loadout(force := false) -> void:
	if player == null or not is_instance_valid(player):
		return
	var primary := StringName(Settings.loadout_primary)
	var secondary := StringName(Settings.loadout_secondary)
	var tactical := StringName(Settings.loadout_tactical)
	var sig := "%s|%s|%s" % [primary, secondary, tactical]
	if not force and sig == _loadout_sig:
		return
	_loadout_sig = sig
	if player.has_method("set_loadout"):
		player.call("set_loadout", primary, secondary, tactical)
	elif player.has_method("request_loadout"):
		player.request_loadout(primary, secondary, tactical)
	elif player.combat != null:
		player.combat.set_loadout(primary, secondary, tactical)


func _on_settings_changed() -> void:
	_apply_loadout(false)
	Settings.apply_graphics_to(range_map)


func _make_dummies() -> void:
	# [position, strafe metres, crouched behind cover]
	var setups := [
		[Vector3(-3, 0, 6), 0.0, false],     # close, behind the low-cover line
		[Vector3(4, 0, 8.9), 0.0, true],     # crouched behind waist-high cover (head shot only)
		[Vector3(0, 0, -2), 2.5, false],     # mid-range, strafing
		[Vector3(-8, 0, -14), 0.0, false],   # long range past the wall gap
		[Vector3(8, 0, -24), 3.0, false],    # far, strafing (damage falloff)
		[Vector3(18, 1.5, -4), 0.0, false],  # up on the platform
	]
	for d in setups:
		var dummy := TargetDummy.new()
		dummy.position = d[0]
		dummy.strafe_distance = d[1]
		dummy.crouched = d[2]
		add_child(dummy)


func _make_range_props() -> void:
	var rail_mat := MapArt.pbr_material("rusted_steel", Color(0.22, 0.24, 0.25), 0.5, 0.6)
	var bench_top := MapArt.pbr_material("wood", Color(0.38, 0.28, 0.19), 0.85)
	var ammo_green := MapArt.pbr_material("rusted_steel", Color(0.24, 0.30, 0.22), 0.65, 0.25)

	# Trolley rails beneath the strafing dummies (non-colliding).
	for track in [[Vector3(0, 0.02, -2), 5.6], [Vector3(8, 0.02, -24), 6.6]]:
		var pos: Vector3 = track[0]
		var w: float = track[1]
		range_map.deco(pos, Vector3(w, 0.04, 0.55), rail_mat)
		for dz in [-0.18, 0.18]:
			range_map.deco(pos + Vector3(0, 0.03, dz), Vector3(w + 0.15, 0.04, 0.06), rail_mat)

	# Equipment bench near spawn (off to the right, non-colliding).
	var bx := 6.8
	var bz := 20.5
	range_map.deco(Vector3(bx, 0.84, bz), Vector3(2.2, 0.08, 0.9), bench_top)
	for lx in [-0.95, 0.95]:
		for lz in [-0.35, 0.35]:
			range_map.deco(Vector3(bx + lx, 0.42, bz + lz), Vector3(0.08, 0.84, 0.08), rail_mat)
	range_map.deco(Vector3(bx - 0.5, 1.0, bz), Vector3(0.5, 0.24, 0.3), ammo_green)
	range_map.deco(Vector3(bx + 0.55, 0.96, bz + 0.05), Vector3(0.35, 0.16, 0.25), rail_mat)


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	if player == null or not is_instance_valid(player) or player.input_blocked:
		return
	if event.physical_keycode == KEY_K:
		player.health.take_damage(25.0)
	elif event.physical_keycode == KEY_H:
		player.combat.refill()
		var audio := get_node_or_null("/root/Audio")
		if audio != null and audio.has_method("play_pickup"):
			audio.call("play_pickup", player.global_position)


func _on_player_died(_from: Node) -> void:
	await get_tree().create_timer(2.5).timeout
	if not is_instance_valid(player):
		return
	player.global_position = SPAWN
	player.velocity = Vector3.ZERO
	player.revive_full()
