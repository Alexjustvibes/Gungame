extends Node3D
## Offline practice range: the range map, one local player, target dummies.

const PLAYER_SCENE := preload("res://player/player.tscn")
const HUD_SCRIPT := preload("res://ui/hud.gd")
const PAUSE_SCRIPT := preload("res://ui/pause_menu.gd")
const SPAWN := Vector3(0, 0.1, 18)

var player: Player


func _ready() -> void:
	add_child(RangeMap.new())

	player = PLAYER_SCENE.instantiate()
	player.position = SPAWN
	player.rotation.y = 0.0
	add_child(player)
	player.health.died.connect(_on_player_died)
	_make_dummies()

	var hud := CanvasLayer.new()
	hud.set_script(HUD_SCRIPT)
	add_child(hud)
	hud.call("set_player", player)
	hud.call("set_extra_hint", "K  Hurt yourself 25 (test)")

	var pause := CanvasLayer.new()
	pause.set_script(PAUSE_SCRIPT)
	add_child(pause)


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


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_K:
		player.health.take_damage(25.0)


func _on_player_died(_from: Node) -> void:
	await get_tree().create_timer(2.5).timeout
	player.global_position = SPAWN
	player.velocity = Vector3.ZERO
	player.revive_full()
