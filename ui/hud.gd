extends CanvasLayer
## Test-range HUD. Kept sparse on purpose:
##  - reticle only while aiming (no hip-fire crosshair)
##  - ammo as "in mag / reserve", kits, a thin health bar
##  - a progress bar for reload / swap / heal
##  - hitmarker (red on headshot, bigger on a kill)
##  - the screen bleeds red at the edges when you're hurt

var player: Player

var _reticle: Reticle
var _hint: Label
var _debug: Label
var _ammo: Label
var _weapon: Label
var _kits: Label
var _health_bg: ColorRect
var _health_fill: ColorRect
var _progress_bg: ColorRect
var _progress_fill: ColorRect
var _progress_label: Label
var _vignette: ColorRect
var _center_text: Label
var _hitmarker: HitMarker
var _status: Label
var _extra_hint := ""


func _ready() -> void:
	_vignette = ColorRect.new()
	_vignette.set_anchors_preset(Control.PRESET_FULL_RECT)
	_vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sh := Shader.new()
	sh.code = """
shader_type canvas_item;
uniform float amount = 0.0;
void fragment() {
	vec2 d = UV - vec2(0.5);
	float v = smoothstep(0.25, 0.75, length(d * vec2(1.3, 1.0)));
	COLOR = vec4(0.35, 0.0, 0.0, v * amount);
}
"""
	var mat := ShaderMaterial.new()
	mat.shader = sh
	_vignette.material = mat
	add_child(_vignette)

	_reticle = Reticle.new()
	_reticle.set_anchors_preset(Control.PRESET_FULL_RECT)
	_reticle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_reticle)

	_hitmarker = HitMarker.new()
	_hitmarker.set_anchors_preset(Control.PRESET_FULL_RECT)
	_hitmarker.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_hitmarker)

	_hint = _label(15, Color(0.85, 0.85, 0.8, 0.8))
	_hint.position = Vector2(24, 20)
	_debug = _label(14, Color(0.7, 0.75, 0.7, 0.7))
	_ammo = _label(38, Color(0.92, 0.9, 0.85))
	_ammo.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_weapon = _label(16, Color(0.8, 0.8, 0.75, 0.85))
	_weapon.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_kits = _label(16, Color(0.8, 0.8, 0.75, 0.85))
	_kits.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_center_text = _label(30, Color(0.9, 0.3, 0.25))
	_center_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	_health_bg = _rect(Color(0, 0, 0, 0.45))
	_health_fill = _rect(Color(0.82, 0.8, 0.74))
	_progress_bg = _rect(Color(0, 0, 0, 0.45))
	_progress_fill = _rect(Color(0.9, 0.88, 0.8))
	_progress_label = _label(14, Color(0.9, 0.88, 0.8))
	_progress_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	_status = _label(15, Color(0.85, 0.85, 0.8, 0.85))
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT

	Controls.device_changed.connect(func(_p): _refresh_hint())
	_refresh_hint()
	if player:
		set_player(player)


func set_player(p: Player) -> void:
	if player and player != p and player.combat.hit_confirmed.is_connected(_on_hit):
		player.combat.hit_confirmed.disconnect(_on_hit)
	player = p
	if not player.combat.hit_confirmed.is_connected(_on_hit):
		player.combat.hit_confirmed.connect(_on_hit)


func set_extra_hint(text: String) -> void:
	_extra_hint = text
	_refresh_hint()


func set_status(text: String) -> void:
	_status.text = text


func _label(font_size: int, color: Color) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	add_child(l)
	return l


func _rect(color: Color) -> ColorRect:
	var r := ColorRect.new()
	r.color = color
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(r)
	return r


func _refresh_hint() -> void:
	var lines := []
	for a in [["aim", "Aim"], ["fire", "Fire"], ["reload", "Reload"], ["switch_weapon", "Switch weapon"],
			["heal", "Heal"], ["sprint", "Sprint (hold)"], ["crouch", "Crouch"],
			["swap_shoulder", "Swap shoulder"], ["pause", "Menu"]]:
		lines.append("%s  %s" % [Controls.prompt(a[0]), a[1]])
	if _extra_hint != "":
		lines.append(_extra_hint)
	_hint.text = "\n".join(lines)


func _on_hit(is_head: bool, killed: bool) -> void:
	_hitmarker.show_hit(is_head, killed)
	Fx.play_hitmarker()


func _process(_delta: float) -> void:
	var vp := get_viewport().get_visible_rect().size
	_status.size = Vector2(500, 120)
	_status.position = Vector2(vp.x - 524, 20)
	if player == null:
		return
	var c := player.combat
	var h := player.health

	_reticle.target_visible = player.is_aiming
	_reticle.spread_px = 6.0 + c.sway_degrees() * 6.0

	# Ammo, bottom right.
	_ammo.text = "%d  /  %d" % [c.mag(), c.reserve()]
	_ammo.size = Vector2(300, 50)
	_ammo.position = Vector2(vp.x - 330, vp.y - 110)
	_ammo.add_theme_color_override("font_color", Color(0.9, 0.35, 0.3) if c.mag() == 0 else Color(0.92, 0.9, 0.85))
	_weapon.text = c.weapon().display_name
	_weapon.size = Vector2(300, 24)
	_weapon.position = Vector2(vp.x - 330, vp.y - 140)
	_kits.text = "Health kits: %d" % c.kits
	_kits.size = Vector2(300, 24)
	_kits.position = Vector2(vp.x - 330, vp.y - 58)

	# Health bar, bottom left.
	_health_bg.position = Vector2(24, vp.y - 70)
	_health_bg.size = Vector2(260, 10)
	_health_fill.position = _health_bg.position
	_health_fill.size = Vector2(260 * h.fraction(), 10)
	_health_fill.color = Color(0.82, 0.8, 0.74) if h.fraction() > 0.3 else Color(0.85, 0.3, 0.25)
	(_vignette.material as ShaderMaterial).set_shader_parameter("amount", clampf((0.6 - h.fraction()) / 0.6, 0.0, 1.0) * 0.9)

	# Reload / swap / heal progress under the reticle.
	var busy := c.action != PlayerCombat.Action.NONE
	_progress_bg.visible = busy
	_progress_fill.visible = busy
	_progress_label.visible = busy
	if busy:
		var w := 160.0
		_progress_bg.size = Vector2(w, 5)
		_progress_bg.position = Vector2(vp.x * 0.5 - w * 0.5, vp.y * 0.5 + 60)
		_progress_fill.position = _progress_bg.position
		_progress_fill.size = Vector2(w * c.busy_fraction(), 5)
		_progress_label.text = ["", "RELOADING", "SWITCHING", "HEALING"][c.action]
		_progress_label.size = Vector2(w, 20)
		_progress_label.position = _progress_bg.position + Vector2(0, 10)

	_center_text.visible = player.is_dead
	_center_text.text = "YOU'RE DOWN"
	_center_text.size = Vector2(vp.x, 40)
	_center_text.position = Vector2(0, vp.y * 0.38)

	var speed := Vector3(player.velocity.x, 0, player.velocity.z).length()
	var state := "SPRINT" if player.is_sprinting else ("CROUCH" if player.stance == Player.Stance.CROUCH else "STAND")
	if player.is_aiming:
		state += " + AIM"
	_debug.text = "%s   %.1f m/s   HP %d   sway %.2f°   %s" % [state, speed, h.hp, c.sway_degrees(),
		"PS5 pad" if Controls.using_gamepad else "KB/M"]
	_debug.position = Vector2(24, vp.y - 44)


class Reticle extends Control:
	var target_visible := false
	var spread_px := 7.0
	var _alpha := 0.0

	func _process(delta: float) -> void:
		_alpha = move_toward(_alpha, 1.0 if target_visible else 0.0, delta * 6.0)
		queue_redraw()

	func _draw() -> void:
		if _alpha <= 0.01:
			return
		var c := size * 0.5
		var col := Color(0.95, 0.95, 0.9, 0.9 * _alpha)
		var tick := 8.0
		draw_circle(c, 1.6, col)
		for d in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
			draw_line(c + d * spread_px, c + d * (spread_px + tick), col, 2.0, true)


class HitMarker extends Control:
	var _t := 0.0
	var _head := false
	var _kill := false

	func show_hit(head: bool, kill: bool) -> void:
		_t = 0.35 if kill else 0.2
		_head = head
		_kill = kill

	func _process(delta: float) -> void:
		_t = maxf(_t - delta, 0.0)
		queue_redraw()

	func _draw() -> void:
		if _t <= 0.0:
			return
		var c := size * 0.5
		var col := Color(0.9, 0.25, 0.2) if _head else Color(1, 1, 1)
		col.a = clampf(_t / 0.2, 0.0, 1.0)
		var inner := 10.0 if _kill else 8.0
		var outer := 20.0 if _kill else 14.0
		for d in [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
			var n: Vector2 = d.normalized()
			draw_line(c + n * inner, c + n * outer, col, 3.0 if _kill else 2.0, true)
