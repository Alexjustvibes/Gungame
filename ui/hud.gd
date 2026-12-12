extends CanvasLayer
## Minimal HUD for the movement test: an aim reticle that only appears while
## aiming (no hip-fire crosshair, so you have to commit to aiming), a controls
## hint that switches between keyboard and PlayStation buttons, and a debug line.

var player: Player

var _reticle: Control
var _hint: Label
var _debug: Label


func _ready() -> void:
	_reticle = Reticle.new()
	_reticle.set_anchors_preset(Control.PRESET_FULL_RECT)
	_reticle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_reticle)

	_hint = Label.new()
	_hint.position = Vector2(24, 20)
	_hint.add_theme_font_size_override("font_size", 16)
	_hint.add_theme_color_override("font_color", Color(0.85, 0.85, 0.8, 0.85))
	_hint.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	add_child(_hint)

	_debug = Label.new()
	_debug.position = Vector2(24, 860)
	_debug.add_theme_font_size_override("font_size", 14)
	_debug.add_theme_color_override("font_color", Color(0.7, 0.75, 0.7, 0.8))
	add_child(_debug)

	Controls.device_changed.connect(func(_p): _refresh_hint())
	_refresh_hint()


func _refresh_hint() -> void:
	var lines := []
	for a in [["move", "Move"], ["look", "Look"], ["aim", "Aim"], ["sprint", "Sprint (hold)"],
			["crouch", "Crouch"], ["swap_shoulder", "Swap shoulder"], ["pause", "Free mouse"]]:
		lines.append("%s  %s" % [Controls.prompt(a[0]), a[1]])
	_hint.text = "\n".join(lines)


func _process(_delta: float) -> void:
	if player == null:
		return
	(_reticle as Reticle).target_visible = player.is_aiming
	var speed := Vector3(player.velocity.x, 0, player.velocity.z).length()
	var state := "SPRINT" if player.is_sprinting else ("CROUCH" if player.stance == Player.Stance.CROUCH else "STAND")
	if player.is_aiming:
		state += " + AIM"
	_debug.text = "%s   %.1f m/s   %s" % [state, speed, "PS5 pad" if Controls.using_gamepad else "KB/M"]
	_debug.position.y = get_viewport().get_visible_rect().size.y - 40


class Reticle extends Control:
	var target_visible := false
	var _alpha := 0.0

	func _process(delta: float) -> void:
		_alpha = move_toward(_alpha, 1.0 if target_visible else 0.0, delta * 6.0)
		queue_redraw()

	func _draw() -> void:
		if _alpha <= 0.01:
			return
		var c := size * 0.5
		var col := Color(0.95, 0.95, 0.9, 0.9 * _alpha)
		var gap := 7.0
		var tick := 9.0
		draw_circle(c, 1.6, col)
		for d in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
			draw_line(c + d * gap, c + d * (gap + tick), col, 2.0, true)
