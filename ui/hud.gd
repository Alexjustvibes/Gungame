extends CanvasLayer
## Tactical HUD for Gungame:
##  - dynamic physics reticle, on-target tint, shot bloom, dry-fire shake, muzzle obstruction cue
##  - tiered hitmarker with pop animation and Audio.play_hitmarker(is_head, killed)
##  - directional damage arc indicator rotating live with camera
##  - 3D team ping markers, downed-teammate edge indicators, throwable trajectory arc
##  - bottom-left vitals card (4x25 segments + damage trail + bleedout countdown) & teammate mini-card
##  - bottom-right weapon card (procedural silhouettes for all 6 guns, cartridge pips, holstered strip, gear)
##  - top-center tactical match header, top-right non-overlapping status & structured kill feed
##  - spectator HUD bar, unified progress bar, match audio cues, and scoreboard

const WEAPON_SHORT := {
	"carbine": "CARBINE",
	"shotgun": "SHOTGUN",
	"smg": "SMG",
	"marksman": "MARKSMAN",
	"pistol": "PISTOL",
	"revolver": "REVOLVER",
	"frag": "FRAG",
	"melee": "MELEE",
}

var player: Player
var match_node: Match

var _vignette: ColorRect
var _world_markers: WorldMarkers
var _damage_ind: DamageIndicator
var _reticle: Reticle
var _hitmarker: HitMarker

# Top-left hints
var _hint_panel: PanelContainer
var _hint: Label
var _extra_hint := ""

# Top-center match header
var _match_header: PanelContainer
var _ash_strip: TeamStrip
var _rust_strip: TeamStrip
var _match_clock: Label
var _match_sub: Label
var _match_point: Label

# Top-right status + structured kill feed (stacked in one VBox -> zero overlap)
var _top_right: VBoxContainer
var _status: Label
var _feed_box: VBoxContainer
var _feed_entries: Array[Dictionary] = []

# Center announcements, downed/out text, unified progress bar, interact prompt
var _announce_panel: PanelContainer
var _announce: Label
var _announce_sub: Label
var _announce_t := 0.0
var _center_text: Label
var _progress_panel: PanelContainer
var _progress_label: Label
var _progress_bar: ProgressBarControl
var _prompt_panel: PanelContainer
var _prompt: Label

# Bottom-center spectator bar & lobby panel
var _spectate_bar: PanelContainer
var _spectate_label: Label
var _lobby_panel: PanelContainer
var _lobby: Label
var _lobby_bar_bg: ColorRect
var _lobby_bar_fill: ColorRect
var _start_progress := 0.0

# Bottom-left vitals & squad cluster
var _vitals_stack: VBoxContainer
var _debug: Label
var _mate_card: PanelContainer
var _mate_pip: ColorRect
var _mate_name: Label
var _mate_status: Label
var _mate_bar: SimpleBarControl
var _vitals_card: PanelContainer
var _hp_num: Label
var _hp_mode: Label
var _stance_badge: Label
var _hp_bar: HealthBarControl

# Bottom-right weapon & gear card
var _weapon_card: PanelContainer
var _weapon_sil: WeaponSilhouette
var _weapon: Label
var _fire_mode: Label
var _ammo_mag: Label
var _ammo_res: Label
var _reload_cue: Label
var _ammo_pips: AmmoPips
var _holster_name: Label
var _holster_ammo: Label
var _holster_glyph: InputGlyph
var _kits_label: Label
var _kits_glyph: InputGlyph
var _tactical: Label

var _scoreboard: Scoreboard

# State tracking
var _last_watch: Player = null
var _trail_hp := 100.0
var _trail_hold := 0.0
var _bleed_display_hp := Health.DOWNED_POOL
var _last_bleed_sync_hp := Health.DOWNED_POOL
var _was_watch_downed := false
var _last_phase := -1
var _last_countdown_sec := -1
var _pulse_t := 0.0


func _ready() -> void:
	add_to_group("hud")
	_build_overlays()
	_build_top_ui()
	_build_center_ui()
	_build_bottom_left()
	_build_bottom_right()

	_scoreboard = Scoreboard.new()
	_scoreboard.visible = false
	add_child(_scoreboard)

	Settings.changed.connect(_on_settings_changed)
	Controls.device_changed.connect(_on_device_changed)
	_refresh_hint()
	if player:
		set_player(player)


func _exit_tree() -> void:
	if Settings.changed.is_connected(_on_settings_changed):
		Settings.changed.disconnect(_on_settings_changed)
	if Controls.device_changed.is_connected(_on_device_changed):
		Controls.device_changed.disconnect(_on_device_changed)
	_disconnect_player(player)
	_disconnect_match(match_node)


func _build_overlays() -> void:
	_vignette = ColorRect.new()
	_vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sh := Shader.new()
	sh.code = """
shader_type canvas_item;
uniform float amount = 0.0;
void fragment() {
	vec2 d = UV - vec2(0.5);
	float v = smoothstep(0.25, 0.75, length(d * vec2(1.3, 1.0)));
	COLOR = vec4(0.38, 0.02, 0.02, v * amount);
}
"""
	var mat := ShaderMaterial.new()
	mat.shader = sh
	_vignette.material = mat
	add_child(_vignette)

	_world_markers = WorldMarkers.new()
	_world_markers.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_world_markers)

	_damage_ind = DamageIndicator.new()
	_damage_ind.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_damage_ind)

	_reticle = Reticle.new()
	_reticle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_reticle)

	_hitmarker = HitMarker.new()
	_hitmarker.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_hitmarker)


func _build_top_ui() -> void:
	# Top-left compact hints panel
	_hint_panel = PanelContainer.new()
	_hint_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint_panel.add_theme_stylebox_override("panel",
		UiStyle.panel_box(UiStyle.CHARCOAL_SOFT, UiStyle.BORDER, 4, 1, 10, 8))
	add_child(_hint_panel)
	_hint = UiStyle.label("", 12, Color(0.86, 0.85, 0.80, 0.88))
	_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint_panel.add_child(_hint)

	# Top-center sleek tactical match header
	_match_header = PanelContainer.new()
	_match_header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_match_header.visible = false
	_match_header.add_theme_stylebox_override("panel",
		UiStyle.panel_box(UiStyle.CHARCOAL, UiStyle.BORDER_BRIGHT, 5, 1, 14, 7))
	add_child(_match_header)

	var hdr_row := HBoxContainer.new()
	hdr_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hdr_row.add_theme_constant_override("separation", 14)
	_match_header.add_child(hdr_row)

	_ash_strip = TeamStrip.new()
	_ash_strip.team_idx = 0
	_ash_strip.align_right = false
	_ash_strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ash_strip.custom_minimum_size = Vector2(148, 42)
	hdr_row.add_child(_ash_strip)

	var center_col := VBoxContainer.new()
	center_col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center_col.add_theme_constant_override("separation", 1)
	center_col.custom_minimum_size = Vector2(118, 42)
	center_col.alignment = BoxContainer.ALIGNMENT_CENTER
	hdr_row.add_child(center_col)

	_match_clock = UiStyle.label("00:00", 20, UiStyle.INK, HORIZONTAL_ALIGNMENT_CENTER)
	_match_clock.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center_col.add_child(_match_clock)

	_match_sub = UiStyle.label("", 11, UiStyle.MUTED, HORIZONTAL_ALIGNMENT_CENTER)
	_match_sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center_col.add_child(_match_sub)

	_match_point = UiStyle.label("MATCH POINT", 10, UiStyle.AMBER, HORIZONTAL_ALIGNMENT_CENTER)
	_match_point.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_match_point.visible = false
	center_col.add_child(_match_point)

	_rust_strip = TeamStrip.new()
	_rust_strip.team_idx = 1
	_rust_strip.align_right = true
	_rust_strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rust_strip.custom_minimum_size = Vector2(148, 42)
	hdr_row.add_child(_rust_strip)

	# Top-right stacked status + structured kill feed (zero overlap)
	_top_right = VBoxContainer.new()
	_top_right.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_top_right.add_theme_constant_override("separation", 8)
	add_child(_top_right)

	_status = UiStyle.label("", 13, Color(0.84, 0.83, 0.78, 0.85), HORIZONTAL_ALIGNMENT_RIGHT)
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status.visible = false
	_top_right.add_child(_status)

	_feed_box = VBoxContainer.new()
	_feed_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_feed_box.add_theme_constant_override("separation", 4)
	_top_right.add_child(_feed_box)


func _build_center_ui() -> void:
	_announce_panel = PanelContainer.new()
	_announce_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_announce_panel.visible = false
	_announce_panel.add_theme_stylebox_override("panel",
		UiStyle.panel_box(UiStyle.CHARCOAL, UiStyle.BORDER_BRIGHT, 5, 1, 24, 10))
	add_child(_announce_panel)

	var ann_col := VBoxContainer.new()
	ann_col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ann_col.add_theme_constant_override("separation", 2)
	_announce_panel.add_child(ann_col)

	_announce = UiStyle.label("", 36, UiStyle.INK, HORIZONTAL_ALIGNMENT_CENTER)
	_announce.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ann_col.add_child(_announce)

	_announce_sub = UiStyle.label("", 13, UiStyle.AMBER, HORIZONTAL_ALIGNMENT_CENTER)
	_announce_sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_announce_sub.visible = false
	ann_col.add_child(_announce_sub)

	_center_text = UiStyle.label("", 22, UiStyle.CRIMSON, HORIZONTAL_ALIGNMENT_CENTER)
	_center_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_center_text.visible = false
	add_child(_center_text)

	# Unified progress bar card below reticle
	_progress_panel = PanelContainer.new()
	_progress_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_progress_panel.visible = false
	_progress_panel.add_theme_stylebox_override("panel",
		UiStyle.panel_box(UiStyle.CHARCOAL_SOFT, UiStyle.BORDER, 4, 1, 12, 6))
	add_child(_progress_panel)

	var prog_col := VBoxContainer.new()
	prog_col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	prog_col.add_theme_constant_override("separation", 5)
	_progress_panel.add_child(prog_col)

	_progress_label = UiStyle.label("", 12, UiStyle.INK, HORIZONTAL_ALIGNMENT_CENTER)
	_progress_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	prog_col.add_child(_progress_label)

	_progress_bar = ProgressBarControl.new()
	_progress_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_progress_bar.custom_minimum_size = Vector2(180, 6)
	prog_col.add_child(_progress_bar)

	# Interact prompt pill
	_prompt_panel = PanelContainer.new()
	_prompt_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_prompt_panel.visible = false
	_prompt_panel.add_theme_stylebox_override("panel",
		UiStyle.panel_box(UiStyle.CHARCOAL_SOFT, UiStyle.BORDER_BRIGHT, 4, 1, 12, 5))
	add_child(_prompt_panel)

	_prompt = UiStyle.label("", 14, UiStyle.INK, HORIZONTAL_ALIGNMENT_CENTER)
	_prompt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_prompt_panel.add_child(_prompt)

	# Spectator bottom-center bar
	_spectate_bar = PanelContainer.new()
	_spectate_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_spectate_bar.visible = false
	_spectate_bar.add_theme_stylebox_override("panel",
		UiStyle.accent_panel_box(UiStyle.ASH_ACCENT, UiStyle.CHARCOAL_SOLID, 16, 8, 3))
	add_child(_spectate_bar)

	_spectate_label = UiStyle.label("", 14, UiStyle.INK, HORIZONTAL_ALIGNMENT_CENTER)
	_spectate_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_spectate_bar.add_child(_spectate_label)

	# Lobby warm-up banner
	_lobby_panel = PanelContainer.new()
	_lobby_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_lobby_panel.visible = false
	_lobby_panel.add_theme_stylebox_override("panel",
		UiStyle.panel_box(UiStyle.CHARCOAL, UiStyle.BORDER_BRIGHT, 5, 1, 18, 10))
	add_child(_lobby_panel)

	var lobby_col := VBoxContainer.new()
	lobby_col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lobby_col.add_theme_constant_override("separation", 6)
	_lobby_panel.add_child(lobby_col)

	_lobby = UiStyle.label("", 15, UiStyle.INK, HORIZONTAL_ALIGNMENT_CENTER)
	_lobby.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lobby_col.add_child(_lobby)

	_lobby_bar_bg = ColorRect.new()
	_lobby_bar_bg.color = Color(0.18, 0.19, 0.17, 0.9)
	_lobby_bar_bg.custom_minimum_size = Vector2(220, 5)
	_lobby_bar_bg.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_lobby_bar_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_lobby_bar_bg.visible = false
	lobby_col.add_child(_lobby_bar_bg)

	_lobby_bar_fill = ColorRect.new()
	_lobby_bar_fill.color = UiStyle.AMBER
	_lobby_bar_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_lobby_bar_bg.add_child(_lobby_bar_fill)


func _build_bottom_left() -> void:
	_vitals_stack = VBoxContainer.new()
	_vitals_stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vitals_stack.add_theme_constant_override("separation", 8)
	add_child(_vitals_stack)

	# Telemetry readout (only when Settings.show_telemetry == true)
	_debug = UiStyle.label("", 12, Color(0.72, 0.78, 0.72, 0.85))
	_debug.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_debug.visible = false
	_vitals_stack.add_child(_debug)

	# Compact teammate mini-card
	_mate_card = PanelContainer.new()
	_mate_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mate_card.visible = false
	_mate_card.custom_minimum_size = Vector2(288, 0)
	_mate_card.add_theme_stylebox_override("panel",
		UiStyle.panel_box(UiStyle.CHARCOAL_SOFT, UiStyle.BORDER, 4, 1, 12, 7))
	_vitals_stack.add_child(_mate_card)

	var mate_col := VBoxContainer.new()
	mate_col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mate_col.add_theme_constant_override("separation", 4)
	_mate_card.add_child(mate_col)

	var mate_row := HBoxContainer.new()
	mate_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mate_row.add_theme_constant_override("separation", 6)
	mate_col.add_child(mate_row)

	_mate_pip = ColorRect.new()
	_mate_pip.color = UiStyle.ASH_ACCENT
	_mate_pip.custom_minimum_size = Vector2(4, 13)
	_mate_pip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_mate_pip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mate_row.add_child(_mate_pip)

	_mate_name = UiStyle.label("Teammate", 13, UiStyle.INK)
	_mate_name.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mate_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mate_row.add_child(_mate_name)

	_mate_status = UiStyle.label("", 11, UiStyle.MUTED, HORIZONTAL_ALIGNMENT_RIGHT)
	_mate_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mate_row.add_child(_mate_status)

	_mate_bar = SimpleBarControl.new()
	_mate_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mate_bar.custom_minimum_size = Vector2(262, 5)
	mate_col.add_child(_mate_bar)

	# Local / watched vitals card
	_vitals_card = PanelContainer.new()
	_vitals_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vitals_card.custom_minimum_size = Vector2(288, 0)
	_vitals_card.add_theme_stylebox_override("panel",
		UiStyle.accent_panel_box(UiStyle.BORDER_BRIGHT, UiStyle.CHARCOAL, 14, 10, 3))
	_vitals_stack.add_child(_vitals_card)

	var vit_col := VBoxContainer.new()
	vit_col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vit_col.add_theme_constant_override("separation", 6)
	_vitals_card.add_child(vit_col)

	var vit_top := HBoxContainer.new()
	vit_top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vit_top.add_theme_constant_override("separation", 8)
	vit_col.add_child(vit_top)

	_hp_num = UiStyle.label("100", 30, UiStyle.INK)
	_hp_num.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vit_top.add_child(_hp_num)

	_hp_mode = UiStyle.label("HP", 12, UiStyle.MUTED)
	_hp_mode.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hp_mode.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hp_mode.size_flags_vertical = Control.SIZE_SHRINK_END
	vit_top.add_child(_hp_mode)

	_stance_badge = UiStyle.label("STAND · R", 12, UiStyle.MUTED, HORIZONTAL_ALIGNMENT_RIGHT)
	_stance_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stance_badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	vit_top.add_child(_stance_badge)

	_hp_bar = HealthBarControl.new()
	_hp_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hp_bar.custom_minimum_size = Vector2(256, 12)
	vit_col.add_child(_hp_bar)


func _build_bottom_right() -> void:
	_weapon_card = PanelContainer.new()
	_weapon_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_weapon_card.custom_minimum_size = Vector2(316, 0)
	_weapon_card.add_theme_stylebox_override("panel",
		UiStyle.panel_box(UiStyle.CHARCOAL, UiStyle.BORDER, 4, 1, 14, 10))
	add_child(_weapon_card)

	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_theme_constant_override("separation", 6)
	_weapon_card.add_child(col)

	# Top row: weapon silhouette + name / fire mode
	var top_row := HBoxContainer.new()
	top_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_row.add_theme_constant_override("separation", 10)
	col.add_child(top_row)

	_weapon_sil = WeaponSilhouette.new()
	_weapon_sil.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_weapon_sil.custom_minimum_size = Vector2(92, 30)
	_weapon_sil.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	top_row.add_child(_weapon_sil)

	var name_col := VBoxContainer.new()
	name_col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_col.add_theme_constant_override("separation", 1)
	top_row.add_child(name_col)

	_weapon = UiStyle.label("", 14, UiStyle.INK, HORIZONTAL_ALIGNMENT_RIGHT)
	_weapon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_col.add_child(_weapon)

	_fire_mode = UiStyle.label("SEMI", 11, UiStyle.MUTED, HORIZONTAL_ALIGNMENT_RIGHT)
	_fire_mode.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_col.add_child(_fire_mode)

	# Middle row: reload cue + large MAG / RESERVE
	var ammo_row := HBoxContainer.new()
	ammo_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ammo_row.add_theme_constant_override("separation", 8)
	col.add_child(ammo_row)

	_reload_cue = UiStyle.label("", 12, UiStyle.CRIMSON)
	_reload_cue.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_reload_cue.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_reload_cue.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	ammo_row.add_child(_reload_cue)

	_ammo_mag = UiStyle.label("0", 34, UiStyle.INK, HORIZONTAL_ALIGNMENT_RIGHT)
	_ammo_mag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ammo_row.add_child(_ammo_mag)

	var slash := UiStyle.label("/", 20, UiStyle.DIM)
	slash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slash.size_flags_vertical = Control.SIZE_SHRINK_END
	ammo_row.add_child(slash)

	_ammo_res = UiStyle.label("0", 20, UiStyle.MUTED, HORIZONTAL_ALIGNMENT_RIGHT)
	_ammo_res.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ammo_res.size_flags_vertical = Control.SIZE_SHRINK_END
	ammo_row.add_child(_ammo_res)

	# Individual cartridge pips
	_ammo_pips = AmmoPips.new()
	_ammo_pips.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ammo_pips.custom_minimum_size = Vector2(286, 9)
	col.add_child(_ammo_pips)

	# Holstered secondary strip
	col.add_child(UiStyle.divider())
	var hol_row := HBoxContainer.new()
	hol_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hol_row.add_theme_constant_override("separation", 8)
	col.add_child(hol_row)

	_holster_glyph = InputGlyph.for_action("switch_weapon", true)
	_holster_glyph.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hol_row.add_child(_holster_glyph)

	_holster_name = UiStyle.label("", 12, UiStyle.MUTED)
	_holster_name.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_holster_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_holster_name.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hol_row.add_child(_holster_name)

	_holster_ammo = UiStyle.label("", 12, UiStyle.MUTED, HORIZONTAL_ALIGNMENT_RIGHT)
	_holster_ammo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_holster_ammo.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hol_row.add_child(_holster_ammo)

	# Gear row: medkits + tactical throwable (keeps _tactical.text starting with Smoke/Frag)
	col.add_child(UiStyle.divider())
	var gear_row := HBoxContainer.new()
	gear_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	gear_row.add_theme_constant_override("separation", 10)
	col.add_child(gear_row)

	var kit_box := HBoxContainer.new()
	kit_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	kit_box.add_theme_constant_override("separation", 6)
	kit_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gear_row.add_child(kit_box)

	_kits_glyph = InputGlyph.for_action("heal", true, UiStyle.SAGE)
	_kits_glyph.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	kit_box.add_child(_kits_glyph)

	_kits_label = UiStyle.label("Medkit: 1", 13, UiStyle.INK)
	_kits_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_kits_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	kit_box.add_child(_kits_label)

	_tactical = UiStyle.label("Smoke: 1", 13, UiStyle.ASH_ACCENT, HORIZONTAL_ALIGNMENT_RIGHT)
	_tactical.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tactical.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	gear_row.add_child(_tactical)


# --- Public API ---------------------------------------------------------------

func set_player(p: Player) -> void:
	if player != p:
		_disconnect_player(player)
	player = p
	if player == null:
		return
	if player.combat:
		if not player.combat.hit_confirmed.is_connected(_on_hit):
			player.combat.hit_confirmed.connect(_on_hit)
		if not player.combat.fired.is_connected(_on_fired):
			player.combat.fired.connect(_on_fired)
		if not player.combat.dry_fired.is_connected(_on_dry_fired):
			player.combat.dry_fired.connect(_on_dry_fired)
	if player.health:
		if not player.health.damage_cue.is_connected(_on_damage_cue):
			player.health.damage_cue.connect(_on_damage_cue)
		_trail_hp = player.health.hp
		_bleed_display_hp = player.health.hp
		_last_bleed_sync_hp = player.health.hp
	_last_watch = player


func set_match(m: Match) -> void:
	if match_node != m:
		_disconnect_match(match_node)
	match_node = m
	_last_phase = m.phase if m else -1
	_last_countdown_sec = -1
	if match_node == null:
		return
	if not match_node.event.is_connected(_on_match_event):
		match_node.event.connect(_on_match_event)
	if match_node.has_signal("feed_event") and not match_node.feed_event.is_connected(_on_feed_event):
		match_node.feed_event.connect(_on_feed_event)
	if not match_node.announcement.is_connected(_on_announce):
		match_node.announcement.connect(_on_announce)
	if not match_node.state_changed.is_connected(_on_match_state):
		match_node.state_changed.connect(_on_match_state)


func set_extra_hint(text: String) -> void:
	_extra_hint = text
	_refresh_hint()


func set_status(text: String) -> void:
	_status.text = text
	_status.visible = not text.strip_edges().is_empty()


func set_start_progress(f: float) -> void:
	_start_progress = clampf(f, 0.0, 1.0)


func show_ping(sender_name: String, pos: Vector3, kind: int) -> void:
	if _world_markers != null:
		_world_markers.add_ping(sender_name, pos, kind)


# --- Signal handlers ----------------------------------------------------------

func _disconnect_player(p: Player) -> void:
	if p == null or not is_instance_valid(p):
		return
	if p.combat:
		if p.combat.hit_confirmed.is_connected(_on_hit):
			p.combat.hit_confirmed.disconnect(_on_hit)
		if p.combat.fired.is_connected(_on_fired):
			p.combat.fired.disconnect(_on_fired)
		if p.combat.dry_fired.is_connected(_on_dry_fired):
			p.combat.dry_fired.disconnect(_on_dry_fired)
	if p.health and p.health.damage_cue.is_connected(_on_damage_cue):
		p.health.damage_cue.disconnect(_on_damage_cue)


func _disconnect_match(m: Match) -> void:
	if m == null or not is_instance_valid(m):
		return
	if m.event.is_connected(_on_match_event):
		m.event.disconnect(_on_match_event)
	if m.has_signal("feed_event") and m.feed_event.is_connected(_on_feed_event):
		m.feed_event.disconnect(_on_feed_event)
	if m.announcement.is_connected(_on_announce):
		m.announcement.disconnect(_on_announce)
	if m.state_changed.is_connected(_on_match_state):
		m.state_changed.disconnect(_on_match_state)


func _on_settings_changed() -> void:
	_refresh_hint()


func _on_device_changed(_is_pad: bool) -> void:
	_refresh_hint()


func _refresh_hint() -> void:
	var lines: Array[String] = []
	for a in [["aim", "Aim"], ["fire", "Fire"], ["reload", "Reload"], ["switch_weapon", "Switch weapon"],
			["tactical", "Throw (hold/release)"], ["melee", "Melee"], ["heal", "Heal"],
			["interact", "Revive / finish"], ["sprint", "Sprint"], ["crouch", "Crouch"],
			["swap_shoulder", "Shoulder"], ["ping", "Ping"], ["scoreboard", "Scoreboard"],
			["pause", "Menu / Loadout"]]:
		lines.append("%s  %s" % [Controls.prompt(a[0]), a[1]])
	if not _extra_hint.is_empty():
		lines.append(_extra_hint)
	_hint.text = "\n".join(lines)


func _on_hit(is_head: bool, killed: bool) -> void:
	if not Settings.hitmarker_enabled:
		return
	_hitmarker.show_hit(is_head, killed)
	UiStyle.play_hitmarker(self, is_head, killed)


func _on_fired(w: WeaponData) -> void:
	if _reticle == null:
		return
	var kick := 5.5 + (w.cam_kick * 3.5 if w != null else 3.0)
	_reticle.add_kick(kick)


func _on_dry_fired() -> void:
	if _reticle != null:
		_reticle.trigger_dry_fire()


func _on_damage_cue(from_pos: Vector3, amount: float, is_head: bool) -> void:
	if _damage_ind != null:
		_damage_ind.push_cue(from_pos, amount, is_head)


func _on_announce(text: String, secs: float) -> void:
	_announce.text = text
	_announce_t = secs
	if text == "FIGHT":
		UiStyle.play_match_cue(self, &"fight_horn")


func _on_match_state() -> void:
	if match_node == null:
		return
	var ph := match_node.phase
	if ph == _last_phase:
		return
	_last_phase = ph
	match ph:
		Match.Phase.COUNTDOWN:
			_last_countdown_sec = -1
		Match.Phase.ROUND_OVER:
			if match_node.round_winner < 0:
				UiStyle.play_match_cue(self, &"round_draw")
			elif player != null and match_node.round_winner == player.team:
				UiStyle.play_match_cue(self, &"round_win")
			else:
				UiStyle.play_match_cue(self, &"round_loss")
		Match.Phase.MATCH_OVER:
			if player != null and match_node.match_winner == player.team:
				UiStyle.play_match_cue(self, &"match_win")
			else:
				UiStyle.play_match_cue(self, &"match_loss")


func _on_match_event(text: String) -> void:
	# Skip combat/revive/bleedout text duplicates when Match emits structured feed_event.
	if match_node != null and match_node.has_signal("feed_event"):
		if text.ends_with(" bled out") or text.contains(" downed ") \
				or text.contains(" killed ") or text.contains(" finished ") \
				or text.contains(" revived "):
			return
	_push_feed_pill(_build_plain_feed_pill(text))


func _on_feed_event(data: Dictionary) -> void:
	_push_feed_pill(_build_structured_feed_pill(data))
	if player != null and player.team >= 0:
		var kind := str(data.get("kind", ""))
		var t_team := int(data.get("target_team", -1))
		var a_team := int(data.get("actor_team", -1))
		var ally_down := kind in ["down", "downed"] and t_team == player.team
		var ally_rev := kind in ["revive", "revived"] and (a_team == player.team or t_team == player.team)
		if ally_down or ally_rev:
			UiStyle.play_match_cue(self, &"feed_alert")


func _push_feed_pill(pill: PanelContainer) -> void:
	if _feed_box == null:
		pill.queue_free()
		return
	_feed_box.add_child(pill)
	_feed_entries.append({"node": pill, "t": 6.0, "max_t": 6.0})
	while _feed_entries.size() > 5:
		var old: Dictionary = _feed_entries.pop_front()
		var n: Node = old.get("node")
		if is_instance_valid(n):
			n.queue_free()


func _build_plain_feed_pill(text: String) -> PanelContainer:
	var pill := PanelContainer.new()
	pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pill.size_flags_horizontal = Control.SIZE_SHRINK_END
	pill.add_theme_stylebox_override("panel",
		UiStyle.panel_box(UiStyle.CHARCOAL_SOFT, UiStyle.BORDER, 3, 1, 10, 4))
	var l := UiStyle.label(text, 13, UiStyle.INK, HORIZONTAL_ALIGNMENT_RIGHT)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pill.add_child(l)
	return pill


func _build_structured_feed_pill(data: Dictionary) -> PanelContainer:
	var kind := str(data.get("kind", ""))
	var actor := str(data.get("actor", ""))
	var actor_team := int(data.get("actor_team", -1))
	var target := str(data.get("target", ""))
	var target_team := int(data.get("target_team", -1))
	var weapon_id := str(data.get("weapon", ""))
	var is_head := bool(data.get("head", false))

	var my_name := player.display_name if player != null else ""
	var involves_me := (not my_name.is_empty()) and (actor == my_name or target == my_name)

	var pill := PanelContainer.new()
	pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pill.size_flags_horizontal = Control.SIZE_SHRINK_END
	if involves_me:
		pill.add_theme_stylebox_override("panel",
			UiStyle.accent_panel_box(UiStyle.AMBER, Color(0.11, 0.10, 0.08, 0.88), 10, 4, 3))
	else:
		pill.add_theme_stylebox_override("panel",
			UiStyle.panel_box(UiStyle.CHARCOAL_SOFT, UiStyle.BORDER, 3, 1, 10, 4))

	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 6)
	pill.add_child(row)

	if not actor.is_empty():
		var a_col := UiStyle.AMBER if actor == my_name else UiStyle.team_color(actor_team, true)
		var a_lbl := UiStyle.label(actor, 13, a_col)
		a_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(a_lbl)

	var tags: Array = []
	if weapon_id == "frag":
		tags.append(["[FRAG]", UiStyle.RUST_ACCENT])
	elif weapon_id == "melee":
		tags.append(["[MELEE]", UiStyle.AMBER])
	elif not weapon_id.is_empty():
		tags.append([str(WEAPON_SHORT.get(weapon_id, weapon_id.to_upper())), UiStyle.MUTED])

	match kind:
		"down", "downed":
			tags.append(["[DOWN]", UiStyle.AMBER])
		"finish", "finished":
			tags.append(["[FINISH]", UiStyle.CRIMSON])
		"revive", "revived":
			tags.append(["[REVIVE]", UiStyle.SAGE])
		"bleedout":
			tags.append(["[BLEED OUT]", UiStyle.CRIMSON])
		_:
			if tags.is_empty():
				tags.append(["[KO]", UiStyle.CRIMSON])

	if is_head:
		tags.append(["[HS]", UiStyle.CRIMSON])

	for tag in tags:
		var t_lbl := UiStyle.label(str(tag[0]), 11, tag[1])
		t_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		t_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(t_lbl)

	if not target.is_empty():
		var t_col := UiStyle.AMBER if target == my_name else UiStyle.team_color(target_team, true)
		var t_lbl2 := UiStyle.label(target, 13, t_col)
		t_lbl2.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(t_lbl2)

	return pill


# --- Per-frame update ---------------------------------------------------------

func _process(delta: float) -> void:
	_pulse_t += delta
	var hs: float = Settings.hud_scale
	scale = Vector2(hs, hs)
	var vp := get_viewport().get_visible_rect().size / hs
	for full in [_vignette, _world_markers, _damage_ind, _reticle, _hitmarker]:
		full.position = Vector2.ZERO
		full.size = vp

	_hint_panel.visible = Settings.show_hints
	_hint_panel.position = Vector2(20, 18)

	_top_right.size = Vector2(380, 260)
	_top_right.position = Vector2(vp.x - 400, 18)

	_update_feed(delta)
	_update_scoreboard(vp)
	_update_match_ui(delta, vp)

	if player == null:
		_vitals_stack.visible = false
		_weapon_card.visible = false
		_spectate_bar.visible = false
		_progress_panel.visible = false
		_prompt_panel.visible = false
		_center_text.visible = false
		_reticle.target_visible = false
		return

	var watch: Player = player
	if match_node != null:
		var st := match_node.spectate_target()
		if st != null and is_instance_valid(st):
			watch = st
	var spectating := watch != player
	if watch != _last_watch:
		_last_watch = watch
		_trail_hp = watch.health.hp
		_trail_hold = 0.0
		_bleed_display_hp = watch.health.hp
		_last_bleed_sync_hp = watch.health.hp
		_was_watch_downed = watch.is_downed

	var active_cam: Camera3D = watch.camera if watch != null else player.camera
	_damage_ind.update_state(delta, active_cam, Settings.damage_indicator_alpha)
	_world_markers.update_state(delta, active_cam, vp, hs, player, watch, match_node)

	_update_reticle(delta, vp, active_cam, watch, spectating)
	_update_vitals(delta, vp, watch, spectating)
	_update_weapon_card(vp, watch)
	_update_spectator_and_center(vp, watch, spectating)
	_update_progress_and_prompt(vp, watch, spectating)


func _update_feed(delta: float) -> void:
	var keep: Array[Dictionary] = []
	for e in _feed_entries:
		var n: Control = e.get("node") as Control
		if not is_instance_valid(n):
			continue
		var t: float = float(e.t) - delta
		e.t = t
		if t <= 0.0:
			n.queue_free()
			continue
		n.modulate.a = clampf(t / 1.2, 0.0, 1.0)
		keep.append(e)
	_feed_entries = keep


func _update_reticle(_delta: float, vp: Vector2, cam: Camera3D, watch: Player, spectating: bool) -> void:
	var c := watch.combat
	var can_show := not spectating and not watch.is_dead and not watch.is_downed \
		and (match_node == null or match_node.phase != Match.Phase.MATCH_OVER)
	if not can_show:
		_reticle.target_visible = false
		_reticle.muzzle_blocked = false
		_reticle.on_target = false
		return

	var mode: String = Settings.reticle_mode
	_reticle.target_visible = watch.is_aiming or mode == "always" or mode == "hip_dot"
	_reticle.dot_only = (not watch.is_aiming) and mode == "hip_dot"
	_reticle.color = Settings.reticle_color
	_reticle.on_target = c.reticle_on_target
	_reticle.muzzle_blocked = watch.is_aiming and c.muzzle_blocked

	if Settings.reticle_dynamic:
		var fov_deg := cam.fov if cam != null else 60.0
		var half_tan := maxf(tan(deg_to_rad(fov_deg * 0.5)), 0.05)
		var px_per_deg := (vp.y * 0.5 / half_tan) * (PI / 180.0)
		var spread_deg := c.spread_degrees() + c.sway_degrees() * 0.5
		_reticle.spread_px = clampf(spread_deg * px_per_deg, 5.0, 48.0)
	else:
		_reticle.spread_px = 7.0


func _update_vitals(delta: float, vp: Vector2, watch: Player, spectating: bool) -> void:
	_vitals_stack.visible = true
	var h := watch.health
	var c := watch.combat

	# Smooth damage-drain trail
	if h.hp < _trail_hp - 0.5:
		if _trail_hold <= 0.0:
			_trail_hold = 0.28
	else:
		_trail_hp = h.hp
		_trail_hold = 0.0
	if _trail_hold > 0.0:
		_trail_hold = maxf(_trail_hold - delta, 0.0)
	else:
		_trail_hp = move_toward(_trail_hp, h.hp, delta * 55.0)

	# Smooth local bleedout interpolation between 0.5s server updates
	if watch.is_downed:
		if not _was_watch_downed:
			_bleed_display_hp = h.hp
			_last_bleed_sync_hp = h.hp
		elif absf(h.hp - _last_bleed_sync_hp) > 0.05:
			_bleed_display_hp = h.hp
			_last_bleed_sync_hp = h.hp
		else:
			_bleed_display_hp = maxf(_bleed_display_hp - Health.BLEED_PER_SEC * delta, 0.0)
	else:
		_bleed_display_hp = h.hp
		_last_bleed_sync_hp = h.hp
	_was_watch_downed = watch.is_downed

	var team_col := UiStyle.team_color(watch.team, true) if watch.team >= 0 else UiStyle.BORDER_BRIGHT
	_vitals_card.add_theme_stylebox_override("panel",
		UiStyle.accent_panel_box(UiStyle.CRIMSON if watch.is_downed else team_col, UiStyle.CHARCOAL, 14, 10, 3))

	if watch.is_downed:
		var secs := maxi(0, int(ceil(_bleed_display_hp / Health.BLEED_PER_SEC)))
		_hp_num.text = "%ds" % secs
		_hp_num.add_theme_color_override("font_color", UiStyle.CRIMSON)
		_hp_mode.text = "BLEEDING OUT"
		_hp_mode.add_theme_color_override("font_color", UiStyle.AMBER)
		_stance_badge.text = "DOWNED"
		_stance_badge.add_theme_color_override("font_color", UiStyle.CRIMSON)
		_hp_bar.downed = true
		_hp_bar.fraction = clampf(_bleed_display_hp / Health.DOWNED_POOL, 0.0, 1.0)
		_hp_bar.trail_fraction = _hp_bar.fraction
	else:
		var hp_int := maxi(0, int(ceil(h.hp)))
		var frac := clampf(h.hp / maxf(h.max_hp, 1.0), 0.0, 1.0)
		var hp_col := UiStyle.INK if frac > 0.5 else (UiStyle.AMBER if frac > 0.25 else UiStyle.CRIMSON)
		_hp_num.text = str(hp_int)
		_hp_num.add_theme_color_override("font_color", hp_col)
		_hp_mode.text = "HP"
		_hp_mode.add_theme_color_override("font_color", UiStyle.MUTED)
		var st_str := "SPRINT" if watch.is_sprinting else ("CROUCH" if watch.stance == Player.Stance.CROUCH else "STAND")
		var sh_str := "R" if watch.shoulder_side >= 0.0 else "L"
		_stance_badge.text = "%s · %s" % [st_str, sh_str]
		_stance_badge.add_theme_color_override("font_color", UiStyle.AMBER if watch.is_aiming else UiStyle.MUTED)
		_hp_bar.downed = false
		_hp_bar.fraction = frac
		_hp_bar.trail_fraction = clampf(_trail_hp / maxf(h.max_hp, 1.0), 0.0, 1.0)
	_hp_bar.pulse = _pulse_t
	_hp_bar.queue_redraw()

	# Vignette: suppressed cleanly while spectating another player
	var vig_amount := 0.0
	if not spectating and not player.is_dead:
		var v_frac := clampf(h.fraction(), 0.0, 1.0)
		vig_amount = clampf((0.6 - v_frac) / 0.6, 0.0, 1.0) * 0.9 * Settings.vignette_intensity
		if player.is_downed:
			vig_amount = maxf(vig_amount, (0.55 + 0.15 * sin(_pulse_t * 4.5)) * Settings.vignette_intensity)
	(_vignette.material as ShaderMaterial).set_shader_parameter("amount", vig_amount)

	# Teammate mini-card (hidden if spectating or no teammate)
	var mate: Player = null
	if not spectating and match_node != null and player.team >= 0:
		for p in match_node.team_players(player.team):
			if p != player:
				mate = p
				break
	_mate_card.visible = mate != null
	if mate != null:
		var m_col := UiStyle.team_color(mate.team, true)
		_mate_pip.color = UiStyle.CRIMSON if mate.is_downed else (UiStyle.DIM if mate.is_dead else m_col)
		_mate_name.text = mate.display_name
		_mate_name.add_theme_color_override("font_color", UiStyle.MUTED if mate.is_dead else UiStyle.INK)
		if mate.is_dead:
			_mate_status.text = "OUT"
			_mate_status.add_theme_color_override("font_color", UiStyle.DIM)
			_mate_bar.fraction = 0.0
			_mate_bar.fill_color = UiStyle.DIM
		elif mate.is_downed:
			var m_secs := maxi(0, int(ceil(mate.health.hp / Health.BLEED_PER_SEC)))
			_mate_status.text = "DOWN · %ds" % m_secs
			var blink := UiStyle.CRIMSON if sin(_pulse_t * 7.0) > 0.0 else UiStyle.AMBER
			_mate_status.add_theme_color_override("font_color", blink)
			_mate_bar.fraction = clampf(mate.health.hp / Health.DOWNED_POOL, 0.0, 1.0)
			_mate_bar.fill_color = blink
		else:
			_mate_status.text = "%d HP" % int(ceil(mate.health.hp))
			_mate_status.add_theme_color_override("font_color", UiStyle.MUTED)
			_mate_bar.fraction = clampf(mate.health.hp / maxf(mate.health.max_hp, 1.0), 0.0, 1.0)
			_mate_bar.fill_color = m_col if _mate_bar.fraction > 0.3 else UiStyle.AMBER
		_mate_bar.queue_redraw()

	# Telemetry readout (only when Settings.show_telemetry == true)
	_debug.visible = Settings.show_telemetry
	if _debug.visible:
		var speed := Vector3(watch.velocity.x, 0, watch.velocity.z).length()
		var st_dbg := "SPRINT" if watch.is_sprinting else ("CROUCH" if watch.stance == Player.Stance.CROUCH else "STAND")
		if watch.is_aiming:
			st_dbg += " + AIM"
		_debug.text = "%s  ·  %.1f m/s  ·  sway %.2f°  ·  %s" % [
			st_dbg, speed, c.sway_degrees(), "PAD" if Controls.using_gamepad else "KB/M"
		]

	_vitals_stack.reset_size()
	_vitals_stack.position = Vector2(24, vp.y - _vitals_stack.size.y - 24)


func _update_weapon_card(vp: Vector2, watch: Player) -> void:
	_weapon_card.visible = true
	var c := watch.combat
	var w := c.weapon()
	var mag := c.mag()
	var res := c.reserve()

	_weapon_sil.weapon_id = w.id
	_weapon_sil.tint = UiStyle.INK if mag > 0 else UiStyle.MUTED
	_weapon_sil.queue_redraw()

	_weapon.text = w.display_name.to_upper()
	var fm := "AUTO" if w.fire_mode == WeaponData.FireMode.AUTO else (
		"BURST" if w.fire_mode == WeaponData.FireMode.BURST else (
		"PUMP" if w.shell_reload else ("BOLT" if w.id == &"marksman" else "SEMI")))
	_fire_mode.text = fm

	var low_thresh := maxi(1, int(ceil(float(w.mag_size) * 0.25)))
	var is_empty := mag == 0
	var is_low := mag <= low_thresh
	var pulse_col := UiStyle.CRIMSON.lerp(UiStyle.AMBER, 0.5 + 0.5 * sin(_pulse_t * 7.5))

	_ammo_mag.text = str(mag)
	_ammo_mag.add_theme_color_override("font_color",
		pulse_col if is_empty else (UiStyle.AMBER if is_low else UiStyle.INK))
	_ammo_res.text = str(res)
	_ammo_res.add_theme_color_override("font_color", UiStyle.DIM if res == 0 else UiStyle.MUTED)

	if is_empty and res == 0:
		_reload_cue.text = "EMPTY"
		_reload_cue.add_theme_color_override("font_color", UiStyle.CRIMSON)
	elif is_low and res > 0 and c.action != PlayerCombat.Action.RELOAD:
		_reload_cue.text = "RELOAD [%s]" % Controls.prompt("reload")
		_reload_cue.add_theme_color_override("font_color", pulse_col if is_empty else UiStyle.AMBER)
	else:
		_reload_cue.text = ""

	_ammo_pips.mag = mag
	_ammo_pips.mag_size = w.mag_size
	_ammo_pips.is_shotgun = w.id == &"shotgun"
	_ammo_pips.low = is_low
	_ammo_pips.queue_redraw()

	# Holstered secondary strip
	if c.weapons.size() > 1:
		var other_idx := (c.current + 1) % c.weapons.size()
		var ow := c.weapons[other_idx]
		_holster_name.text = ow.display_name
		_holster_ammo.text = "%d / %d" % [c.mags[other_idx], c.reserves[other_idx]]
	else:
		_holster_name.text = ""
		_holster_ammo.text = ""

	# Medkit pill
	var can_heal := c.kits > 0 and watch.health.hp < watch.health.max_hp and watch.health.is_up()
	_kits_label.text = "Medkit: %d" % c.kits
	_kits_label.add_theme_color_override("font_color",
		UiStyle.SAGE if can_heal else (UiStyle.INK if c.kits > 0 else UiStyle.DIM))
	_kits_glyph.set_highlight(can_heal, UiStyle.SAGE)

	# Tactical throwable label (MUST begin with "Smoke" or "Frag" for ui_test.gd)
	var t_name := "Frag" if c.tactical_id == &"frag" else "Smoke"
	_tactical.text = "%s: %d   %s" % [t_name, c.tactical_charges, Controls.prompt("tactical")]
	var tact_col := UiStyle.RUST_ACCENT if c.tactical_id == &"frag" else UiStyle.ASH_ACCENT
	if c.tactical_charges <= 0:
		_tactical.add_theme_color_override("font_color", UiStyle.DIM)
	elif c.action == PlayerCombat.Action.THROW:
		_tactical.add_theme_color_override("font_color", Color.WHITE)
	else:
		_tactical.add_theme_color_override("font_color", tact_col)

	_weapon_card.reset_size()
	_weapon_card.position = Vector2(vp.x - _weapon_card.size.x - 24, vp.y - _weapon_card.size.y - 24)


func _update_spectator_and_center(vp: Vector2, watch: Player, spectating: bool) -> void:
	_spectate_bar.visible = spectating
	if spectating:
		var t_col := UiStyle.team_color(watch.team, true)
		_spectate_bar.add_theme_stylebox_override("panel",
			UiStyle.accent_panel_box(t_col, UiStyle.CHARCOAL_SOLID, 16, 8, 3))
		_spectate_label.text = "SPECTATING   ·   %s   ·   HP %d   ·   %s" % [
			watch.display_name, maxi(0, int(ceil(watch.health.hp))), watch.combat.weapon().display_name
		]
		_spectate_bar.reset_size()
		_spectate_bar.position = Vector2((vp.x - _spectate_bar.size.x) * 0.5, vp.y - _spectate_bar.size.y - 26)
		_center_text.visible = false
		return

	_center_text.visible = player.is_dead or player.is_downed
	if player.is_downed:
		var secs := maxi(0, int(ceil(_bleed_display_hp / Health.BLEED_PER_SEC)))
		_center_text.text = "DOWNED  ·  CRAWL TO COVER FOR REVIVE  ·  %ds" % secs
		_center_text.add_theme_color_override("font_color", UiStyle.AMBER)
	elif match_node != null and match_node.phase != Match.Phase.LOBBY:
		_center_text.text = "ELIMINATED  ·  WAITING FOR NEXT ROUND"
		_center_text.add_theme_color_override("font_color", UiStyle.CRIMSON)
	else:
		_center_text.text = "DOWN  ·  RESPAWNING"
		_center_text.add_theme_color_override("font_color", UiStyle.CRIMSON)
	_center_text.size = Vector2(vp.x, 36)
	_center_text.position = Vector2(0, vp.y * 0.36)


func _update_progress_and_prompt(vp: Vector2, watch: Player, spectating: bool) -> void:
	# Unified progress bar: interact_progress always takes priority over combat.action
	var show_prog := false
	var prog_text := ""
	var prog_frac := 0.0
	var prog_col := UiStyle.AMBER

	if watch.interact_target != null and watch.interact_progress > 0.0:
		show_prog = true
		var is_rev := watch.interact_kind == "revive"
		prog_text = "%s %s" % ["REVIVING" if is_rev else "FINISHING", watch.interact_target.display_name.to_upper()]
		prog_frac = clampf(watch.interact_progress / maxf(watch.interact_duration(), 0.01), 0.0, 1.0)
		prog_col = UiStyle.SAGE if is_rev else UiStyle.CRIMSON
	elif watch.combat.action != PlayerCombat.Action.NONE:
		var act := watch.combat.action
		show_prog = true
		prog_frac = clampf(watch.combat.busy_fraction(), 0.0, 1.0)
		match act:
			PlayerCombat.Action.RELOAD:
				prog_text = "RELOADING"
				prog_col = UiStyle.AMBER
			PlayerCombat.Action.SWAP:
				prog_text = "SWITCHING"
				prog_col = UiStyle.INK
			PlayerCombat.Action.HEAL:
				prog_text = "HEALING"
				prog_col = UiStyle.SAGE
			PlayerCombat.Action.THROW:
				var tact_name := "FRAG" if watch.combat.tactical_id == &"frag" else "SMOKE"
				prog_text = "%s  ·  RELEASE %s" % [tact_name, Controls.prompt("tactical")]
				prog_col = UiStyle.RUST_ACCENT if watch.combat.tactical_id == &"frag" else UiStyle.ASH_ACCENT
				if watch.combat.action_time <= 0.0:
					prog_frac = 1.0
			PlayerCombat.Action.MELEE:
				prog_text = "MELEE"
				prog_col = UiStyle.INK
			_:
				show_prog = false

	_progress_panel.visible = show_prog
	if show_prog:
		_progress_label.text = prog_text
		_progress_label.add_theme_color_override("font_color", prog_col)
		_progress_bar.fraction = prog_frac
		_progress_bar.fill_color = prog_col
		_progress_bar.queue_redraw()
		_progress_panel.reset_size()
		_progress_panel.position = Vector2((vp.x - _progress_panel.size.x) * 0.5, vp.y * 0.5 + 58)

	# Contextual revive / finish prompt (local player only, when not already interacting)
	var prompt_text := ""
	var prompt_col := UiStyle.INK
	if not spectating and player.health.is_up() and player.interact_progress <= 0.0:
		for n in get_tree().get_nodes_in_group("players"):
			var o := n as Player
			if o != null and o != player and o.health.downed \
					and o.global_position.distance_to(player.global_position) < Player.INTERACT_RANGE:
				var mate := player.team >= 0 and o.team == player.team
				prompt_text = "Hold %s to %s %s" % [
					Controls.prompt("interact"), "revive" if mate else "finish", o.display_name
				]
				prompt_col = UiStyle.SAGE if mate else UiStyle.CRIMSON
				break
	_prompt_panel.visible = not prompt_text.is_empty()
	if _prompt_panel.visible:
		_prompt.text = prompt_text
		_prompt.add_theme_color_override("font_color", prompt_col)
		_prompt_panel.reset_size()
		_prompt_panel.position = Vector2((vp.x - _prompt_panel.size.x) * 0.5, vp.y * 0.5 + 106)


func _update_scoreboard(vp: Vector2) -> void:
	var show := match_node != null and (Input.is_action_pressed("scoreboard")
		or match_node.phase == Match.Phase.MATCH_OVER)
	_scoreboard.visible = show
	if show:
		_scoreboard.refresh(match_node, player)
		_scoreboard.reset_size()
		_scoreboard.position = Vector2((vp.x - _scoreboard.size.x) * 0.5, maxf(vp.y * 0.14, 78.0))


func _update_match_ui(delta: float, vp: Vector2) -> void:
	var on := match_node != null
	_match_header.visible = on
	if not on:
		_announce_panel.visible = false
		_lobby_panel.visible = false
		return

	var m := match_node
	_ash_strip.update_team(m, player)
	_rust_strip.update_team(m, player)

	var is_match_pt: bool = (m.phase in [Match.Phase.COUNTDOWN, Match.Phase.LIVE, Match.Phase.ROUND_OVER]) \
		and (int(m.score[0]) == m.rounds_to_win - 1 or int(m.score[1]) == m.rounds_to_win - 1)
	_match_point.visible = is_match_pt

	match m.phase:
		Match.Phase.LOBBY:
			_match_clock.text = "LOBBY"
			_match_clock.add_theme_color_override("font_color", UiStyle.AMBER)
			_match_sub.text = "WARM-UP"
		Match.Phase.COUNTDOWN:
			_match_clock.text = "R%d" % maxi(m.round_num, 1)
			_match_clock.add_theme_color_override("font_color", UiStyle.AMBER)
			_match_sub.text = "GET READY"
		Match.Phase.ROUND_OVER:
			_match_clock.text = "ROUND %d" % maxi(m.round_num, 1)
			_match_clock.add_theme_color_override("font_color", UiStyle.INK)
			_match_sub.text = "COMPLETE"
		Match.Phase.MATCH_OVER:
			_match_clock.text = "FINAL"
			_match_clock.add_theme_color_override("font_color", UiStyle.AMBER)
			_match_sub.text = "MATCH OVER"
		_:
			_match_clock.text = UiStyle.format_clock(m.time_left)
			_match_clock.add_theme_color_override("font_color",
				UiStyle.CRIMSON if m.time_left <= 20.0 else UiStyle.INK)
			_match_sub.text = "ROUND %d" % maxi(m.round_num, 1)

	_match_header.reset_size()
	_match_header.position = Vector2((vp.x - _match_header.size.x) * 0.5, 14)

	# Announcements + countdown ticks (3, 2, 1)
	_announce_t = maxf(_announce_t - delta, 0.0)
	var countdown := m.phase == Match.Phase.COUNTDOWN
	if countdown and _announce_t > 0.0 and _announce_t < 3.5:
		var sec := int(ceil(_announce_t))
		_announce.text = "ROUND %d   ·   %d" % [m.round_num, sec]
		if sec in [1, 2, 3] and sec != _last_countdown_sec:
			_last_countdown_sec = sec
			UiStyle.play_match_cue(self, &"countdown_tick")

	var show_ann := _announce_t > 0.0 and not _scoreboard.visible
	_announce_panel.visible = show_ann
	if show_ann:
		if m.phase == Match.Phase.ROUND_OVER:
			var reason := str(Scoreboard.REASON_LABELS.get(m.round_end_reason.to_lower(), "")).strip_edges()
			var sub := "%s  ·  HOLD %s FOR STATS" % [reason, Controls.prompt("scoreboard")] if not reason.is_empty() else "HOLD %s FOR STATS" % Controls.prompt("scoreboard")
			_announce_sub.text = sub
			_announce_sub.visible = true
		else:
			_announce_sub.visible = false
		_announce_panel.modulate.a = clampf(_announce_t / 0.35, 0.0, 1.0)
		_announce_panel.reset_size()
		_announce_panel.position = Vector2((vp.x - _announce_panel.size.x) * 0.5, vp.y * 0.22)

	# Lobby instructions
	_lobby_panel.visible = m.phase == Match.Phase.LOBBY
	if _lobby_panel.visible:
		var info := GameMap.map_info(Net.map_name)
		var lines: Array[String] = [
			"MAP: %s  ·  FIRST TO %d ROUNDS" % [str(info.get("name", Net.map_name)).to_upper(), m.rounds_to_win],
			"%s  Switch team     ·     %s  Loadout & Settings" % [Controls.prompt("switch_team"), Controls.prompt("pause")],
		]
		if m.all_players().any(func(p): return p.is_bot):
			lines.insert(1, "Bots hold in warm-up until match start")
		if Net.solo:
			lines = [lines[0], "Starting solo match..."]
		elif multiplayer.is_server():
			if m.can_start():
				lines.append("Hold %s to start the match" % Controls.prompt("start_match"))
			else:
				lines.append("Need at least one player on each team to start")
		else:
			lines.append("Waiting for host to start the match")
		_lobby.text = "\n".join(lines)
		_lobby_bar_bg.visible = _start_progress > 0.001
		if _lobby_bar_bg.visible:
			_lobby_bar_fill.position = Vector2.ZERO
			_lobby_bar_fill.size = Vector2(_lobby_bar_bg.custom_minimum_size.x * _start_progress, 5.0)
		_lobby_panel.reset_size()
		_lobby_panel.position = Vector2((vp.x - _lobby_panel.size.x) * 0.5, vp.y * 0.74)


# ==============================================================================
# Inner HUD custom controls
# ==============================================================================

class Reticle extends Control:
	var target_visible := false
	var dot_only := false
	var color := Color(0.92, 0.90, 0.84)
	var spread_px := 7.0
	var on_target := false
	var muzzle_blocked := false

	var _alpha := 0.0
	var _kick_px := 0.0
	var _dry_t := 0.0

	func add_kick(px: float) -> void:
		_kick_px = minf(_kick_px + px, 22.0)

	func trigger_dry_fire() -> void:
		_dry_t = 0.24

	func _process(delta: float) -> void:
		_alpha = move_toward(_alpha, 1.0 if target_visible else 0.0, delta * 8.0)
		_kick_px = lerpf(_kick_px, 0.0, 1.0 - exp(-18.0 * delta))
		_dry_t = maxf(_dry_t - delta, 0.0)
		if _alpha > 0.01 or _dry_t > 0.0:
			queue_redraw()

	func _draw() -> void:
		if _alpha <= 0.01 and _dry_t <= 0.0:
			return
		var shake_x := sin(_dry_t * 58.0) * 6.5 * (_dry_t / 0.24) if _dry_t > 0.0 else 0.0
		var c := size * 0.5 + Vector2(shake_x, 0.0)
		var base_col := color
		if _dry_t > 0.0:
			base_col = base_col.lerp(UiStyle.CRIMSON, clampf(_dry_t / 0.24, 0.0, 1.0))
		elif on_target:
			base_col = UiStyle.RUST_ACCENT
		var col := Color(base_col.r, base_col.g, base_col.b, 0.92 * maxf(_alpha, 0.6 if _dry_t > 0.0 else 0.0))
		var shadow := Color(0.0, 0.0, 0.0, 0.55 * col.a)

		draw_circle(c, 2.3, shadow)
		draw_circle(c, 1.5, col)

		if not dot_only:
			var gap := spread_px + _kick_px
			var tick := 8.0
			for d in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
				draw_line(c + d * gap, c + d * (gap + tick), shadow, 3.2, true)
				draw_line(c + d * gap, c + d * (gap + tick), col, 1.8, true)

		if muzzle_blocked and _alpha > 0.2:
			var mc := size * 0.5 + Vector2(18.0, 18.0)
			var amb := Color(UiStyle.AMBER.r, UiStyle.AMBER.g, UiStyle.AMBER.b, 0.92 * _alpha)
			var msh := Color(0.0, 0.0, 0.0, 0.65 * _alpha)
			var r := 4.5
			draw_line(mc + Vector2(-r, -r), mc + Vector2(r, r), msh, 3.2, true)
			draw_line(mc + Vector2(r, -r), mc + Vector2(-r, r), msh, 3.2, true)
			draw_line(mc + Vector2(-r, -r), mc + Vector2(r, r), amb, 1.8, true)
			draw_line(mc + Vector2(r, -r), mc + Vector2(-r, r), amb, 1.8, true)


class HitMarker extends Control:
	var _t := 0.0
	var _max_t := 0.22
	var _head := false
	var _kill := false

	func show_hit(head: bool, kill: bool) -> void:
		_max_t = 0.38 if kill else (0.28 if head else 0.22)
		_t = _max_t
		_head = head
		_kill = kill

	func _process(delta: float) -> void:
		if _t > 0.0:
			_t = maxf(_t - delta, 0.0)
			queue_redraw()

	func _draw() -> void:
		if _t <= 0.0:
			return
		var elapsed := _max_t - _t
		# Snappy pop-in overshoot during first 45 ms
		var pop := 1.0 + 0.35 * (1.0 - clampf(elapsed / 0.045, 0.0, 1.0))
		var alpha := clampf(_t / minf(0.16, _max_t), 0.0, 1.0)
		var c := size * 0.5
		var base := UiStyle.CRIMSON if _head else Color(1.0, 0.98, 0.95)
		var col := Color(base.r, base.g, base.b, alpha)
		var shadow := Color(0.0, 0.0, 0.0, 0.65 * alpha)

		var inner := (9.5 if _kill else 7.5) * pop
		var outer := (19.0 if _kill else 14.5) * pop
		var w := 2.8 if _kill else 2.0

		for d in [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
			var n: Vector2 = d.normalized()
			draw_line(c + n * inner, c + n * outer, shadow, w + 1.6, true)
			draw_line(c + n * inner, c + n * outer, col, w, true)
			if _head:
				var perp := Vector2(-n.y, n.x) * 2.6
				var inner2 := (inner + 2.5)
				var outer2 := (outer + 3.0)
				draw_line(c + n * inner2 + perp, c + n * outer2 + perp, col, 1.5, true)

		if _kill:
			var d_rad := 13.5 * pop
			var kcol := Color(UiStyle.CRIMSON.r, UiStyle.CRIMSON.g, UiStyle.CRIMSON.b, alpha * 0.92)
			var pts := PackedVector2Array([
				c + Vector2(0, -d_rad),
				c + Vector2(d_rad, 0),
				c + Vector2(0, d_rad),
				c + Vector2(-d_rad, 0),
				c + Vector2(0, -d_rad),
			])
			draw_polyline(pts, shadow, 3.2, true)
			draw_polyline(pts, kcol, 1.8, true)


class DamageIndicator extends Control:
	var _cues: Array[Dictionary] = []
	var _cam: Camera3D = null
	var _alpha_scale := 0.95

	func push_cue(from_pos: Vector3, amount: float, is_head: bool) -> void:
		var dur := lerpf(1.05, 1.5, clampf(amount / 60.0, 0.0, 1.0))
		if is_head:
			dur = maxf(dur, 1.45)
		var strength := clampf(amount / 45.0, 0.45, 1.0)
		if _cues.size() >= 4:
			_cues.pop_front()
		_cues.append({
			"from_pos": from_pos,
			"t": dur,
			"max_t": dur,
			"strength": strength,
			"is_head": is_head,
		})
		queue_redraw()

	func update_state(delta: float, cam: Camera3D, alpha_scale: float) -> void:
		_cam = cam
		_alpha_scale = clampf(alpha_scale, 0.0, 1.0)
		if _cues.is_empty():
			return
		var keep: Array[Dictionary] = []
		for cue in _cues:
			var t: float = float(cue.t) - delta
			cue.t = t
			if t > 0.0:
				keep.append(cue)
		_cues = keep
		queue_redraw()

	func _draw() -> void:
		if _cues.is_empty() or _cam == null or not is_instance_valid(_cam) or _alpha_scale <= 0.01:
			return
		var center := size * 0.5
		var radius := 135.0
		var inv_basis := _cam.global_basis.inverse()
		var cam_pos := _cam.global_position
		for cue in _cues:
			var from_pos: Vector3 = cue.from_pos
			var dir_local: Vector3 = inv_basis * (from_pos - cam_pos)
			var planar := Vector2(dir_local.x, dir_local.z)
			var angle := atan2(planar.y, planar.x) if planar.length_squared() > 0.0001 else -PI * 0.5
			var frac := clampf(float(cue.t) / maxf(float(cue.max_t), 0.01), 0.0, 1.0)
			var a := frac * float(cue.strength) * _alpha_scale
			if a <= 0.01:
				continue
			var is_head := bool(cue.is_head)
			var col := Color(UiStyle.CRIMSON.r, UiStyle.CRIMSON.g, UiStyle.CRIMSON.b, a)
			var half_span := 0.34 if is_head else 0.28
			var segs := 10
			var outer_pts := PackedVector2Array()
			var inner_pts := PackedVector2Array()
			for i in range(segs + 1):
				var u := float(i) / float(segs)
				var ang := lerpf(angle - half_span, angle + half_span, u)
				var taper := sin(u * PI)
				var thick := (12.0 if is_head else 9.0) * taper
				var n := Vector2(cos(ang), sin(ang))
				outer_pts.append(center + n * (radius + thick))
				inner_pts.append(center + n * (radius - thick * 0.25))
			var poly := PackedVector2Array()
			for p in outer_pts:
				poly.append(p)
			for i in range(inner_pts.size() - 1, -1, -1):
				poly.append(inner_pts[i])
			draw_colored_polygon(poly, col)
			# Crisp outer chevron apex
			var dir2 := Vector2(cos(angle), sin(angle))
			var perp2 := Vector2(-dir2.y, dir2.x)
			var tip := center + dir2 * (radius + (20.0 if is_head else 16.0))
			var base_l := center + dir2 * (radius + 6.0) - perp2 * 7.0
			var base_r := center + dir2 * (radius + 6.0) + perp2 * 7.0
			var chev_col := Color(1.0, 0.65, 0.35, a) if is_head else Color(1.0, 0.35, 0.28, a)
			draw_colored_polygon(PackedVector2Array([tip, base_l, base_r]), chev_col)


class WorldMarkers extends Control:
	var _pings: Array[Dictionary] = []
	var _cam: Camera3D = null
	var _vp := Vector2(1600, 900)
	var _hs := 1.0
	var _local: Player = null
	var _watch: Player = null
	var _match: Match = null
	var _clock := 0.0

	func add_ping(sender_name: String, pos: Vector3, kind: int) -> void:
		for i in range(_pings.size() - 1, -1, -1):
			if str(_pings[i].sender) == sender_name:
				_pings.remove_at(i)
		while _pings.size() >= 6:
			_pings.pop_front()
		_pings.append({
			"sender": sender_name,
			"pos": pos,
			"kind": kind,
			"t": 5.0,
			"max_t": 5.0,
		})
		queue_redraw()

	func update_state(delta: float, cam: Camera3D, vp: Vector2, hs: float,
			local_p: Player, watch_p: Player, m: Match) -> void:
		_clock += delta
		_cam = cam
		_vp = vp
		_hs = maxf(hs, 0.1)
		_local = local_p
		_watch = watch_p
		_match = m
		var keep: Array[Dictionary] = []
		for p in _pings:
			var t: float = float(p.t) - delta
			p.t = t
			if t > 0.0:
				keep.append(p)
		_pings = keep
		queue_redraw()

	func _draw() -> void:
		if _cam == null or not is_instance_valid(_cam) or not _cam.is_inside_tree():
			return
		var font := get_theme_default_font()
		_draw_throw_arc()
		_draw_pings(font)
		_draw_downed_teammates(font)

	func _project_clamped(world_pos: Vector3, margin := 44.0) -> Dictionary:
		var behind := _cam.is_position_behind(world_pos)
		var pos_2d := Vector2.ZERO
		if not behind:
			pos_2d = _cam.unproject_position(world_pos) / _hs
		else:
			var loc := _cam.global_basis.inverse() * (world_pos - _cam.global_position)
			var dir2 := Vector2(loc.x, -loc.y)
			if dir2.length_squared() < 0.0001:
				dir2 = Vector2.DOWN
			dir2 = dir2.normalized()
			pos_2d = _vp * 0.5 + dir2 * maxf(_vp.x, _vp.y)

		var inside := (not behind) and pos_2d.x >= margin and pos_2d.x <= _vp.x - margin \
			and pos_2d.y >= margin and pos_2d.y <= _vp.y - margin
		if inside:
			return {"pos": pos_2d, "offscreen": false, "dir": Vector2.ZERO}

		var center := _vp * 0.5
		var delta_v := pos_2d - center
		if delta_v.length_squared() < 0.0001:
			delta_v = Vector2.DOWN
		var hw := maxf(center.x - margin, 10.0)
		var hh := maxf(center.y - margin, 10.0)
		var sx := absf(delta_v.x) / hw
		var sy := absf(delta_v.y) / hh
		var scale_f := maxf(sx, sy)
		var clamped := center + delta_v / maxf(scale_f, 0.001)
		return {"pos": clamped, "offscreen": true, "dir": delta_v.normalized()}

	func _draw_pings(font: Font) -> void:
		var cam_pos := _cam.global_position
		for ping in _pings:
			var wpos: Vector3 = ping.pos
			var kind := int(ping.kind)
			var t := float(ping.t)
			var max_t := float(ping.max_t)
			var elapsed := max_t - t
			var alpha := clampf(t / 0.8, 0.0, 1.0)
			var base_col := UiStyle.CRIMSON if kind == 1 else UiStyle.ASH_ACCENT
			var col := Color(base_col.r, base_col.g, base_col.b, alpha)
			var sh := Color(0.0, 0.0, 0.0, 0.72 * alpha)

			var proj := _project_clamped(wpos, 48.0)
			var pos: Vector2 = proj.pos
			var offscreen: bool = proj.offscreen
			var dist := int(round(cam_pos.distance_to(wpos)))

			# Initial pulse ring
			if elapsed < 0.65:
				var ring_u := elapsed / 0.65
				var ring_r := lerpf(8.0, 30.0, ring_u)
				var ring_col := Color(base_col.r, base_col.g, base_col.b, (1.0 - ring_u) * 0.85)
				draw_arc(pos, ring_r, 0.0, TAU, 24, ring_col, 2.0, true)

			# Diamond marker
			var r := 8.5 + 1.2 * sin(_clock * 6.0)
			var d_pts := PackedVector2Array([
				pos + Vector2(0, -r),
				pos + Vector2(r, 0),
				pos + Vector2(0, r),
				pos + Vector2(-r, 0),
			])
			draw_colored_polygon(d_pts, Color(0.08, 0.09, 0.08, 0.82 * alpha))
			var outline := PackedVector2Array([d_pts[0], d_pts[1], d_pts[2], d_pts[3], d_pts[0]])
			draw_polyline(outline, col, 2.2, true)
			draw_circle(pos, 2.2, col)

			if offscreen:
				var d2: Vector2 = proj.dir
				var p2 := Vector2(-d2.y, d2.x)
				var tip := pos + d2 * 17.0
				var bl := pos + d2 * 10.5 - p2 * 5.0
				var br := pos + d2 * 10.5 + p2 * 5.0
				draw_colored_polygon(PackedVector2Array([tip, bl, br]), col)

			if font != null:
				var tag := "%s · %dm" % [str(ping.sender), dist]
				var sz := font.get_string_size(tag, HORIZONTAL_ALIGNMENT_LEFT, -1, 11)
				var tp := Vector2(pos.x - sz.x * 0.5, pos.y + r + 14.0)
				draw_string(font, tp + Vector2(1, 1), tag, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, sh)
				draw_string(font, tp, tag, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(UiStyle.INK.r, UiStyle.INK.g, UiStyle.INK.b, alpha))

	func _draw_downed_teammates(font: Font) -> void:
		if _local == null or not is_instance_valid(_local) or _local.is_dead or _local.team < 0:
			return
		var mates: Array[Player] = []
		if _match != null and is_instance_valid(_match):
			mates = _match.team_players(_local.team)
		else:
			for n in get_tree().get_nodes_in_group("players"):
				var p := n as Player
				if p != null and p.team == _local.team:
					mates.append(p)

		var cam_pos := _cam.global_position
		for p in mates:
			if p == _watch or not p.is_downed or p.is_dead:
				continue
			var wpos := p.global_position + Vector3(0.0, 0.85, 0.0)
			var proj := _project_clamped(wpos, 52.0)
			var pos: Vector2 = proj.pos
			var offscreen: bool = proj.offscreen
			var dist := int(round(cam_pos.distance_to(wpos)))
			var secs := maxi(0, int(ceil(p.health.hp / Health.BLEED_PER_SEC)))

			var pulse := 0.5 + 0.5 * sin(_clock * 8.0)
			var col := UiStyle.CRIMSON.lerp(UiStyle.AMBER, pulse)
			var bg := Color(0.08, 0.07, 0.07, 0.86)

			draw_circle(pos, 13.0, bg)
			draw_arc(pos, 13.0 + pulse * 3.0, 0.0, TAU, 24, Color(col.r, col.g, col.b, 0.65), 1.8, true)
			draw_arc(pos, 13.0, 0.0, TAU, 24, col, 2.0, true)
			# Medical cross
			draw_line(pos + Vector2(-5.5, 0), pos + Vector2(5.5, 0), col, 2.6, true)
			draw_line(pos + Vector2(0, -5.5), pos + Vector2(0, 5.5), col, 2.6, true)

			if offscreen:
				var d2: Vector2 = proj.dir
				var p2 := Vector2(-d2.y, d2.x)
				var tip := pos + d2 * 22.0
				var bl := pos + d2 * 14.5 - p2 * 6.0
				var br := pos + d2 * 14.5 + p2 * 6.0
				draw_colored_polygon(PackedVector2Array([tip, bl, br]), col)

			if font != null:
				var txt := "REVIVE %ds · %dm" % [secs, dist]
				var sz := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 11)
				var tp := Vector2(pos.x - sz.x * 0.5, pos.y + 26.0)
				draw_string(font, tp + Vector2(1, 1), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0, 0, 0, 0.8))
				draw_string(font, tp, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, col)

	func _draw_throw_arc() -> void:
		if _local == null or not is_instance_valid(_local) or _local != _watch:
			return
		if _local.is_dead or _local.is_downed:
			return
		var c := _local.combat
		if c == null or c.action != PlayerCombat.Action.THROW or c.action_time > 0.0:
			return
		var w3d := _local.get_world_3d()
		var space: PhysicsDirectSpaceState3D = w3d.direct_space_state if w3d != null else null
		var dir := c.aim_direction()
		var base := c.shot_origin()
		var pos := base + dir * 0.4
		if space != null:
			var q0 := PhysicsRayQueryParameters3D.create(base, base + dir * 0.5, Hitbox.LAYER_WORLD)
			q0.exclude = _local.own_rids()
			var h0 := space.intersect_ray(q0)
			if h0.has("position"):
				pos = h0.position - dir * 0.12

		var vel := dir * 16.5 + Vector3(0.0, 3.2, 0.0)
		var grav := float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
		var dt := 0.075
		var steps := 18
		var pts_3d: Array[Vector3] = [pos]
		var impact_pos := Vector3.INF
		var impact_normal := Vector3.UP

		for i in steps:
			vel.y -= grav * dt
			var nxt := pos + vel * dt
			if space != null:
				var q := PhysicsRayQueryParameters3D.create(pos, nxt, Hitbox.LAYER_WORLD)
				q.exclude = _local.own_rids()
				var hit := space.intersect_ray(q)
				if hit.has("position"):
					impact_pos = hit.position
					impact_normal = hit.normal
					pts_3d.append(impact_pos)
					break
			pos = nxt
			pts_3d.append(pos)

		var base_col := UiStyle.RUST_ACCENT if c.tactical_id == &"frag" else UiStyle.ASH_ACCENT
		var prev_2d := Vector2.INF
		var total := maxi(pts_3d.size(), 1)
		for i in pts_3d.size():
			var p3 := pts_3d[i]
			if _cam.is_position_behind(p3):
				prev_2d = Vector2.INF
				continue
			var p2 := _cam.unproject_position(p3) / _hs
			var u := float(i) / float(total)
			var a := lerpf(0.88, 0.28, u)
			var col := Color(base_col.r, base_col.g, base_col.b, a)
			if prev_2d != Vector2.INF and i > 0:
				draw_line(prev_2d, p2, Color(col.r, col.g, col.b, a * 0.45), 1.6, true)
			draw_circle(p2, lerpf(3.4, 2.0, u), Color(0, 0, 0, a * 0.55))
			draw_circle(p2, lerpf(2.5, 1.5, u), col)
			prev_2d = p2

		# Impact ring on landing surface
		if impact_pos != Vector3.INF and not _cam.is_position_behind(impact_pos):
			var tangent := impact_normal.cross(Vector3.UP)
			if tangent.length_squared() < 0.01:
				tangent = impact_normal.cross(Vector3.RIGHT)
			tangent = tangent.normalized()
			var bitangent := impact_normal.cross(tangent).normalized()
			var ring_r := 0.42
			var ring_pts := PackedVector2Array()
			for k in 17:
				var ang := float(k) / 16.0 * TAU
				var wp := impact_pos + impact_normal * 0.04 + (tangent * cos(ang) + bitangent * sin(ang)) * ring_r
				if _cam.is_position_behind(wp):
					ring_pts.clear()
					break
				ring_pts.append(_cam.unproject_position(wp) / _hs)
			if ring_pts.size() >= 3:
				draw_polyline(ring_pts, Color(0, 0, 0, 0.6), 3.2, true)
				draw_polyline(ring_pts, Color(base_col.r, base_col.g, base_col.b, 0.92), 1.8, true)


class TeamStrip extends Control:
	var team_idx := 0
	var align_right := false
	var _team_name := "ASH"
	var _score := 0
	var _rounds_to_win := 4
	var _states: Array[int] = []  # 2=up, 1=down, 0=dead
	var _my_slot := -1

	func update_team(m: Match, me: Player) -> void:
		_team_name = Match.TEAM_NAMES[team_idx]
		_score = int(m.score[team_idx])
		_rounds_to_win = maxi(m.rounds_to_win, 1)
		_states.clear()
		_my_slot = -1
		var ps := m.team_players(team_idx)
		for i in ps.size():
			var p := ps[i]
			if p == me:
				_my_slot = i
			_states.append(0 if p.is_dead else (1 if p.is_downed else 2))
		queue_redraw()

	func _draw() -> void:
		var font := get_theme_default_font()
		if font == null:
			return
		var accent := UiStyle.team_color(team_idx, true)
		var score_str := str(_score)
		var score_sz := font.get_string_size(score_str, HORIZONTAL_ALIGNMENT_LEFT, -1, 28)
		var name_sz := font.get_string_size(_team_name, HORIZONTAL_ALIGNMENT_LEFT, -1, 13)

		var score_x := (size.x - score_sz.x - 2.0) if not align_right else 2.0
		var name_x := 2.0 if not align_right else (size.x - name_sz.x - 2.0)

		# Team score
		draw_string(font, Vector2(score_x + 1, 29), score_str, HORIZONTAL_ALIGNMENT_LEFT, -1, 28, Color(0, 0, 0, 0.7))
		draw_string(font, Vector2(score_x, 28), score_str, HORIZONTAL_ALIGNMENT_LEFT, -1, 28, accent)

		# Team name
		draw_string(font, Vector2(name_x + 1, 14), _team_name, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0, 0, 0, 0.7))
		draw_string(font, Vector2(name_x, 13), _team_name, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, accent)

		# Round win dots (row 1, under team name)
		var dot_count := mini(_rounds_to_win, 10)
		var dot_r := 3.2
		var dot_step := 10.0
		for i in dot_count:
			var cx := (6.0 + i * dot_step) if not align_right else (size.x - 6.0 - i * dot_step)
			var cy := 23.0
			var filled := i < _score
			draw_circle(Vector2(cx, cy), dot_r, accent if filled else Color(0.18, 0.19, 0.17, 0.9))
			if not filled:
				draw_arc(Vector2(cx, cy), dot_r, 0.0, TAU, 12, UiStyle.BORDER_BRIGHT, 1.0, true)

		# Live operator pips (row 2, bottom)
		var op_y := 35.0
		var op_step := 14.0
		for i in _states.size():
			var st := _states[i]
			var cx := (7.0 + i * op_step) if not align_right else (size.x - 7.0 - i * op_step)
			var is_me := i == _my_slot
			if st == 2:
				draw_circle(Vector2(cx, op_y), 4.2, accent)
				if is_me:
					draw_arc(Vector2(cx, op_y), 6.2, 0.0, TAU, 14, UiStyle.AMBER, 1.4, true)
			elif st == 1:
				var pts := PackedVector2Array([
					Vector2(cx - 4.5, op_y - 3.5),
					Vector2(cx + 4.5, op_y - 3.5),
					Vector2(cx, op_y + 4.5),
				])
				draw_colored_polygon(pts, UiStyle.AMBER)
			else:
				draw_line(Vector2(cx - 3.5, op_y - 3.5), Vector2(cx + 3.5, op_y + 3.5), UiStyle.DIM, 1.6, true)
				draw_line(Vector2(cx + 3.5, op_y - 3.5), Vector2(cx - 3.5, op_y + 3.5), UiStyle.DIM, 1.6, true)


class HealthBarControl extends Control:
	var fraction := 1.0
	var trail_fraction := 1.0
	var downed := false
	var pulse := 0.0

	func _draw() -> void:
		var h := size.y
		var w := size.x
		if downed:
			draw_rect(Rect2(0, 0, w, h), Color(0.12, 0.08, 0.08, 0.95))
			var blink := UiStyle.CRIMSON.lerp(UiStyle.AMBER, 0.5 + 0.5 * sin(pulse * 7.0))
			draw_rect(Rect2(0, 0, w * clampf(fraction, 0.0, 1.0), h), blink)
			draw_rect(Rect2(0, 0, w, h), UiStyle.CRIMSON, false, 1.0)
			return

		var segs := 4
		var gap := 3.0
		var seg_w := (w - gap * float(segs - 1)) / float(segs)
		var fill_col := UiStyle.INK if fraction > 0.5 else (UiStyle.AMBER if fraction > 0.25 else UiStyle.CRIMSON)
		if fraction <= 0.25:
			fill_col = fill_col.lerp(Color(1.0, 0.45, 0.35), 0.35 + 0.35 * sin(pulse * 8.0))
		var trail_col := Color(UiStyle.AMBER.r, UiStyle.AMBER.g, UiStyle.AMBER.b, 0.72)

		for i in segs:
			var x := float(i) * (seg_w + gap)
			var seg_min := float(i) * 0.25
			var seg_fill := clampf((fraction - seg_min) / 0.25, 0.0, 1.0)
			var seg_trail := clampf((trail_fraction - seg_min) / 0.25, 0.0, 1.0)
			draw_rect(Rect2(x, 0, seg_w, h), Color(0.14, 0.15, 0.13, 0.92))
			if seg_trail > seg_fill:
				draw_rect(Rect2(x, 0, seg_w * seg_trail, h), trail_col)
			if seg_fill > 0.0:
				draw_rect(Rect2(x, 0, seg_w * seg_fill, h), fill_col)
			draw_rect(Rect2(x, 0, seg_w, h), UiStyle.BORDER, false, 1.0)


class SimpleBarControl extends Control:
	var fraction := 1.0
	var fill_color := UiStyle.ASH_ACCENT

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.14, 0.15, 0.13, 0.9))
		draw_rect(Rect2(Vector2.ZERO, Vector2(size.x * clampf(fraction, 0.0, 1.0), size.y)), fill_color)


class ProgressBarControl extends Control:
	var fraction := 0.0
	var fill_color := UiStyle.AMBER

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.15, 0.16, 0.14, 0.95))
		draw_rect(Rect2(Vector2.ZERO, Vector2(size.x * clampf(fraction, 0.0, 1.0), size.y)), fill_color)
		draw_rect(Rect2(Vector2.ZERO, size), UiStyle.BORDER_BRIGHT, false, 1.0)


class AmmoPips extends Control:
	var mag := 5
	var mag_size := 5
	var is_shotgun := false
	var low := false

	func _draw() -> void:
		var count := clampi(mag_size, 1, 20)
		var gap := 3.0 if count <= 8 else 2.0
		var pip_w := minf((size.x - gap * float(count - 1)) / float(count), 22.0 if is_shotgun else 14.0)
		var total_w := pip_w * float(count) + gap * float(count - 1)
		var start_x := size.x - total_w
		var loaded_col := UiStyle.RUST_ACCENT if is_shotgun else (UiStyle.AMBER if not low else UiStyle.CRIMSON)
		for i in count:
			var x := start_x + float(i) * (pip_w + gap)
			var r := Rect2(x, 1.0, pip_w, size.y - 2.0)
			if i < mag:
				draw_rect(r, loaded_col)
				# Brass base highlight
				draw_rect(Rect2(x, size.y - 3.0, pip_w, 2.0), Color(0.95, 0.88, 0.65, 0.7))
			else:
				draw_rect(r, Color(0.12, 0.13, 0.11, 0.85))
				draw_rect(r, UiStyle.BORDER, false, 1.0)


class WeaponSilhouette extends Control:
	var weapon_id: StringName = &"carbine"
	var tint := UiStyle.INK

	func _draw() -> void:
		var col := tint
		var hi := tint.lightened(0.15)
		match weapon_id:
			&"carbine":
				# Tactical carbine: stock, receiver, curved mag, handguard, barrel, iron sight
				draw_colored_polygon(PackedVector2Array([
					Vector2(4, 10), Vector2(22, 10), Vector2(22, 18), Vector2(6, 22), Vector2(4, 18)
				]), col)
				draw_rect(Rect2(22, 9, 28, 9), col)
				draw_rect(Rect2(50, 10, 22, 6), col)
				draw_rect(Rect2(72, 11.5, 16, 3), hi)
				draw_colored_polygon(PackedVector2Array([
					Vector2(28, 18), Vector2(33, 18), Vector2(30, 27), Vector2(25, 27)
				]), col)
				draw_colored_polygon(PackedVector2Array([
					Vector2(42, 18), Vector2(47, 18), Vector2(49, 27), Vector2(44, 27)
				]), col)
				draw_rect(Rect2(31, 6, 12, 3), hi)
			&"shotgun":
				# Pump shotgun: stock, long receiver, ribbed pump forend, under-barrel tube + long barrel
				draw_colored_polygon(PackedVector2Array([
					Vector2(4, 12), Vector2(24, 11), Vector2(24, 18), Vector2(6, 24), Vector2(4, 19)
				]), col)
				draw_rect(Rect2(24, 10, 24, 8), col)
				draw_rect(Rect2(48, 10.5, 40, 3.2), hi)
				draw_rect(Rect2(48, 14.5, 29, 3.2), col)
				draw_rect(Rect2(52, 13.5, 17, 6.2), hi)
			&"smg":
				# Compact SMG: folded stock, blocky upper, vertical grip & long angled stick mag
				draw_rect(Rect2(12, 10, 14, 4), col)
				draw_rect(Rect2(12, 14, 3, 7), col)
				draw_rect(Rect2(26, 8, 32, 10), col)
				draw_rect(Rect2(58, 10.5, 18, 4.5), hi)
				draw_rect(Rect2(34, 5.5, 16, 2.5), hi)
				draw_colored_polygon(PackedVector2Array([
					Vector2(30, 18), Vector2(36, 18), Vector2(34, 28), Vector2(28, 28)
				]), col)
				draw_colored_polygon(PackedVector2Array([
					Vector2(46, 18), Vector2(51, 18), Vector2(54, 29), Vector2(49, 29)
				]), col)
			&"marksman":
				# Precision bolt rifle: cheek stock, elevated scope on rings, long barrel + muzzle brake
				draw_colored_polygon(PackedVector2Array([
					Vector2(2, 12), Vector2(23, 12), Vector2(23, 19), Vector2(4, 24), Vector2(2, 19)
				]), col)
				draw_rect(Rect2(7, 10, 10, 2.5), hi)
				draw_rect(Rect2(23, 11.5, 29, 7), col)
				draw_rect(Rect2(52, 13, 34, 3), hi)
				draw_rect(Rect2(85, 11.8, 5, 5.4), hi)
				# Scope + rings
				draw_rect(Rect2(29, 8.5, 2.5, 3), col)
				draw_rect(Rect2(43, 8.5, 2.5, 3), col)
				draw_rect(Rect2(24, 5, 27, 4), hi)
				draw_rect(Rect2(49, 4, 5, 6), hi)
				# Short mag
				draw_rect(Rect2(37, 18.5, 7, 6.5), col)
			&"pistol":
				# Semi-auto sidearm: slide, barrel, trigger guard, angled grip
				draw_rect(Rect2(26, 7, 38, 7), hi)
				draw_rect(Rect2(28, 14, 32, 3.5), col)
				draw_colored_polygon(PackedVector2Array([
					Vector2(29, 17), Vector2(39, 17), Vector2(35, 28), Vector2(25, 28)
				]), col)
				draw_rect(Rect2(39, 17, 9, 6), col, false, 1.6)
			&"revolver":
				# Heavy revolver: curved grip, distinct cylinder, heavy top-rib barrel, hammer
				draw_colored_polygon(PackedVector2Array([
					Vector2(24, 15), Vector2(33, 16), Vector2(29, 28), Vector2(20, 27)
				]), col)
				draw_rect(Rect2(30, 10, 17, 10), col)
				draw_rect(Rect2(33, 11, 11, 8), hi)
				draw_rect(Rect2(47, 9.5, 26, 5.5), hi)
				draw_rect(Rect2(47, 15, 20, 2.5), col)
				draw_colored_polygon(PackedVector2Array([
					Vector2(27, 10), Vector2(30, 7), Vector2(31, 10)
				]), hi)
				draw_rect(Rect2(34, 20, 9, 5), col, false, 1.5)
			_:
				draw_rect(Rect2(16, 10, 56, 8), col)
