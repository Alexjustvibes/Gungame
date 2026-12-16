extends Node
## Audio (autoload): spatial tactical audio engine, priority voice pool,
## acoustic probing (indoor/outdoor tails, wall-slap reflections, occlusion),
## physiology (breathing, heartbeat, tinnitus, low-HP muffling), and UI audio.

const BUS_LAYOUT_PATH := "res://audio/bus_layout.tres"
const AudioSynthScript := preload("res://autoload/audio_synth.gd")
const POOL_3D_SIZE := 28
const POOL_2D_SIZE := 8
const SPEED_OF_SOUND := 343.0
const MAX_SCHEDULED := 32
const LAYER_WORLD := 1

const BUS_MASTER := &"Master"
const BUS_SFX := &"SFX"
const BUS_WEAPONS := &"Weapons"
const BUS_REV_IN := &"ReverbIndoor"
const BUS_REV_OUT := &"ReverbOutdoor"
const BUS_OCCLUDED := &"Occluded"
const BUS_UI := &"UI"
const BUS_AMBIENCE := &"Ambience"
const BUS_PHYSIOLOGY := &"Physiology"

enum Priority { LOW = 0, NORMAL = 1, HIGH = 2, CRITICAL = 3 }

const WEAPON_PITCH := {
	&"carbine": 1.0,
	&"pistol": 1.12,
	&"shotgun": 0.88,
	&"smg": 1.18,
	&"marksman": 0.92,
	&"revolver": 1.02,
}

## Populated during headless runs (and incremented on plays) for automated tests.
var debug_counts := {}

var _synth := AudioSynthScript.new()
var _rng := RandomNumberGenerator.new()
var _bake_thread: Thread = null
var _banks_ready := false

var _pool_3d: Array[Dictionary] = []
var _pool_2d: Array[Dictionary] = []
var _amb_outdoor: AudioStreamPlayer
var _amb_indoor: AudioStreamPlayer
var _breath: AudioStreamPlayer
var _heartbeat: AudioStreamPlayer
var _tinnitus: AudioStreamPlayer

var _cooldowns := {}          # tag (String) -> last_msec (int)
var _scheduled: Array[Dictionary] = []
var _bus_linear := {}
var _listener: AudioListener3D = null

var _mute_unfocused := false
var _muted_by_focus := false
var _master_was_muted := false

var _acoustic_timer := 0.0
var _cached_acoustics := {"indoor": 0.0, "openness": 1.0, "ceiling_hit": false, "avg_wall_dist": 45.0, "slap_hits": []}
var _indoor_blend := 0.0
var _sfx_cutoff := 20500.0
var _tinnitus_level := 0.0
var _exertion := 0.0
var _clock_sec := 0.0


static func is_headless() -> bool:
	return DisplayServer.get_name() == "headless" \
		or AudioServer.get_driver_name() == "Dummy" \
		or OS.has_feature("dedicated_server")


func _enter_tree() -> void:
	if ResourceLoader.exists(BUS_LAYOUT_PATH) and AudioServer.get_bus_index(BUS_SFX) < 0:
		var layout := ResourceLoader.load(BUS_LAYOUT_PATH) as AudioBusLayout
		if layout != null:
			AudioServer.set_bus_layout(layout)
	_ensure_buses()


func _ready() -> void:
	_rng.randomize()
	if is_headless():
		return
	_allocate_pools()
	_allocate_persistent_loops()
	_synth.bake_essential()
	_start_background_bake()


func _exit_tree() -> void:
	_scheduled.clear()
	if _bake_thread != null and _bake_thread.is_started():
		_bake_thread.wait_to_finish()
	_bake_thread = null


func _start_background_bake() -> void:
	_bake_thread = Thread.new()
	var err := _bake_thread.start(_bake_remaining_worker)
	if err != OK:
		_bake_thread = null
		_synth.bake_remaining()
		_on_bake_finished()


func _bake_remaining_worker() -> void:
	_synth.bake_remaining()


func _on_bake_finished() -> void:
	_banks_ready = true
	if _amb_outdoor != null:
		_amb_outdoor.stream = _synth.pick("ambience", "outdoor")
	if _amb_indoor != null:
		_amb_indoor.stream = _synth.pick("ambience", "indoor")
	if _breath != null:
		_breath.stream = _synth.pick("physiology", "breath_tired")
	if _heartbeat != null:
		_heartbeat.stream = _synth.pick("physiology", "heartbeat")
	if _tinnitus != null:
		_tinnitus.stream = _synth.pick("physiology", "tinnitus")


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		if _mute_unfocused and not _muted_by_focus:
			var idx := AudioServer.get_bus_index(BUS_MASTER)
			if idx >= 0:
				_master_was_muted = AudioServer.is_bus_mute(idx)
				AudioServer.set_bus_mute(idx, true)
				_muted_by_focus = true
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_restore_focus_mute()


func _restore_focus_mute() -> void:
	if not _muted_by_focus:
		return
	var idx := AudioServer.get_bus_index(BUS_MASTER)
	if idx >= 0:
		AudioServer.set_bus_mute(idx, _master_was_muted)
	_muted_by_focus = false


# === BUS SETUP ================================================================

func _ensure_buses() -> void:
	var master_idx := AudioServer.get_bus_index(BUS_MASTER)
	if master_idx >= 0 and AudioServer.get_bus_effect_count(master_idx) == 0:
		var lim := AudioEffectLimiter.new()
		lim.ceiling_db = -0.5
		lim.threshold_db = -2.0
		AudioServer.add_bus_effect(master_idx, lim)

	var sfx_idx := _ensure_bus(BUS_SFX, BUS_MASTER)
	if sfx_idx >= 0:
		if AudioServer.get_bus_effect_count(sfx_idx) == 0:
			var lpf := AudioEffectLowPassFilter.new()
			lpf.cutoff_hz = 20500.0
			lpf.resonance = 0.5
			AudioServer.add_bus_effect(sfx_idx, lpf)
			AudioServer.set_bus_effect_enabled(sfx_idx, 0, false)
		if AudioServer.get_bus_effect_count(sfx_idx) < 2:
			var comp := AudioEffectCompressor.new()
			comp.threshold = -10.0
			comp.ratio = 3.0
			comp.gain = 1.0
			comp.attack_us = 200.0
			comp.release_ms = 120.0
			comp.mix = 0.85
			AudioServer.add_bus_effect(sfx_idx, comp)

	_ensure_bus(BUS_WEAPONS, BUS_SFX)

	var rev_in_idx := _ensure_bus(BUS_REV_IN, BUS_SFX)
	if rev_in_idx >= 0 and AudioServer.get_bus_effect_count(rev_in_idx) == 0:
		var r_in := AudioEffectReverb.new()
		r_in.room_size = 0.35
		r_in.damping = 0.40
		r_in.spread = 0.75
		r_in.predelay_msec = 12.0
		r_in.wet = 0.65
		r_in.dry = 0.35
		AudioServer.add_bus_effect(rev_in_idx, r_in)

	var rev_out_idx := _ensure_bus(BUS_REV_OUT, BUS_SFX)
	if rev_out_idx >= 0 and AudioServer.get_bus_effect_count(rev_out_idx) == 0:
		var r_out := AudioEffectReverb.new()
		r_out.room_size = 0.88
		r_out.damping = 0.70
		r_out.spread = 0.95
		r_out.predelay_msec = 38.0
		r_out.wet = 0.72
		r_out.dry = 0.20
		AudioServer.add_bus_effect(rev_out_idx, r_out)

	var occ_idx := _ensure_bus(BUS_OCCLUDED, BUS_SFX)
	if occ_idx >= 0 and AudioServer.get_bus_effect_count(occ_idx) == 0:
		var occ := AudioEffectLowPassFilter.new()
		occ.cutoff_hz = 850.0
		occ.resonance = 0.5
		AudioServer.add_bus_effect(occ_idx, occ)

	_ensure_bus(BUS_UI, BUS_MASTER)
	_ensure_bus(BUS_AMBIENCE, BUS_MASTER)
	_ensure_bus(BUS_PHYSIOLOGY, BUS_MASTER)


func _ensure_bus(bus_name: StringName, send_to: StringName) -> int:
	var idx := AudioServer.get_bus_index(bus_name)
	if idx < 0:
		idx = AudioServer.bus_count
		AudioServer.add_bus(idx)
		AudioServer.set_bus_name(idx, String(bus_name))
	if idx >= 0:
		AudioServer.set_bus_send(idx, String(send_to))
	return idx


# === POOLED VOICE ALLOCATION ==================================================

func _allocate_pools() -> void:
	for i in POOL_3D_SIZE:
		var p := AudioStreamPlayer3D.new()
		p.name = "Voice3D_%02d" % i
		p.bus = String(BUS_SFX)
		p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		p.attenuation_filter_cutoff_hz = 5000.0
		p.attenuation_filter_db = -18.0
		add_child(p)
		_pool_3d.append({"player": p, "priority": Priority.LOW, "started_ms": 0})

	for i in POOL_2D_SIZE:
		var p2 := AudioStreamPlayer.new()
		p2.name = "Voice2D_%02d" % i
		p2.bus = String(BUS_UI)
		add_child(p2)
		_pool_2d.append({"player": p2, "priority": Priority.LOW, "started_ms": 0})


func _allocate_persistent_loops() -> void:
	_amb_outdoor = _make_loop_player("AmbOutdoor", BUS_AMBIENCE, null)
	_amb_indoor = _make_loop_player("AmbIndoor", BUS_AMBIENCE, null)
	_breath = _make_loop_player("PhysBreath", BUS_PHYSIOLOGY, null)
	_heartbeat = _make_loop_player("PhysHeartbeat", BUS_PHYSIOLOGY, null)
	_tinnitus = _make_loop_player("PhysTinnitus", BUS_PHYSIOLOGY, null)


func _make_loop_player(node_name: String, bus_name: StringName, stream: AudioStreamWAV) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.name = node_name
	p.bus = String(bus_name)
	p.volume_db = -80.0
	p.stream = stream
	add_child(p)
	return p


func _acquire_slot(pool: Array[Dictionary], prio: int) -> Dictionary:
	var now := Time.get_ticks_msec()
	var best_idx := -1
	var best_prio := 999
	var oldest_ms := now + 1

	for i in pool.size():
		var slot := pool[i]
		var pl: Node = slot.player
		if not pl.playing:
			slot.priority = prio
			slot.started_ms = now
			return slot
		var sp: int = slot.priority
		var st: int = slot.started_ms
		if sp < best_prio or (sp == best_prio and st < oldest_ms):
			best_idx = i
			best_prio = sp
			oldest_ms = st

	if best_idx < 0:
		return {}
	if best_prio > prio:
		return {}
	if best_prio == prio and (now - oldest_ms) < 30:
		return {}

	var victim := pool[best_idx]
	victim.priority = prio
	victim.started_ms = now
	return victim


func _allow_tag(tag: String, cooldown_ms: int) -> bool:
	if cooldown_ms <= 0:
		return true
	var now := Time.get_ticks_msec()
	var prev: int = _cooldowns.get(tag, -100000)
	if now - prev < cooldown_ms:
		return false
	_cooldowns[tag] = now
	return true


func _play_3d(stream: AudioStream, pos: Vector3, bus: StringName, volume_db: float = 0.0,
		pitch: float = 1.0, prio: int = Priority.NORMAL, unit_size: float = 8.0,
		max_dist: float = 70.0, tag: String = "", cooldown_ms: int = 0) -> void:
	if is_headless() or stream == null:
		return
	if tag != "" and not _allow_tag(tag, cooldown_ms):
		return
	var slot := _acquire_slot(_pool_3d, prio)
	if slot.is_empty():
		return
	var p: AudioStreamPlayer3D = slot.player
	if not p.is_inside_tree():
		return
	p.stop()
	p.stream = stream
	p.bus = String(bus)
	p.global_position = pos
	p.volume_db = clampf(volume_db, -60.0, 6.0)
	p.pitch_scale = clampf(pitch, 0.5, 2.0)
	p.unit_size = unit_size
	p.max_distance = max_dist
	p.play()


func _play_2d(stream: AudioStream, bus: StringName, volume_db: float = 0.0,
		pitch: float = 1.0, prio: int = Priority.NORMAL, tag: String = "",
		cooldown_ms: int = 0) -> void:
	if is_headless() or stream == null:
		return
	if tag != "" and not _allow_tag(tag, cooldown_ms):
		return
	var slot := _acquire_slot(_pool_2d, prio)
	if slot.is_empty():
		return
	var p: AudioStreamPlayer = slot.player
	p.stop()
	p.stream = stream
	p.bus = String(bus)
	p.volume_db = clampf(volume_db, -60.0, 6.0)
	p.pitch_scale = clampf(pitch, 0.5, 2.0)
	p.play()


func _schedule(delay_s: float, stream: AudioStream, pos: Vector3, bus: StringName,
		volume_db: float, pitch: float, prio: int, unit_size: float, max_dist: float) -> void:
	if is_headless() or stream == null:
		return
	if _scheduled.size() >= MAX_SCHEDULED:
		_scheduled.pop_front()
	_scheduled.append({
		"due": _clock_sec + maxf(delay_s, 0.01),
		"stream": stream,
		"pos": pos,
		"bus": bus,
		"volume_db": volume_db,
		"pitch": pitch,
		"prio": prio,
		"unit_size": unit_size,
		"max_dist": max_dist,
	})


func _bump(key: String) -> void:
	debug_counts[key] = int(debug_counts.get(key, 0)) + 1


# === PUBLIC AUDIO API =========================================================

func play_shot(muzzle: Vector3, end: Vector3, impact: int, weapon_id: StringName = &"carbine",
		loudness: float = 1.0, shooter: Node = null, surface: StringName = &"concrete") -> void:
	_bump("shot")
	var wid := _normalize_weapon(weapon_id)
	var is_local_shot := _is_local_node(shooter)
	var listener := _listener_pos()
	var dist := listener.distance_to(muzzle)
	var loud_db := linear_to_db(clampf(loudness, 0.05, 2.5))

	if is_headless():
		if impact != 0:
			_bump("impact")
		if not is_local_shot and _flyby_point(muzzle, end, listener).has("pos"):
			_bump("flyby")
		if wid != &"revolver" and dist < 10.0:
			_bump("shell_clink")
		return

	var occluded := (not is_local_shot) and dist > 2.0 and _is_occluded(listener, muzzle)
	var main_bus := BUS_OCCLUDED if occluded else BUS_WEAPONS
	var occ_db := -5.0 if occluded else 0.0
	var prio := Priority.CRITICAL if (is_local_shot or dist < 12.0) else Priority.HIGH
	var pitch := _rng.randf_range(0.95, 1.05)

	# 1. Core shot layers (close + distance crossfade + mechanical action).
	if dist < 28.0:
		var close_fade := 0.0 if dist < 14.0 else -6.0 * ((dist - 14.0) / 14.0)
		_play_3d(_synth.pick(wid, "close", _rng), muzzle, main_bus,
			loud_db + occ_db + close_fade, pitch, prio, 15.0, 125.0)
	if dist >= 12.0:
		var dist_gain := clampf((dist - 12.0) / 18.0, 0.25, 1.0)
		var dist_bus := BUS_OCCLUDED if occluded else BUS_SFX
		_play_3d(_synth.pick(wid, "distant", _rng), muzzle, dist_bus,
			loud_db + occ_db + linear_to_db(dist_gain) - 1.5, pitch, prio, 22.0, 150.0)
	if dist < 14.0:
		_play_3d(_synth.pick(wid, "mech", _rng), muzzle, BUS_WEAPONS,
			loud_db - 6.5, _rng.randf_range(0.96, 1.04), Priority.NORMAL, 5.0, 18.0)

	# 2. Environmental reverb tail + raycast wall-slap reflections.
	var ac := probe_acoustics(muzzle)
	var indoor: float = ac.get("indoor", 0.0)
	if indoor > 0.12:
		_play_3d(_synth.pick("tails", "indoor", _rng), muzzle, BUS_REV_IN,
			loud_db - 5.5 + linear_to_db(clampf(indoor, 0.2, 1.0)), _rng.randf_range(0.95, 1.05),
			Priority.LOW, 16.0, 95.0, "tail_in", 45)
	if indoor < 0.88:
		_play_3d(_synth.pick("tails", "outdoor", _rng), muzzle, BUS_REV_OUT,
			loud_db - 6.0 + linear_to_db(clampf(1.0 - indoor, 0.2, 1.0)), _rng.randf_range(0.94, 1.06),
			Priority.LOW, 24.0, 140.0, "tail_out", 45)

	var slaps: Array = ac.get("slap_hits", [])
	var max_slaps := mini(slaps.size(), 2)
	for i in max_slaps:
		var h: Dictionary = slaps[i]
		var slap_dist: float = h.get("dist", 15.0)
		var delay_s := slap_dist / SPEED_OF_SOUND
		var atten_db := -9.0 - clampf((slap_dist - 8.0) * 0.22, 0.0, 10.0)
		_schedule(delay_s, _synth.pick("tails", "slap", _rng), h.get("pos", muzzle),
			BUS_REV_OUT, loud_db + atten_db, _rng.randf_range(0.92, 1.08), Priority.LOW, 18.0, 120.0)

	# 3. Brass shell clink (non-revolvers near listener).
	if wid != &"revolver" and dist < 10.0:
		var shell_pos := muzzle + Vector3(_rng.randf_range(0.2, 0.45), -0.9, _rng.randf_range(-0.2, 0.25))
		_schedule(_rng.randf_range(0.42, 0.62), _synth.pick("reloads", "shell_clink", _rng),
			shell_pos, BUS_SFX, -11.0, _rng.randf_range(0.93, 1.08), Priority.LOW, 3.0, 12.0)

	# 4. Supersonic crack & subsonic whoosh flyby.
	if not is_local_shot:
		var fly := _flyby_point(muzzle, end, listener)
		if fly.has("pos"):
			var cp: Vector3 = fly.pos
			var fly_dist: float = fly.dist
			var prox_db := linear_to_db(clampf(1.0 - fly_dist / 3.8, 0.25, 1.0))
			var supersonic := wid in ["carbine", "marksman", "shotgun", "revolver"]
			if supersonic:
				_play_3d(_synth.pick("flybys", "crack", _rng), cp, BUS_SFX,
					prox_db - 1.0, _rng.randf_range(0.95, 1.06), Priority.HIGH, 6.0, 24.0, "flyby", 50)
			else:
				_play_3d(_synth.pick("flybys", "whoosh", _rng), cp, BUS_SFX,
					prox_db - 2.5, _rng.randf_range(0.92, 1.08), Priority.HIGH, 5.0, 20.0, "flyby", 50)

	# 5. Bullet impact.
	if impact == 2:
		_play_3d(_synth.pick("impacts", "flesh_body", _rng), end, BUS_SFX,
			-2.5, _rng.randf_range(0.92, 1.08), Priority.NORMAL, 6.0, 35.0, "imp_flesh", 25)
	elif impact == 1:
		var surf := _resolve_impact_surface(end, surface)
		var imp_occ := _is_occluded(listener, end) and listener.distance_to(end) > 2.0
		_play_3d(_synth.pick("impacts", String(surf), _rng), end,
			BUS_OCCLUDED if imp_occ else BUS_SFX, -3.5 if imp_occ else -1.5,
			_rng.randf_range(0.92, 1.08), Priority.NORMAL, 7.0, 45.0, "imp_world", 25)


func play_click(at: Vector3, weapon_id: StringName = &"carbine") -> void:
	_bump("click")
	var pitch := float(WEAPON_PITCH.get(weapon_id, 1.0)) * _rng.randf_range(0.96, 1.04)
	_play_occluded_3d(_synth.pick("reloads", "click", _rng), at, -5.0, pitch, Priority.HIGH, 4.0, 18.0)


func play_reload_stage(at: Vector3, weapon_id: StringName, stage: StringName) -> void:
	_bump("reload_stage")
	var wid := _normalize_weapon(weapon_id)
	var key := "%s_%s" % [wid, String(stage)]
	var stream: AudioStreamWAV = _synth.pick("reloads", key, _rng)
	if stream == null:
		stream = _synth.pick("reloads", String(stage), _rng)
	_play_occluded_3d(stream, at, -5.5, _rng.randf_range(0.96, 1.04), Priority.NORMAL, 4.0, 20.0)


func play_swap(at: Vector3, weapon_id: StringName = &"carbine", start := true) -> void:
	_bump("swap")
	var key := "swap_holster" if start else "swap_draw"
	var base_p := float(WEAPON_PITCH.get(weapon_id, 1.0))
	var pitch := lerpf(1.0, base_p, 0.4) * _rng.randf_range(0.96, 1.04)
	_play_occluded_3d(_synth.pick("reloads", key, _rng), at, -7.0, pitch, Priority.NORMAL, 3.5, 16.0)


func play_heal(at: Vector3, stage: StringName) -> void:
	_bump("heal")
	var key := "heal_zip"
	if stage == &"bandage" or stage == &"wrap":
		key = "heal_bandage"
	elif stage == &"done":
		key = "heal_done"
	_play_occluded_3d(_synth.pick("throwables", key, _rng), at, -5.0,
		_rng.randf_range(0.96, 1.04), Priority.NORMAL, 4.0, 18.0)


func play_footstep(at: Vector3, surface: StringName, sprinting: bool, crouched: bool, downed: bool) -> void:
	_bump("footstep")
	var surf := &"crawl" if downed else surface
	if surf == &"" or surf == &"brick":
		surf = surface_at(at) if surf == &"" else &"concrete"
	if not String(surf) in ["concrete", "wood", "metal", "dirt", "crawl"]:
		surf = &"concrete"

	var vol := -3.5
	var pitch := _rng.randf_range(0.94, 1.04)
	var prio := Priority.NORMAL
	var max_d := 24.0
	if downed:
		vol = -10.5
		pitch = _rng.randf_range(0.9, 1.02)
		prio = Priority.LOW
		max_d = 12.0
	elif crouched:
		vol = -11.0
		pitch = _rng.randf_range(0.88, 0.96)
		prio = Priority.LOW
		max_d = 13.0
	elif sprinting:
		vol = 1.5
		pitch = _rng.randf_range(1.02, 1.1)
		max_d = 32.0

	_play_occluded_3d(_synth.pick("footsteps", String(surf), _rng), at, vol, pitch,
		prio, 4.5, max_d, "step", 55)


func play_landing(at: Vector3, surface: StringName, intensity: float) -> void:
	_bump("landing")
	var cl := clampf(intensity, 0.2, 1.5)
	var vol := linear_to_db(cl) - 2.0
	_play_occluded_3d(_synth.pick("footsteps", "landing", _rng), at, vol,
		_rng.randf_range(0.93, 1.06), Priority.NORMAL, 5.0, 28.0, "land", 60)
	var surf := String(surface) if String(surface) in ["concrete", "wood", "metal", "dirt"] else "concrete"
	_play_occluded_3d(_synth.pick("footsteps", surf, _rng), at, vol - 4.0,
		_rng.randf_range(0.9, 1.0), Priority.LOW, 4.0, 22.0)


func play_stance(at: Vector3, crouched: bool) -> void:
	_bump("stance")
	var pitch := _rng.randf_range(0.88, 0.96) if crouched else _rng.randf_range(1.0, 1.08)
	_play_occluded_3d(_synth.pick("footsteps", "stance", _rng), at, -9.5, pitch,
		Priority.LOW, 3.0, 14.0, "stance", 80)


func play_melee(at: Vector3, hit_flesh: bool) -> void:
	_bump("melee")
	_play_occluded_3d(_synth.pick("throwables", "melee_swing", _rng), at, -3.5,
		_rng.randf_range(0.94, 1.06), Priority.HIGH, 4.0, 18.0)
	if hit_flesh:
		_play_occluded_3d(_synth.pick("throwables", "melee_hit", _rng), at, -1.0,
			_rng.randf_range(0.94, 1.06), Priority.HIGH, 6.0, 28.0)


func play_throwable(at: Vector3, kind: StringName, event_kind: StringName) -> void:
	_bump("throwable")
	var k := "smoke" if kind == &"smoke" else "frag"
	var ev := String(event_kind)
	if ev in ["detonate", "explode", "explosion", "hiss"]:
		ev = "hiss" if k == "smoke" else "explosion"
	elif ev not in ["throw", "bounce"]:
		ev = "throw"

	var key := "%s_%s" % [k, ev]
	if key == "frag_explosion":
		if is_headless():
			return
		var listener := _listener_pos()
		var dist := listener.distance_to(at)
		var occ := dist > 2.0 and _is_occluded(listener, at)
		_play_3d(_synth.pick("throwables", "frag_explosion", _rng), at,
			BUS_OCCLUDED if occ else BUS_SFX, -3.5 if occ else 1.5,
			_rng.randf_range(0.94, 1.04), Priority.CRITICAL, 24.0, 150.0)
		var ac := probe_acoustics(at)
		var indoor: float = ac.get("indoor", 0.0)
		_play_3d(_synth.pick("tails", "indoor" if indoor > 0.45 else "outdoor", _rng),
			at, BUS_REV_IN if indoor > 0.45 else BUS_REV_OUT, -3.0, 0.9, Priority.HIGH, 24.0, 140.0)
		if dist < 12.0:
			_tinnitus_level = clampf(maxf(_tinnitus_level, 1.0 - dist / 12.0), 0.0, 1.0)
		return

	var prio := Priority.HIGH if key == "smoke_hiss" else Priority.NORMAL
	var max_d := 45.0 if key == "smoke_hiss" else 28.0
	_play_occluded_3d(_synth.pick("throwables", key, _rng), at, -3.0,
		_rng.randf_range(0.94, 1.06), prio, 6.0, max_d)


func play_pickup(at: Vector3) -> void:
	_bump("pickup")
	_play_occluded_3d(_synth.pick("throwables", "pickup", _rng), at, -4.5,
		_rng.randf_range(0.96, 1.04), Priority.NORMAL, 3.5, 14.0)


func play_player_state(at: Vector3, kind: StringName, intensity: float = 1.0) -> void:
	_bump("player_state")
	var k := String(kind)
	if not k in ["hurt", "down", "revive", "death", "revive_tick", "finish_tick"]:
		return
	var prio := Priority.LOW if k.ends_with("_tick") else (Priority.CRITICAL if k in ["down", "death"] else Priority.HIGH)
	var vol := linear_to_db(clampf(intensity, 0.25, 1.5)) - (8.0 if k.ends_with("_tick") else 2.5)
	_play_occluded_3d(_synth.pick("throwables", k, _rng), at, vol,
		_rng.randf_range(0.95, 1.05), prio, 6.0, 35.0)
	if not is_headless() and (k == "hurt" or k == "down"):
		if at.distance_to(_listener_pos()) < 2.2:
			_tinnitus_level = clampf(maxf(_tinnitus_level, intensity * (0.85 if k == "down" else 0.45)), 0.0, 1.0)


func play_hitmarker(is_head: bool = false, killed: bool = false) -> void:
	_bump("hitmarker")
	if is_head:
		_play_2d(_synth.pick("hitmarkers", "head", _rng), BUS_UI, -3.0,
			_rng.randf_range(0.97, 1.03), Priority.CRITICAL)
	else:
		_play_2d(_synth.pick("hitmarkers", "body", _rng), BUS_UI, -5.0,
			_rng.randf_range(0.96, 1.04), Priority.HIGH)
	if killed:
		_play_2d(_synth.pick("hitmarkers", "kill", _rng), BUS_UI, -2.0,
			_rng.randf_range(0.97, 1.03), Priority.CRITICAL)


func play_match_cue(kind: StringName) -> void:
	_bump("match_cue")
	var k := String(kind)
	if k == "countdown":
		k = "countdown_tick"
	elif k == "start":
		k = "fight_horn"
	var prio := Priority.CRITICAL if k in ["fight_horn", "round_win", "round_loss", "match_win", "match_loss"] else Priority.HIGH
	var vol := -7.0 if k in ["feed_alert", "ping"] else -3.5
	_play_2d(_synth.pick("ui", k, _rng), BUS_UI, vol, 1.0, prio)


func play_ui(kind: StringName) -> void:
	_bump("ui")
	var k := String(kind)
	var vol := -11.0 if k == "focus" else -5.5
	var prio := Priority.LOW if k == "focus" else Priority.HIGH
	var cd := 35 if k == "focus" else 0
	_play_2d(_synth.pick("ui", k, _rng), BUS_UI, vol, _rng.randf_range(0.98, 1.02), prio, "ui_" + k, cd)


func bind_ui_tree(root: Node) -> void:
	if root == null:
		return
	if not root.has_meta("_audio_tree_watched"):
		root.set_meta("_audio_tree_watched", true)
		root.child_entered_tree.connect(bind_ui_tree)
	_bind_ui_node(root)
	for child in root.get_children():
		bind_ui_tree(child)


func _bind_ui_node(n: Node) -> void:
	if n.has_meta("_audio_ui_bound"):
		return
	if n is BaseButton:
		n.set_meta("_audio_ui_bound", true)
		var btn := n as BaseButton
		btn.pressed.connect(func(): play_ui(&"click"))
		btn.focus_entered.connect(func(): play_ui(&"focus"))
		btn.mouse_entered.connect(func():
			if btn.focus_mode != Control.FOCUS_NONE and not btn.disabled:
				play_ui(&"focus"))
	elif n is OptionButton:
		n.set_meta("_audio_ui_bound", true)
		(n as OptionButton).item_selected.connect(func(_idx: int): play_ui(&"click"))
	elif n is Slider:
		n.set_meta("_audio_ui_bound", true)
		(n as Slider).focus_entered.connect(func(): play_ui(&"focus"))
	elif n is LineEdit:
		n.set_meta("_audio_ui_bound", true)
		var le := n as LineEdit
		le.focus_entered.connect(func(): play_ui(&"focus"))
		le.text_submitted.connect(func(_t: String): play_ui(&"click"))


func set_bus_volume(bus_name: String, linear: float) -> void:
	_bump("bus_volume")
	var clamped := clampf(linear, 0.0, 2.0)
	_bus_linear[bus_name] = clamped
	var idx := AudioServer.get_bus_index(bus_name)
	if idx < 0:
		return
	if clamped <= 0.0001:
		AudioServer.set_bus_mute(idx, true)
		AudioServer.set_bus_volume_db(idx, -80.0)
	else:
		AudioServer.set_bus_mute(idx, false)
		AudioServer.set_bus_volume_db(idx, linear_to_db(clamped))


func set_mute_unfocused(enabled: bool) -> void:
	_mute_unfocused = enabled
	if not enabled:
		_restore_focus_mute()


func set_active_listener(listener: AudioListener3D) -> void:
	_listener = listener


# === ACOUSTICS & SURFACES =====================================================

func surface_at(pos: Vector3) -> StringName:
	var w3d := _world_3d()
	if w3d == null:
		return &"concrete"
	var space := w3d.direct_space_state
	if space == null:
		return &"concrete"
	var q := PhysicsRayQueryParameters3D.create(pos + Vector3(0.0, 0.4, 0.0), pos + Vector3(0.0, -1.2, 0.0), LAYER_WORLD)
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return &"concrete"
	return _surface_from_collider(hit.get("collider"))


func probe_acoustics(pos: Vector3) -> Dictionary:
	var result := {
		"indoor": 0.0,
		"openness": 1.0,
		"ceiling_hit": false,
		"avg_wall_dist": 45.0,
		"slap_hits": [],
	}
	var w3d := _world_3d()
	if w3d == null:
		return result
	var space := w3d.direct_space_state
	if space == null:
		return result

	var origin := Vector3(pos.x, maxf(pos.y, 0.8), pos.z)
	var up_q := PhysicsRayQueryParameters3D.create(origin, origin + Vector3.UP * 12.0, LAYER_WORLD)
	var up_hit := space.intersect_ray(up_q)
	var ceiling_hit := not up_hit.is_empty()

	var dirs := [Vector3.RIGHT, Vector3.LEFT, Vector3.BACK, Vector3.FORWARD]
	var close_score := 0.0
	var total_dist := 0.0
	var slaps: Array = []

	for d in dirs:
		var q := PhysicsRayQueryParameters3D.create(origin, origin + d * 45.0, LAYER_WORLD)
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			total_dist += 45.0
		else:
			var dist := origin.distance_to(hit.position)
			total_dist += dist
			close_score += clampf(1.0 - dist / 14.0, 0.0, 1.0)
			if dist >= 8.0 and dist <= 45.0:
				slaps.append({"pos": hit.position, "dist": dist, "normal": hit.normal})

	var indoor := clampf((close_score / 4.0) * 0.78 + (0.45 if ceiling_hit else 0.0), 0.0, 1.0)
	result.indoor = indoor
	result.openness = 1.0 - indoor
	result.ceiling_hit = ceiling_hit
	result.avg_wall_dist = total_dist / 4.0
	result.slap_hits = slaps
	return result


# === PHYSIOLOGY & AMBIENCE LOOP ===============================================

func _process(delta: float) -> void:
	_clock_sec += delta
	if is_headless():
		return
	if not _banks_ready and _bake_thread != null and _bake_thread.is_started() and not _bake_thread.is_alive():
		_bake_thread.wait_to_finish()
		_bake_thread = null
		_on_bake_finished()
	_process_scheduled()
	if _banks_ready:
		_update_physiology(delta)
		_update_ambience(delta)


func _process_scheduled() -> void:
	if _scheduled.is_empty():
		return
	var keep: Array[Dictionary] = []
	for item in _scheduled:
		if float(item.due) <= _clock_sec:
			_play_3d(item.stream, item.pos, item.bus, item.volume_db, item.pitch,
				item.prio, item.unit_size, item.max_dist)
		else:
			keep.append(item)
	_scheduled = keep


func _update_physiology(delta: float) -> void:
	var local := _find_local_player()
	if local == null or not is_instance_valid(local) or not local.is_inside_tree():
		_reset_physiology()
		return
	var health: Object = local.get("health")
	var dead_flag := bool(local.get("is_dead")) or (health != null and bool(health.get("dead")))
	if health == null or dead_flag:
		_reset_physiology()
		return

	var hp_val := float(health.get("hp"))
	var max_hp_val := maxf(float(health.get("max_hp")), 1.0)
	var hp_frac := clampf(hp_val / max_hp_val, 0.0, 1.0)
	var is_downed := bool(local.get("is_downed")) or bool(health.get("downed"))
	var hurt_factor := clampf((0.45 - hp_frac) / 0.45, 0.0, 1.0)
	if is_downed:
		hurt_factor = maxf(hurt_factor, 0.85)

	if bool(local.get("is_sprinting")):
		_exertion = minf(_exertion + delta * 0.35, 1.0)
	else:
		_exertion = maxf(_exertion - delta * 0.45, 0.0)

	# Low-HP / downed dynamic SFX low-pass muffling.
	var target_cutoff := 20500.0
	if hurt_factor > 0.01:
		var floor_hz := 950.0 if is_downed else 1250.0
		target_cutoff = lerpf(20500.0, floor_hz, hurt_factor * hurt_factor)
	_sfx_cutoff = lerpf(_sfx_cutoff, target_cutoff, 1.0 - exp(-6.0 * delta))
	_apply_sfx_muffle(_sfx_cutoff)

	# Heartbeat.
	if hurt_factor > 0.15:
		var hb_db := lerpf(-28.0, -7.0, hurt_factor)
		var hb_pitch := lerpf(0.95, 1.38, hurt_factor)
		_drive_loop(_heartbeat, hb_db, hb_pitch, delta)
	else:
		_silence_loop(_heartbeat, delta)

	# Breathing (panic if downed or very hurt, tired if hurt or sprint exertion).
	var breath_level := maxf(hurt_factor, maxf(_exertion - 0.35, 0.0) * 0.65)
	if breath_level > 0.12:
		var want_panic := is_downed or hurt_factor > 0.6
		var cur_stream := _breath.stream
		var want_key := "breath_panic" if want_panic else "breath_tired"
		if cur_stream == null or not _stream_in_bank("physiology", want_key, cur_stream):
			_breath.stream = _synth.pick("physiology", want_key, _rng)
		_drive_loop(_breath, lerpf(-30.0, -9.0, breath_level), lerpf(0.95, 1.15, breath_level), delta)
	else:
		_silence_loop(_breath, delta)

	# Tinnitus decay.
	_tinnitus_level = maxf(_tinnitus_level - delta * 0.28, 0.0)
	if _tinnitus_level > 0.02:
		_drive_loop(_tinnitus, lerpf(-38.0, -16.0, _tinnitus_level), 1.0, delta)
	else:
		_silence_loop(_tinnitus, delta)


func _reset_physiology() -> void:
	_sfx_cutoff = 20500.0
	_tinnitus_level = 0.0
	_exertion = 0.0
	_apply_sfx_muffle(20500.0)
	for p in [_breath, _heartbeat, _tinnitus]:
		if p != null:
			p.volume_db = -80.0
			if p.playing:
				p.stop()


func _apply_sfx_muffle(cutoff_hz: float) -> void:
	var idx := AudioServer.get_bus_index(BUS_SFX)
	if idx < 0 or AudioServer.get_bus_effect_count(idx) < 1:
		return
	var lpf := AudioServer.get_bus_effect(idx, 0) as AudioEffectLowPassFilter
	if lpf == null:
		return
	var active := cutoff_hz < 19800.0
	AudioServer.set_bus_effect_enabled(idx, 0, active)
	lpf.cutoff_hz = clampf(cutoff_hz, 400.0, 20500.0)


func _update_ambience(delta: float) -> void:
	if _amb_outdoor == null or _amb_indoor == null:
		return
	var in_3d := is_inside_tree() and get_viewport() != null and get_viewport().get_camera_3d() != null
	if not in_3d:
		_silence_loop(_amb_outdoor, delta)
		_silence_loop(_amb_indoor, delta)
		return

	_acoustic_timer -= delta
	if _acoustic_timer <= 0.0:
		_acoustic_timer = 0.15
		_cached_acoustics = probe_acoustics(_listener_pos())

	_indoor_blend = lerpf(_indoor_blend, float(_cached_acoustics.get("indoor", 0.0)), 1.0 - exp(-4.0 * delta))
	var out_gain := cos(_indoor_blend * PI * 0.5)
	var in_gain := sin(_indoor_blend * PI * 0.5)
	_drive_loop(_amb_outdoor, linear_to_db(maxf(out_gain, 0.001)) - 17.0, 1.0, delta)
	_drive_loop(_amb_indoor, linear_to_db(maxf(in_gain, 0.001)) - 15.0, 1.0, delta)


func _drive_loop(p: AudioStreamPlayer, target_db: float, pitch: float, delta: float) -> void:
	if p == null or p.stream == null:
		return
	if not p.playing:
		p.volume_db = -60.0
		p.play()
	p.volume_db = lerpf(p.volume_db, target_db, 1.0 - exp(-8.0 * delta))
	p.pitch_scale = pitch


func _silence_loop(p: AudioStreamPlayer, delta: float) -> void:
	if p == null or not p.playing:
		return
	p.volume_db = lerpf(p.volume_db, -80.0, 1.0 - exp(-10.0 * delta))
	if p.volume_db <= -72.0:
		p.stop()


# === INTERNAL HELPERS =========================================================

func _normalize_weapon(weapon_id: StringName) -> String:
	var s := String(weapon_id)
	return s if s in AudioSynthScript.WEAPON_IDS else "carbine"


func _is_local_node(n: Node) -> bool:
	if n == null or not is_instance_valid(n):
		return false
	return n.is_in_group("local_player") or bool(n.get("is_local"))


func _find_local_player() -> Node3D:
	if not is_inside_tree():
		return null
	return get_tree().get_first_node_in_group("local_player") as Node3D


func _listener_pos() -> Vector3:
	if is_instance_valid(_listener) and _listener.is_inside_tree():
		return _listener.global_position
	if is_inside_tree() and get_viewport() != null:
		var cam := get_viewport().get_camera_3d()
		if is_instance_valid(cam):
			return cam.global_position
	var local := _find_local_player()
	if is_instance_valid(local):
		return local.global_position + Vector3(0.0, 1.5, 0.0)
	return Vector3.ZERO


func _world_3d() -> World3D:
	if not is_inside_tree():
		return null
	var vp := get_viewport()
	if vp == null:
		return null
	var w := vp.find_world_3d()
	if w != null:
		return w
	var cam := vp.get_camera_3d()
	return cam.get_world_3d() if is_instance_valid(cam) else null


func _is_occluded(from: Vector3, to: Vector3) -> bool:
	var w3d := _world_3d()
	if w3d == null:
		return false
	var space := w3d.direct_space_state
	if space == null:
		return false
	var q := PhysicsRayQueryParameters3D.create(from, to, LAYER_WORLD)
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return false
	return hit.position.distance_to(to) > 0.35


func _play_occluded_3d(stream: AudioStream, at: Vector3, volume_db: float, pitch: float,
		prio: int, unit_size: float, max_dist: float, tag: String = "", cooldown_ms: int = 0) -> void:
	if is_headless() or stream == null:
		return
	var listener := _listener_pos()
	var occ := listener.distance_to(at) > 2.0 and _is_occluded(listener, at)
	var bus := BUS_OCCLUDED if occ else BUS_SFX
	var db := volume_db - (4.5 if occ else 0.0)
	_play_3d(stream, at, bus, db, pitch, prio, unit_size, max_dist, tag, cooldown_ms)


func _flyby_point(muzzle: Vector3, end: Vector3, listener: Vector3) -> Dictionary:
	var seg_len := muzzle.distance_to(end)
	if seg_len < 2.0:
		return {}
	var cp := Geometry3D.get_closest_point_to_segment(listener, muzzle, end)
	var d := cp.distance_to(listener)
	if d < 3.5 and cp.distance_to(muzzle) > 1.5:
		return {"pos": cp, "dist": d}
	return {}


func _resolve_impact_surface(pos: Vector3, passed: StringName) -> StringName:
	if passed != &"concrete" and String(passed) in ["wood", "metal", "brick", "dirt", "flesh_body", "flesh_head"]:
		return passed
	var w3d := _world_3d()
	if w3d == null:
		return passed
	var space := w3d.direct_space_state
	if space == null:
		return passed
	# Short probe around impact point (down + horizontal) to pick up wall/crate material if caller used default.
	for off in [Vector3(0, -0.3, 0), Vector3(0.3, 0, 0), Vector3(-0.3, 0, 0), Vector3(0, 0, 0.3), Vector3(0, 0, -0.3)]:
		var q := PhysicsRayQueryParameters3D.create(pos - off, pos + off, LAYER_WORLD)
		var hit := space.intersect_ray(q)
		if not hit.is_empty():
			return _surface_from_collider(hit.get("collider"))
	return passed


func _surface_from_collider(col: Object) -> StringName:
	if col == null:
		return &"concrete"
	if col.has_meta("surface"):
		return StringName(str(col.get_meta("surface")))
	if col is Node:
		var node := col as Node
		for s in ["metal", "wood", "brick", "dirt", "concrete"]:
			if node.is_in_group("surface_" + s):
				return StringName(s)
		for child in node.get_children():
			if child is MeshInstance3D:
				var mi := child as MeshInstance3D
				var mat := mi.material_override as StandardMaterial3D
				if mat == null and mi.mesh != null and mi.mesh.get_surface_count() > 0:
					mat = mi.mesh.surface_get_material(0) as StandardMaterial3D
				if mat != null:
					return _surface_from_material(mat)
	return &"concrete"


func _surface_from_material(mat: StandardMaterial3D) -> StringName:
	if mat.metallic >= 0.2:
		return &"metal"
	var c := mat.albedo_color
	if c.r <= 0.25 and c.g <= 0.24 and c.b <= 0.21 and mat.roughness >= 0.96:
		return &"dirt"
	if c.r >= 0.35 and (c.r - c.g) >= 0.07 and (c.g - c.b) <= 0.055:
		return &"brick"
	if (c.r - c.g) >= 0.05 and (c.g - c.b) >= 0.05:
		return &"wood"
	return &"concrete"


func _stream_in_bank(bank_name: String, key: String, stream: AudioStream) -> bool:
	return _synth.stream_in_bank(bank_name, key, stream)
