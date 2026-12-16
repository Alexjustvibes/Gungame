extends Node
## Settings (autoload): central persistent configuration at user://settings.cfg.
## Emits `changed` whenever settings are applied or reset.

signal changed

const CONFIG_PATH := "user://settings.cfg"

# Match / Profile
var player_name := "Player"
var bot_level := "normal"
var fill_bots := true
var map_name := "yard"
var rounds_to_win := 4
var loadout_primary := "carbine"
var loadout_secondary := "pistol"
var loadout_tactical := "smoke"

# Controls
var mouse_sensitivity := 0.0024
var ads_sensitivity_scale := 0.55
var stick_yaw_speed := 2.7
var stick_pitch_speed := 1.9
var stick_deadzone := 0.18
var trigger_deadzone := 0.25
var invert_y := false
var aim_assist_slowdown := true
var crouch_toggle := true
var aim_hold := true
var sprint_hold := true
var prompt_style := "auto"  # "auto" | "ps" | "xbox" | "kbm"

# Camera / HUD
var fov_normal := 60.0
var head_bob_scale := 1.0
var default_shoulder := 1
var hud_scale := 1.0
var reticle_mode := "ads"  # "ads" | "hip_dot" | "always"
var reticle_dynamic := true
var reticle_color := Color(0.92, 0.90, 0.84)
var damage_indicator_alpha := 0.95
var vignette_intensity := 1.0
var show_hints := true
var show_telemetry := false
var hitmarker_enabled := true

# Audio
var master_vol := 1.0
var sfx_vol := 1.0
var ui_vol := 1.0
var ambience_vol := 0.85
var mute_unfocused := false

# Graphics
var display_mode := 0  # 0=windowed, 1=borderless, 2=fullscreen
var vsync := true
var fps_cap := 0
var render_scale := 1.0
var msaa := 2
var ssao := true
var shadows := true

const DEFAULTS := {
	"player_name": "Player",
	"bot_level": "normal",
	"fill_bots": true,
	"map_name": "yard",
	"rounds_to_win": 4,
	"loadout_primary": "carbine",
	"loadout_secondary": "pistol",
	"loadout_tactical": "smoke",
	"mouse_sensitivity": 0.0024,
	"ads_sensitivity_scale": 0.55,
	"stick_yaw_speed": 2.7,
	"stick_pitch_speed": 1.9,
	"stick_deadzone": 0.18,
	"trigger_deadzone": 0.25,
	"invert_y": false,
	"aim_assist_slowdown": true,
	"crouch_toggle": true,
	"aim_hold": true,
	"sprint_hold": true,
	"prompt_style": "auto",
	"fov_normal": 60.0,
	"head_bob_scale": 1.0,
	"default_shoulder": 1,
	"hud_scale": 1.0,
	"reticle_mode": "ads",
	"reticle_dynamic": true,
	"reticle_color": Color(0.92, 0.90, 0.84),
	"damage_indicator_alpha": 0.95,
	"vignette_intensity": 1.0,
	"show_hints": true,
	"show_telemetry": false,
	"hitmarker_enabled": true,
	"master_vol": 1.0,
	"sfx_vol": 1.0,
	"ui_vol": 1.0,
	"ambience_vol": 0.85,
	"mute_unfocused": false,
	"display_mode": 0,
	"vsync": true,
	"fps_cap": 0,
	"render_scale": 1.0,
	"msaa": 2,
	"ssao": true,
	"shadows": true,
}

# [property, config_section, config_key]
const SCHEMA := [
	["player_name", "player", "name"],
	["bot_level", "bots", "level"],
	["fill_bots", "bots", "fill"],
	["map_name", "match", "map_name"],
	["rounds_to_win", "match", "rounds_to_win"],
	["loadout_primary", "loadout", "primary"],
	["loadout_secondary", "loadout", "secondary"],
	["loadout_tactical", "loadout", "tactical"],
	["mouse_sensitivity", "controls", "mouse_sensitivity"],
	["ads_sensitivity_scale", "controls", "ads_sensitivity_scale"],
	["stick_yaw_speed", "controls", "stick_yaw_speed"],
	["stick_pitch_speed", "controls", "stick_pitch_speed"],
	["stick_deadzone", "controls", "stick_deadzone"],
	["trigger_deadzone", "controls", "trigger_deadzone"],
	["invert_y", "controls", "invert_y"],
	["aim_assist_slowdown", "controls", "aim_assist_slowdown"],
	["crouch_toggle", "controls", "crouch_toggle"],
	["aim_hold", "controls", "aim_hold"],
	["sprint_hold", "controls", "sprint_hold"],
	["prompt_style", "controls", "prompt_style"],
	["fov_normal", "camera", "fov_normal"],
	["head_bob_scale", "camera", "head_bob_scale"],
	["default_shoulder", "camera", "default_shoulder"],
	["hud_scale", "hud", "hud_scale"],
	["reticle_mode", "hud", "reticle_mode"],
	["reticle_dynamic", "hud", "reticle_dynamic"],
	["reticle_color", "hud", "reticle_color"],
	["damage_indicator_alpha", "hud", "damage_indicator_alpha"],
	["vignette_intensity", "hud", "vignette_intensity"],
	["show_hints", "hud", "show_hints"],
	["show_telemetry", "hud", "show_telemetry"],
	["hitmarker_enabled", "hud", "hitmarker_enabled"],
	["master_vol", "audio", "master_vol"],
	["sfx_vol", "audio", "sfx_vol"],
	["ui_vol", "audio", "ui_vol"],
	["ambience_vol", "audio", "ambience_vol"],
	["mute_unfocused", "audio", "mute_unfocused"],
	["display_mode", "graphics", "display_mode"],
	["vsync", "graphics", "vsync"],
	["fps_cap", "graphics", "fps_cap"],
	["render_scale", "graphics", "render_scale"],
	["msaa", "graphics", "msaa"],
	["ssao", "graphics", "ssao"],
	["shadows", "graphics", "shadows"],
]

const MSAA_MODES := [
	Viewport.MSAA_DISABLED,
	Viewport.MSAA_2X,
	Viewport.MSAA_4X,
	Viewport.MSAA_8X,
]

var _window_focused := true


func _ready() -> void:
	load_all()
	apply_all()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_window_focused = false
		_apply_audio()
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_window_focused = true
		_apply_audio()


## Load all settings from CONFIG_PATH, preserving defaults for missing keys.
func load_all() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(CONFIG_PATH) != OK:
		_sanitize()
		return
	for entry in SCHEMA:
		var prop: String = entry[0]
		var def: Variant = DEFAULTS[prop]
		var raw: Variant = cfg.get_value(entry[1], entry[2], def)
		set(prop, _coerce(raw, def))
	_sanitize()


## Persist all settings to CONFIG_PATH.
func save() -> void:
	_sanitize()
	var cfg := ConfigFile.new()
	for entry in SCHEMA:
		cfg.set_value(entry[1], entry[2], get(entry[0]))
	cfg.save(CONFIG_PATH)


## Restore every setting to its baseline default and apply immediately.
func reset_defaults() -> void:
	for prop in DEFAULTS:
		set(prop, DEFAULTS[prop])
	apply_all()


## Push current settings to Controls, Net, Audio, DisplayServer, and Viewport.
func apply_all() -> void:
	_sanitize()
	_apply_controls()
	_apply_net()
	_apply_audio()
	_apply_graphics()
	changed.emit()


## Apply scene-specific graphics flags (SSAO / shadows) to a subtree such as a map.
func apply_graphics_to(root: Node) -> void:
	if root == null:
		return
	for node in root.find_children("*", "WorldEnvironment", true, false):
		var we := node as WorldEnvironment
		if we and we.environment:
			we.environment.ssao_enabled = ssao
	for node in root.find_children("*", "DirectionalLight3D", true, false):
		var sun := node as DirectionalLight3D
		if sun:
			sun.shadow_enabled = shadows


func _apply_controls() -> void:
	var ctrl := get_node_or_null("/root/Controls")
	if ctrl == null:
		return
	ctrl.mouse_sensitivity = mouse_sensitivity
	ctrl.stick_yaw_speed = stick_yaw_speed
	ctrl.stick_pitch_speed = stick_pitch_speed
	ctrl.invert_y = invert_y
	if ctrl.has_method("apply_deadzones"):
		ctrl.call("apply_deadzones", stick_deadzone, trigger_deadzone)


func _apply_net() -> void:
	var net := get_node_or_null("/root/Net")
	if net == null:
		return
	net.player_name = player_name
	net.bot_level = bot_level
	net.fill_bots = fill_bots
	net.map_name = map_name
	net.rounds_to_win = rounds_to_win


func _apply_audio() -> void:
	var audio := get_node_or_null("/root/Audio")
	if audio == null or not audio.has_method("set_bus_volume"):
		return
	var effective_master := 0.0 if (mute_unfocused and not _window_focused) else master_vol
	audio.call("set_bus_volume", "Master", effective_master)
	audio.call("set_bus_volume", "SFX", sfx_vol)
	audio.call("set_bus_volume", "UI", ui_vol)
	audio.call("set_bus_volume", "Ambience", ambience_vol)


func _apply_graphics() -> void:
	if DisplayServer.get_name() != "headless":
		match display_mode:
			0:
				DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, false)
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
			1:
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
			2:
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN)
		DisplayServer.window_set_vsync_mode(
			DisplayServer.VSYNC_ENABLED if vsync else DisplayServer.VSYNC_DISABLED
		)
		Engine.max_fps = fps_cap
	var vp := get_viewport()
	if vp != null:
		vp.scaling_3d_scale = render_scale
		vp.msaa_3d = MSAA_MODES[clampi(msaa, 0, MSAA_MODES.size() - 1)]
	var tree := get_tree()
	if tree != null and tree.current_scene != null:
		apply_graphics_to(tree.current_scene)


func _coerce(raw: Variant, def: Variant) -> Variant:
	match typeof(def):
		TYPE_BOOL:
			return bool(raw)
		TYPE_INT:
			return int(raw) if (raw is int or raw is float) else def
		TYPE_FLOAT:
			return float(raw) if (raw is int or raw is float) else def
		TYPE_STRING:
			return str(raw)
		TYPE_COLOR:
			return raw if raw is Color else def
	return def


func _sanitize() -> void:
	player_name = player_name.strip_edges().substr(0, 16).strip_edges()
	if player_name.is_empty():
		player_name = "Player"
	if bot_level not in ["easy", "normal", "hard"]:
		bot_level = "normal"
	if map_name.strip_edges().is_empty():
		map_name = "yard"
	rounds_to_win = clampi(rounds_to_win, 1, 15)
	if loadout_primary.is_empty():
		loadout_primary = "carbine"
	if loadout_secondary.is_empty():
		loadout_secondary = "pistol"
	if loadout_tactical.is_empty():
		loadout_tactical = "smoke"
	mouse_sensitivity = clampf(mouse_sensitivity, 0.0002, 0.02)
	ads_sensitivity_scale = clampf(ads_sensitivity_scale, 0.1, 1.5)
	stick_yaw_speed = clampf(stick_yaw_speed, 0.5, 8.0)
	stick_pitch_speed = clampf(stick_pitch_speed, 0.5, 6.0)
	stick_deadzone = clampf(stick_deadzone, 0.05, 0.5)
	trigger_deadzone = clampf(trigger_deadzone, 0.05, 0.8)
	if prompt_style not in ["auto", "ps", "xbox", "kbm"]:
		prompt_style = "auto"
	fov_normal = clampf(fov_normal, 50.0, 95.0)
	head_bob_scale = clampf(head_bob_scale, 0.0, 2.0)
	default_shoulder = 1 if default_shoulder >= 0 else -1
	hud_scale = clampf(hud_scale, 0.75, 1.4)
	if reticle_mode not in ["ads", "hip_dot", "always"]:
		reticle_mode = "ads"
	damage_indicator_alpha = clampf(damage_indicator_alpha, 0.0, 1.0)
	vignette_intensity = clampf(vignette_intensity, 0.0, 1.5)
	master_vol = clampf(master_vol, 0.0, 1.5)
	sfx_vol = clampf(sfx_vol, 0.0, 1.5)
	ui_vol = clampf(ui_vol, 0.0, 1.5)
	ambience_vol = clampf(ambience_vol, 0.0, 1.5)
	display_mode = clampi(display_mode, 0, 2)
	fps_cap = maxi(fps_cap, 0)
	render_scale = clampf(render_scale, 0.5, 1.25)
	msaa = clampi(msaa, 0, 3)
