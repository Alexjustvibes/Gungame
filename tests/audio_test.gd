extends Node3D
## Headless audio synthesis, bus layout, spatial probing, and stress checks.
## Run with:
##   Godot_console.exe --headless --path . res://tests/audio_test.tscn

const AudioSynthScript := preload("res://autoload/audio_synth.gd")

const REQUIRED_BANKS := [
	"carbine", "pistol", "shotgun", "smg", "marksman", "revolver",
	"tails", "impacts", "footsteps", "reloads", "throwables",
	"hitmarkers", "ui", "ambience", "physiology",
]

const REQUIRED_BUSES := [
	["Master", ""],
	["SFX", "Master"],
	["Weapons", "SFX"],
	["ReverbIndoor", "SFX"],
	["ReverbOutdoor", "SFX"],
	["Occluded", "SFX"],
	["UI", "Master"],
	["Ambience", "Master"],
	["Physiology", "Master"],
]

var failures := 0
var _audio: Node
var _created_audio := false


func _ready() -> void:
	await _run()
	if _created_audio and is_instance_valid(_audio):
		_audio.queue_free()
		await get_tree().process_frame
	print("\nRESULT: %s (%d failure(s))" % ["ALL PASS" if failures == 0 else "FAIL", failures])
	get_tree().quit(failures)


func _check(test_name: String, ok: bool, detail: String = "") -> void:
	print("%s  %s%s" % ["PASS" if ok else "FAIL", test_name, "" if detail == "" else "  (" + detail + ")"])
	if not ok:
		failures += 1


func _run() -> void:
	_test_synth_banks()
	_setup_audio_node()
	await get_tree().physics_frame
	_test_buses_and_headless()
	await _test_acoustics_and_surfaces()
	_test_ui_binding()
	await _test_headless_stress_500()


func _test_synth_banks() -> void:
	var t0 := Time.get_ticks_msec()
	var synth := AudioSynthScript.new()
	synth.bake_all()
	var elapsed := Time.get_ticks_msec() - t0
	_check("AudioSynth bakes cleanly", synth.is_baked(), "%d ms" % elapsed)

	var total_streams := 0
	var bad_streams := 0
	var missing_banks: Array[String] = []

	for bname in REQUIRED_BANKS:
		if not synth.banks.has(bname):
			missing_banks.append(bname)
			continue
		var bank: Dictionary = synth.banks[bname]
		for subkey in bank.keys():
			var list: Array = bank[subkey]
			if list.is_empty():
				bad_streams += 1
				continue
			for stream in list:
				total_streams += 1
				if not _validate_wav(stream, bname + "/" + str(subkey)):
					bad_streams += 1

	# Also validate flybys bank.
	if synth.banks.has("flybys"):
		for subkey in synth.banks["flybys"].keys():
			for stream in synth.banks["flybys"][subkey]:
				total_streams += 1
				if not _validate_wav(stream, "flybys/" + str(subkey)):
					bad_streams += 1

	_check("all 15 required AudioSynth banks present", missing_banks.is_empty(),
		"missing: %s" % str(missing_banks))
	_check("all %d generated AudioStreamWAV buffers valid 44.1kHz mono PCM" % total_streams,
		bad_streams == 0 and total_streams >= 120,
		"%d streams, %d invalid" % [total_streams, bad_streams])

	# Verify weapon layers and randomized variants.
	var variant_ok := true
	for wid in AudioSynthScript.WEAPON_IDS:
		var wb: Dictionary = synth.banks.get(wid, {})
		for layer in ["close", "distant", "mech"]:
			var arr: Array = wb.get(layer, [])
			if arr.size() < 3:
				variant_ok = false
		var c0: AudioStreamWAV = wb.get("close", [null])[0]
		var c1: AudioStreamWAV = wb.get("close", [null, null])[1]
		if c0 == null or c1 == null or c0.data == c1.data:
			variant_ok = false
	_check("weapon banks have 3+ randomized variants for close/distant/mech", variant_ok)

	# Verify looping ambience and physiology streams.
	var amb_out: AudioStreamWAV = synth.pick("ambience", "outdoor")
	var amb_in: AudioStreamWAV = synth.pick("ambience", "indoor")
	var hb: AudioStreamWAV = synth.pick("physiology", "heartbeat")
	var br: AudioStreamWAV = synth.pick("physiology", "breath_panic")
	var tin: AudioStreamWAV = synth.pick("physiology", "tinnitus")
	var loops_ok := true
	for w in [amb_out, amb_in, hb, br, tin]:
		if w == null or w.loop_mode != AudioStreamWAV.LOOP_FORWARD or w.loop_end <= 0:
			loops_ok = false
	_check("ambience and physiology buffers configured for seamless looping", loops_ok)


func _validate_wav(stream: Variant, label: String) -> bool:
	if not (stream is AudioStreamWAV):
		print("  INVALID stream type: ", label)
		return false
	var w := stream as AudioStreamWAV
	if w.format != AudioStreamWAV.FORMAT_16_BITS or w.mix_rate != 44100 or w.stereo:
		print("  INVALID wav format/rate/mono: ", label)
		return false
	if w.data.is_empty() or (w.data.size() % 2) != 0:
		print("  INVALID wav data length: ", label)
		return false
	var sample_count := w.data.size() / 2
	var peak := 0
	for i in sample_count:
		var s := w.data.decode_s16(i * 2)
		if s < -32768 or s > 32767:
			print("  OUT OF RANGE sample: ", label)
			return false
		peak = maxi(peak, absi(s))
	if peak == 0:
		print("  SILENT buffer: ", label)
		return false
	return true


func _setup_audio_node() -> void:
	_audio = get_node_or_null("/root/Audio")
	if _audio == null:
		var audio_script := load("res://autoload/audio.gd") as GDScript
		_audio = audio_script.new()
		_audio.name = "Audio"
		add_child(_audio)
		_created_audio = true


func _test_buses_and_headless() -> void:
	_check("Audio.is_headless() true under headless/Dummy driver", _audio.call("is_headless"),
		"driver=%s display=%s" % [AudioServer.get_driver_name(), DisplayServer.get_name()])
	_check("headless mode spawns 0 child AudioStreamPlayer nodes", _audio.get_child_count() == 0,
		"children=%d" % _audio.get_child_count())

	var bus_ok := true
	for pair in REQUIRED_BUSES:
		var bname: String = pair[0]
		var want_send: String = pair[1]
		var idx := AudioServer.get_bus_index(bname)
		if idx < 0:
			bus_ok = false
			print("  Missing bus: ", bname)
		elif want_send != "" and String(AudioServer.get_bus_send(idx)) != want_send:
			bus_ok = false
			print("  Wrong send on %s: got %s want %s" % [bname, AudioServer.get_bus_send(idx), want_send])
	_check("all 9 audio buses created with expected routing", bus_ok)

	var master_idx := AudioServer.get_bus_index("Master")
	var sfx_idx := AudioServer.get_bus_index("SFX")
	var rev_in_idx := AudioServer.get_bus_index("ReverbIndoor")
	var rev_out_idx := AudioServer.get_bus_index("ReverbOutdoor")
	var occ_idx := AudioServer.get_bus_index("Occluded")
	var fx_ok := master_idx >= 0 and AudioServer.get_bus_effect(master_idx, 0) is AudioEffectLimiter \
		and sfx_idx >= 0 and AudioServer.get_bus_effect(sfx_idx, 0) is AudioEffectLowPassFilter \
		and not AudioServer.is_bus_effect_enabled(sfx_idx, 0) \
		and AudioServer.get_bus_effect(sfx_idx, 1) is AudioEffectCompressor \
		and rev_in_idx >= 0 and AudioServer.get_bus_effect(rev_in_idx, 0) is AudioEffectReverb \
		and rev_out_idx >= 0 and AudioServer.get_bus_effect(rev_out_idx, 0) is AudioEffectReverb \
		and occ_idx >= 0 and AudioServer.get_bus_effect(occ_idx, 0) is AudioEffectLowPassFilter
	_check("bus effects configured (Limiter, bypassed SFX LPF+Comp, Reverbs, Occluded LPF)", fx_ok)


func _test_acoustics_and_surfaces() -> void:
	var arena := Node3D.new()
	add_child(arena)

	# Dirt ground + metal block + wood crate + enclosed room.
	var mat_dirt := StandardMaterial3D.new()
	mat_dirt.albedo_color = Color(0.2, 0.19, 0.17)
	mat_dirt.roughness = 1.0
	_make_static_box(arena, Vector3(0, -0.5, 0), Vector3(80, 1, 80), mat_dirt)

	var mat_metal := StandardMaterial3D.new()
	mat_metal.albedo_color = Color(0.28, 0.31, 0.3)
	mat_metal.metallic = 0.4
	_make_static_box(arena, Vector3(8, 0.5, 0), Vector3(3, 1, 3), mat_metal)

	var mat_wood := StandardMaterial3D.new()
	mat_wood.albedo_color = Color(0.33, 0.25, 0.17)
	mat_wood.roughness = 0.9
	_make_static_box(arena, Vector3(-8, 0.5, 0), Vector3(3, 1, 3), mat_wood)

	# Enclosed room around (20, 0, 20) with 4 walls and roof.
	var mat_conc := StandardMaterial3D.new()
	mat_conc.albedo_color = Color(0.46, 0.45, 0.42)
	mat_conc.roughness = 0.95
	_make_static_box(arena, Vector3(20, 1.5, 16), Vector3(8, 3, 0.4), mat_conc)
	_make_static_box(arena, Vector3(20, 1.5, 24), Vector3(8, 3, 0.4), mat_conc)
	_make_static_box(arena, Vector3(16, 1.5, 20), Vector3(0.4, 3, 8), mat_conc)
	_make_static_box(arena, Vector3(24, 1.5, 20), Vector3(0.4, 3, 8), mat_conc)
	_make_static_box(arena, Vector3(20, 3.2, 20), Vector3(8, 0.4, 8), mat_conc)

	await get_tree().physics_frame
	await get_tree().physics_frame

	var s_dirt: StringName = _audio.call("surface_at", Vector3(0, 0.2, 0))
	var s_metal: StringName = _audio.call("surface_at", Vector3(8, 1.2, 0))
	var s_wood: StringName = _audio.call("surface_at", Vector3(-8, 1.2, 0))
	_check("surface_at detects dirt, metal, and wood",
		s_dirt == &"dirt" and s_metal == &"metal" and s_wood == &"wood",
		"dirt=%s metal=%s wood=%s" % [s_dirt, s_metal, s_wood])

	var outdoor_ac: Dictionary = _audio.call("probe_acoustics", Vector3(0, 1.0, -15))
	var indoor_ac: Dictionary = _audio.call("probe_acoustics", Vector3(20, 1.0, 20))
	_check("probe_acoustics distinguishes indoor room from open outdoors",
		float(indoor_ac.get("indoor", 0.0)) > 0.7 and float(outdoor_ac.get("indoor", 1.0)) < 0.35
		and bool(indoor_ac.get("ceiling_hit", false)),
		"indoor=%.2f outdoor=%.2f" % [indoor_ac.get("indoor", -1.0), outdoor_ac.get("indoor", -1.0)])

	arena.queue_free()
	await get_tree().physics_frame


func _make_static_box(parent: Node, pos: Vector3, size: Vector3, mat: StandardMaterial3D) -> void:
	var body := StaticBody3D.new()
	body.position = pos
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	bm.material = mat
	mi.mesh = bm
	body.add_child(mi)
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = size
	cs.shape = sh
	body.add_child(cs)
	parent.add_child(body)


func _test_ui_binding() -> void:
	var root := Control.new()
	var btn := Button.new()
	var edit := LineEdit.new()
	root.add_child(btn)
	root.add_child(edit)
	add_child(root)

	_audio.debug_counts.clear()
	_audio.call("bind_ui_tree", root)
	_audio.call("bind_ui_tree", root)  # must be idempotent
	btn.pressed.emit()
	_check("bind_ui_tree wires button events idempotently",
		int(_audio.debug_counts.get("ui", 0)) == 1,
		"ui count=%d" % int(_audio.debug_counts.get("ui", 0)))

	root.queue_free()
	await get_tree().process_frame


func _test_headless_stress_500() -> void:
	var children_before := _audio.get_child_count()
	_audio.debug_counts.clear()

	var weapons := [&"carbine", &"pistol", &"shotgun", &"smg", &"marksman", &"revolver"]
	var surfaces := [&"concrete", &"wood", &"metal", &"dirt", &"crawl"]
	var stages := [&"start", &"mag_out", &"mag_in", &"bolt", &"done", &"cancel"]
	var ui_kinds := [&"focus", &"click", &"back", &"error", &"host_found", &"menu_open", &"menu_close"]
	var buses := ["Master", "SFX", "Weapons", "UI", "Ambience", "Physiology", "NoSuchBus"]

	# 500 rapid stress iterations across core methods.
	for i in 500:
		match i % 6:
			0:
				var wid: StringName = weapons[i % weapons.size()]
				_audio.call("play_shot", Vector3(0, 1.4, 15), Vector3(0, 1.4, -15),
					1 if (i % 2 == 0) else 2, wid, 1.0, null, surfaces[i % 4])
			1:
				_audio.call("play_footstep", Vector3(i * 0.1, 0, 0), surfaces[i % surfaces.size()],
					i % 3 == 0, i % 3 == 1, i % 3 == 2)
			2:
				_audio.call("play_reload_stage", Vector3.ZERO, weapons[i % weapons.size()],
					stages[i % stages.size()])
			3:
				_audio.call("play_hitmarker", i % 2 == 0, i % 4 == 0)
			4:
				_audio.call("play_ui", ui_kinds[i % ui_kinds.size()])
			5:
				var b: String = buses[i % buses.size()]
				_audio.call("set_bus_volume", b, 0.0 if (i % 12 == 5) else 0.85)

	# Exercise remaining API methods cleanly too.
	_audio.call("play_click", Vector3.ZERO, &"pistol")
	_audio.call("play_swap", Vector3.ZERO, &"carbine", true)
	_audio.call("play_heal", Vector3.ZERO, &"zip")
	_audio.call("play_landing", Vector3.ZERO, &"concrete", 1.1)
	_audio.call("play_stance", Vector3.ZERO, true)
	_audio.call("play_melee", Vector3.ZERO, true)
	_audio.call("play_throwable", Vector3.ZERO, &"frag", &"explosion")
	_audio.call("play_pickup", Vector3.ZERO)
	_audio.call("play_player_state", Vector3.ZERO, &"hurt", 0.9)
	_audio.call("play_match_cue", &"fight_horn")
	_audio.call("set_mute_unfocused", true)
	_audio.call("set_mute_unfocused", false)
	_audio.call("set_active_listener", null)

	# Restore bus volumes cleanly.
	for b in ["Master", "SFX", "Weapons", "ReverbIndoor", "ReverbOutdoor", "Occluded", "UI", "Ambience", "Physiology"]:
		_audio.call("set_bus_volume", b, 1.0)

	var total_logged := 0
	for v in _audio.debug_counts.values():
		total_logged += int(v)

	var sfx_idx := AudioServer.get_bus_index("SFX")
	var bus_clean := sfx_idx >= 0 and not AudioServer.is_bus_mute(sfx_idx) \
		and is_equal_approx(AudioServer.get_bus_volume_db(sfx_idx), 0.0) \
		and not AudioServer.is_bus_mute(AudioServer.get_bus_index("Master"))

	_check("500+ stress calls logged cleanly in debug_counts",
		int(_audio.debug_counts.get("shot", 0)) >= 83
		and int(_audio.debug_counts.get("footstep", 0)) >= 83
		and int(_audio.debug_counts.get("reload_stage", 0)) >= 83
		and int(_audio.debug_counts.get("hitmarker", 0)) >= 83
		and int(_audio.debug_counts.get("ui", 0)) >= 83
		and total_logged >= 510,
		"total_logged=%d counts=%s" % [total_logged, str(_audio.debug_counts)])
	_check("0 leaked nodes after 500+ headless stress calls",
		_audio.get_child_count() == children_before and _audio.get_child_count() == 0,
		"children=%d" % _audio.get_child_count())
	_check("clean audio bus state restored", bus_clean)
