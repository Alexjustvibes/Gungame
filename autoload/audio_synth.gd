class_name AudioSynth
extends RefCounted
## Procedural 44.1 kHz 16-bit mono PCM synthesizer for Gungame.
## Uses Cytomic trapezoidal state-variable filters (SVF), Paul Kellet pink noise,
## pitch-swept body transients, inharmonic FM/modal partials, tanh saturation,
## and clickless envelopes to bake multi-variant audio banks at startup.

const SAMPLE_RATE := 44100
const _PI_OVER_SR := PI / 44100.0
const _MAX_SVF_HZ := 44100.0 * 0.42
const _INV_24BIT := 2.0 / 16777215.0
const WEAPON_IDS := ["carbine", "pistol", "shotgun", "smg", "marksman", "revolver"]

const WEAPON_SPECS := {
	"carbine": {
		"dur": 0.42, "punch_f0": 210.0, "punch_f1": 52.0, "punch_rate": 28.0, "punch_decay": 16.0, "punch_amp": 0.95,
		"crack_hz0": 7200.0, "crack_hz1": 650.0, "crack_rate": 26.0, "crack_decay": 22.0, "crack_amp": 1.25,
		"roar_bpf": 1150.0, "roar_decay": 11.0, "roar_amp": 0.55,
		"mech_hz": 2400.0, "dist_hz0": 1400.0, "dist_hz1": 240.0, "dist_dur": 0.48,
	},
	"pistol": {
		"dur": 0.28, "punch_f0": 260.0, "punch_f1": 78.0, "punch_rate": 38.0, "punch_decay": 24.0, "punch_amp": 0.78,
		"crack_hz0": 8400.0, "crack_hz1": 1100.0, "crack_rate": 36.0, "crack_decay": 30.0, "crack_amp": 1.05,
		"roar_bpf": 1650.0, "roar_decay": 18.0, "roar_amp": 0.42,
		"mech_hz": 3100.0, "dist_hz0": 1600.0, "dist_hz1": 360.0, "dist_dur": 0.32,
	},
	"shotgun": {
		"dur": 0.56, "punch_f0": 155.0, "punch_f1": 36.0, "punch_rate": 18.0, "punch_decay": 9.5, "punch_amp": 1.35,
		"crack_hz0": 5800.0, "crack_hz1": 380.0, "crack_rate": 16.0, "crack_decay": 14.0, "crack_amp": 1.30,
		"roar_bpf": 680.0, "roar_decay": 7.5, "roar_amp": 0.85,
		"mech_hz": 1450.0, "dist_hz0": 950.0, "dist_hz1": 160.0, "dist_dur": 0.62,
	},
	"smg": {
		"dur": 0.24, "punch_f0": 240.0, "punch_f1": 68.0, "punch_rate": 42.0, "punch_decay": 26.0, "punch_amp": 0.72,
		"crack_hz0": 7800.0, "crack_hz1": 950.0, "crack_rate": 40.0, "crack_decay": 34.0, "crack_amp": 0.98,
		"roar_bpf": 1450.0, "roar_decay": 22.0, "roar_amp": 0.40,
		"mech_hz": 3550.0, "dist_hz0": 1500.0, "dist_hz1": 320.0, "dist_dur": 0.28,
	},
	"marksman": {
		"dur": 0.58, "punch_f0": 185.0, "punch_f1": 42.0, "punch_rate": 20.0, "punch_decay": 11.0, "punch_amp": 1.20,
		"crack_hz0": 9200.0, "crack_hz1": 520.0, "crack_rate": 22.0, "crack_decay": 16.0, "crack_amp": 1.40,
		"roar_bpf": 920.0, "roar_decay": 8.5, "roar_amp": 0.75,
		"mech_hz": 2050.0, "dist_hz0": 1200.0, "dist_hz1": 185.0, "dist_dur": 0.65,
	},
	"revolver": {
		"dur": 0.46, "punch_f0": 220.0, "punch_f1": 56.0, "punch_rate": 26.0, "punch_decay": 14.0, "punch_amp": 1.05,
		"crack_hz0": 8800.0, "crack_hz1": 780.0, "crack_rate": 24.0, "crack_decay": 19.0, "crack_amp": 1.32,
		"roar_bpf": 1350.0, "roar_decay": 12.0, "roar_amp": 0.60,
		"mech_hz": 3900.0, "dist_hz0": 1450.0, "dist_hz1": 260.0, "dist_dur": 0.50,
	},
}

## bank_name -> { key -> Array[AudioStreamWAV] }
var banks: Dictionary = {}
var _mutex := Mutex.new()
var _essential_baked := false
var _baked := false


## Bake only the essential menu/UI and hitmarker banks (< 200 ms on main thread).
func bake_essential(force := false) -> void:
	if _essential_baked and not force:
		return
	var hm := _bake_hitmarkers()
	var ui := _bake_ui_and_match()
	_mutex.lock()
	banks["hitmarkers"] = hm
	banks["ui"] = ui
	_essential_baked = true
	_mutex.unlock()


## Bake all remaining banks into a staging Dictionary, then merge cleanly.
## Safe to execute on a background Thread while the main thread reads essential banks.
func bake_remaining(force := false) -> void:
	if _baked and not force:
		return
	var staged: Dictionary = {}
	for wid in WEAPON_IDS:
		staged[wid] = _bake_weapon(wid)
	staged["tails"] = _bake_tails()
	staged["flybys"] = _bake_flybys()
	staged["impacts"] = _bake_impacts()
	staged["footsteps"] = _bake_footsteps()
	staged["reloads"] = _bake_reloads()
	staged["throwables"] = _bake_throwables()
	staged["ambience"] = _bake_ambience()
	staged["physiology"] = _bake_physiology()

	var need_essential := false
	_mutex.lock()
	need_essential = not _essential_baked
	_mutex.unlock()
	if need_essential:
		staged["hitmarkers"] = _bake_hitmarkers()
		staged["ui"] = _bake_ui_and_match()

	_mutex.lock()
	for k in staged:
		banks[k] = staged[k]
	_essential_baked = true
	_baked = true
	_mutex.unlock()


## Bake every procedural sound bank (idempotent unless force := true).
func bake_all(force := false) -> void:
	if _baked and not force:
		return
	if force:
		_mutex.lock()
		banks.clear()
		_essential_baked = false
		_baked = false
		_mutex.unlock()
	bake_essential(force)
	bake_remaining(force)


func is_baked() -> bool:
	return _baked


## Pick a randomized variant from `banks[bank_name][key]`, or null if missing.
func pick(bank_name: String, key: String, rng: RandomNumberGenerator = null) -> AudioStreamWAV:
	if _baked:
		var bank: Dictionary = banks.get(bank_name, {})
		if bank.is_empty():
			return null
		var arr: Array = bank.get(key, [])
		if arr.is_empty():
			return null
		var idx := rng.randi() % arr.size() if rng != null else 0
		return arr[idx] as AudioStreamWAV
	_mutex.lock()
	var bank_m: Dictionary = banks.get(bank_name, {})
	var arr_m: Array = bank_m.get(key, []) if not bank_m.is_empty() else []
	var result: AudioStreamWAV = null
	if not arr_m.is_empty():
		var idx_m := rng.randi() % arr_m.size() if rng != null else 0
		result = arr_m[idx_m] as AudioStreamWAV
	_mutex.unlock()
	return result


func stream_in_bank(bank_name: String, key: String, stream: AudioStream) -> bool:
	if _baked:
		var bank: Dictionary = banks.get(bank_name, {})
		var arr: Array = bank.get(key, [])
		return stream in arr
	_mutex.lock()
	var bank_m: Dictionary = banks.get(bank_name, {})
	var arr_m: Array = bank_m.get(key, [])
	var found := stream in arr_m
	_mutex.unlock()
	return found


func _rng_for(tag: String, variant: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(hash("%s_%d" % [tag, variant])) ^ 0x51A7F00D
	return rng


# === WEAPON BANKS =============================================================

func _bake_weapon(wid: String) -> Dictionary:
	var spec: Dictionary = WEAPON_SPECS[wid]
	var close_list: Array[AudioStreamWAV] = []
	var dist_list: Array[AudioStreamWAV] = []
	var mech_list: Array[AudioStreamWAV] = []
	for v in 3:
		close_list.append(_make_weapon_close(wid, spec, v))
		dist_list.append(_make_weapon_distant(wid, spec, v))
		mech_list.append(_make_weapon_mech(wid, spec, v))
	return {"close": close_list, "distant": dist_list, "mech": mech_list}


func _make_weapon_close(wid: String, spec: Dictionary, v: int) -> AudioStreamWAV:
	var rng := _rng_for("wpn_close_" + wid, v)
	var pitch_jit := rng.randf_range(0.94, 1.06)
	var dur: float = spec.dur
	var n := int(SAMPLE_RATE * dur)
	var out := _buf(dur)

	# 1. Chest punch: pitch-swept low transient.
	_add_pitch_sweep(out, spec.punch_f0 * pitch_jit, spec.punch_f1 * pitch_jit,
		spec.punch_rate, spec.punch_decay, spec.punch_amp)

	# 2. Muzzle blast crack: swept low-pass over pink+white hybrid noise.
	var noise := _hybrid_noise(n, 0.45, rng)
	var crack := _svf_sweep_lpf(noise, spec.crack_hz0 * pitch_jit, spec.crack_hz1, spec.crack_rate, 0.8)
	_add_burst(out, crack, 0.0, spec.crack_decay, spec.crack_amp, 0.0006)

	# 3. Mid pressure roar (band-passed pink noise).
	var pink := _pink_noise(n, rng)
	var roar := _svf_bpf(pink, spec.roar_bpf * pitch_jit, 1.15)
	_add_burst(out, roar, 0.002, spec.roar_decay, spec.roar_amp, 0.002)

	# 4. Crisp primer snap in first 6 ms.
	var snap := _svf_hpf(_white_noise(int(SAMPLE_RATE * 0.03), rng), 2600.0, 0.9)
	_add_burst(out, snap, 0.0, 140.0, 0.65, 0.0003)

	if wid == "shotgun":
		# Dense multi-impulse pellet/wad slam.
		var crackle := _crackle_noise(n, 0.014, rng)
		_add_burst(out, _svf_lpf(crackle, 2400.0, 0.7), 0.004, 18.0, 0.75, 0.001)
	elif wid == "revolver":
		# Cylinder-gap metallic bark.
		_add_modal_partials(out, 1950.0 * pitch_jit, [1.0, 1.72, 2.58], [0.22, 0.16, 0.1],
			[45.0, 60.0, 80.0], 0.001, 0.35, 1.41)

	_apply_early_reflections(out, [3.8, 9.2], [0.18, 0.10])
	return _finalize(out, 1.65, 0.92, 0.0005, 0.025)


func _make_weapon_distant(wid: String, spec: Dictionary, v: int) -> AudioStreamWAV:
	var rng := _rng_for("wpn_dist_" + wid, v)
	var jit := rng.randf_range(0.93, 1.07)
	var dur: float = spec.dist_dur
	var n := int(SAMPLE_RATE * dur)
	var out := _buf(dur)

	_add_pitch_sweep(out, spec.punch_f0 * 0.68 * jit, spec.punch_f1 * 0.85,
		16.0, 8.5, spec.punch_amp * 0.6)
	var pink := _pink_noise(n, rng)
	var report := _svf_sweep_lpf(pink, spec.dist_hz0 * jit, spec.dist_hz1, 10.0, 0.75)
	_add_burst(out, report, 0.0, 6.2, 1.15, 0.006)
	var slap := _svf_bpf(_pink_noise(n, rng), 420.0 * jit, 1.2)
	_add_burst(out, slap, 0.045, 5.2, 0.48, 0.008)
	_apply_early_reflections(out, [24.0, 58.0, 110.0], [0.28, 0.18, 0.1])
	return _finalize(out, 1.25, 0.85, 0.005, 0.045)


func _make_weapon_mech(wid: String, spec: Dictionary, v: int) -> AudioStreamWAV:
	var rng := _rng_for("wpn_mech_" + wid, v)
	var jit := rng.randf_range(0.95, 1.05)
	var dur := 0.16
	var n := int(SAMPLE_RATE * dur)
	var out := _buf(dur)

	var base_hz: float = spec.mech_hz * jit
	_add_modal_partials(out, base_hz, [1.0, 1.63, 2.41, 3.19], [0.35, 0.25, 0.18, 0.1],
		[65.0, 85.0, 110.0, 130.0], 0.004, 0.5, 1.52)
	if wid != "revolver":
		# Bolt return clack ~42-60ms later.
		var return_t := 0.036 if wid == "smg" else 0.052
		_add_modal_partials(out, base_hz * 0.86, [1.0, 1.48, 2.3], [0.3, 0.22, 0.12],
			[75.0, 95.0, 120.0], return_t, 0.3, 1.38)
	var friction := _svf_bpf(_white_noise(n, rng), base_hz * 1.1, 2.0)
	_add_burst(out, friction, 0.002, 55.0, 0.35, 0.001)
	return _finalize(out, 1.15, 0.72, 0.001, 0.015)


# === TAILS & WALL-SLAP REFLECTIONS ============================================

func _bake_tails() -> Dictionary:
	var indoor: Array[AudioStreamWAV] = []
	var outdoor: Array[AudioStreamWAV] = []
	var slap: Array[AudioStreamWAV] = []
	for v in 2:
		indoor.append(_make_tail_indoor(v))
		outdoor.append(_make_tail_outdoor(v))
		slap.append(_make_tail_slap(v))
	return {"indoor": indoor, "outdoor": outdoor, "slap": slap}


func _make_tail_indoor(v: int) -> AudioStreamWAV:
	var rng := _rng_for("tail_in", v)
	var dur := 0.32
	var n := int(SAMPLE_RATE * dur)
	var out := _buf(dur)
	var pink := _pink_noise(n, rng)
	var body := _svf_sweep_lpf(pink, 2100.0, 380.0, 9.5, 0.72)
	var box_res := _svf_bpf(_pink_noise(n, rng), rng.randf_range(460.0, 620.0), 1.6)
	_add_burst(out, body, 0.012, 11.0, 0.8, 0.006)
	_add_burst(out, box_res, 0.018, 9.5, 0.42, 0.008)
	_apply_early_reflections(out, [11.0, 27.0, 44.0, 71.0], [0.45, 0.35, 0.24, 0.16])
	return _finalize(out, 1.05, 0.78, 0.006, 0.04)


func _make_tail_outdoor(v: int) -> AudioStreamWAV:
	var rng := _rng_for("tail_out", v)
	var dur := 0.65
	var n := int(SAMPLE_RATE * dur)
	var out := _buf(dur)
	var pink := _pink_noise(n, rng)
	var wash := _svf_sweep_lpf(pink, 1450.0, 190.0, 5.0, 0.7)
	_add_burst(out, wash, 0.025, 5.2, 0.75, 0.015)
	_apply_early_reflections(out, [48.0, 115.0, 210.0], [0.30, 0.20, 0.12])
	return _finalize(out, 1.0, 0.72, 0.015, 0.07)


func _make_tail_slap(v: int) -> AudioStreamWAV:
	var rng := _rng_for("tail_slap", v)
	var dur := 0.20
	var n := int(SAMPLE_RATE * dur)
	var out := _buf(dur)
	var pink := _pink_noise(n, rng)
	var snap := _svf_bpf(pink, rng.randf_range(680.0, 960.0), 1.3)
	_add_burst(out, snap, 0.0, 18.0, 0.9, 0.002)
	_apply_early_reflections(out, [14.0, 32.0], [0.38, 0.22])
	return _finalize(out, 1.1, 0.76, 0.002, 0.025)


# === BULLET FLYBYS ============================================================

func _bake_flybys() -> Dictionary:
	var crack: Array[AudioStreamWAV] = []
	var whoosh: Array[AudioStreamWAV] = []
	for v in 3:
		crack.append(_make_flyby_crack(v))
		whoosh.append(_make_flyby_whoosh(v))
	return {"crack": crack, "whoosh": whoosh}


func _make_flyby_crack(v: int) -> AudioStreamWAV:
	var rng := _rng_for("fly_crack", v)
	var jit := rng.randf_range(0.92, 1.08)
	var dur := 0.16
	var n := int(SAMPLE_RATE * dur)
	var out := _buf(dur)
	# Supersonic N-wave ballistic whip + air tear.
	_add_pitch_sweep(out, 3600.0 * jit, 420.0, 160.0, 110.0, 0.95, 0.0, 0.025)
	var tear := _svf_sweep_lpf(_white_noise(n, rng), 6200.0 * jit, 450.0, 35.0, 0.85)
	_add_burst(out, tear, 0.001, 28.0, 1.0, 0.0004)
	return _finalize(out, 1.5, 0.9, 0.0003, 0.02)


func _make_flyby_whoosh(v: int) -> AudioStreamWAV:
	var rng := _rng_for("fly_whoosh", v)
	var jit := rng.randf_range(0.9, 1.1)
	var dur := 0.18
	var n := int(SAMPLE_RATE * dur)
	var doppler := _svf_sweep_bpf(_pink_noise(n, rng), 1150.0 * jit, 260.0 * jit, 1.65)
	var step := PI / float(n)
	var ang := 0.0
	for i in n:
		var env := sin(ang)
		doppler[i] *= env * env * 1.35
		ang += step
	return _finalize(doppler, 1.1, 0.78, 0.005, 0.02)


# === SURFACE BULLET IMPACTS ===================================================

func _bake_impacts() -> Dictionary:
	var out := {}
	for surf in ["concrete", "wood", "metal", "brick", "dirt", "flesh_body", "flesh_head"]:
		var list: Array[AudioStreamWAV] = []
		for v in 3:
			list.append(_make_impact(surf, v))
		out[surf] = list
	return out


func _make_impact(surf: String, v: int) -> AudioStreamWAV:
	var rng := _rng_for("imp_" + surf, v)
	var jit := rng.randf_range(0.92, 1.08)
	var dur := 0.24 if surf != "metal" else 0.34
	var n := int(SAMPLE_RATE * dur)
	var out := _buf(dur)

	match surf:
		"concrete":
			_add_pitch_sweep(out, 320.0 * jit, 95.0, 45.0, 48.0, 0.55)
			var grit := _svf_bpf(_crackle_noise(n, 0.03, rng), 1950.0 * jit, 1.1)
			var chip := _svf_hpf(_white_noise(n, rng), 1100.0, 0.8)
			_add_burst(out, chip, 0.0, 58.0, 0.9, 0.0005)
			_add_burst(out, grit, 0.005, 22.0, 0.8, 0.002)
		"wood":
			_add_modal_partials(out, 270.0 * jit, [1.0, 1.92, 3.1], [0.55, 0.35, 0.16],
				[38.0, 48.0, 75.0], 0.0, 0.2, 1.3)
			var splinter := _svf_bpf(_crackle_noise(n, 0.02, rng), 1500.0 * jit, 1.3)
			_add_burst(out, splinter, 0.002, 26.0, 0.65, 0.001)
		"metal":
			var ric_hz := rng.randf_range(1350.0, 2100.0)
			_add_modal_partials(out, ric_hz, [1.0, 1.62, 2.48, 3.65], [0.42, 0.32, 0.24, 0.14],
				[14.0, 18.0, 26.0, 38.0], 0.0, 0.65, 1.47)
			_add_pitch_sweep(out, ric_hz * 1.35, ric_hz * 0.72, 14.0, 12.0, 0.25, 0.003, 0.20)
			var spark := _svf_hpf(_white_noise(int(SAMPLE_RATE * 0.05), rng), 3200.0, 0.9)
			_add_burst(out, spark, 0.0, 95.0, 0.7, 0.0003)
		"brick":
			_add_pitch_sweep(out, 410.0 * jit, 120.0, 55.0, 52.0, 0.5)
			var ceramic := _svf_bpf(_white_noise(n, rng), 2550.0 * jit, 1.4)
			var crumble := _svf_bpf(_crackle_noise(n, 0.038, rng), 1600.0 * jit, 1.1)
			_add_burst(out, ceramic, 0.0, 62.0, 0.85, 0.0005)
			_add_burst(out, crumble, 0.006, 17.0, 0.85, 0.003)
		"dirt":
			_add_pitch_sweep(out, 165.0 * jit, 48.0, 32.0, 30.0, 0.68)
			var thud := _svf_lpf(_pink_noise(n, rng), 620.0 * jit, 0.75)
			var spray := _svf_bpf(_crackle_noise(n, 0.025, rng), 1150.0, 0.9)
			_add_burst(out, thud, 0.0, 34.0, 0.9, 0.001)
			_add_burst(out, spray, 0.008, 19.0, 0.55, 0.004)
		"flesh_body":
			_add_pitch_sweep(out, 175.0 * jit, 52.0, 38.0, 34.0, 0.85)
			var wet := _svf_bpf(_pink_noise(n, rng), 580.0 * jit, 1.1)
			var slap := _svf_lpf(_white_noise(int(SAMPLE_RATE * 0.06), rng), 1800.0, 0.8)
			_add_burst(out, wet, 0.0, 30.0, 0.75, 0.001)
			_add_burst(out, slap, 0.0, 72.0, 0.6, 0.0005)
		"flesh_head":
			_add_pitch_sweep(out, 210.0 * jit, 58.0, 42.0, 36.0, 0.85)
			_add_modal_partials(out, 980.0 * jit, [1.0, 1.85], [0.35, 0.25], [65.0, 85.0], 0.0, 0.3, 1.4)
			var crunch := _svf_bpf(_crackle_noise(n, 0.04, rng), 2100.0 * jit, 1.2)
			_add_burst(out, crunch, 0.0, 44.0, 0.95, 0.0005)

	return _finalize(out, 1.25, 0.84, 0.0005, 0.02)


# === FOOTSTEPS, LANDING & STANCE ==============================================

func _bake_footsteps() -> Dictionary:
	var out := {}
	for surf in ["concrete", "wood", "metal", "dirt", "crawl", "landing", "stance"]:
		var list: Array[AudioStreamWAV] = []
		for v in 3:
			list.append(_make_footstep(surf, v))
		out[surf] = list
	return out


func _make_footstep(kind: String, v: int) -> AudioStreamWAV:
	var rng := _rng_for("step_" + kind, v)
	var jit := rng.randf_range(0.92, 1.08)
	var dur := 0.22 if kind == "landing" else 0.16
	var n := int(SAMPLE_RATE * dur)
	var out := _buf(dur)

	match kind:
		"concrete":
			_add_pitch_sweep(out, 130.0 * jit, 54.0, 45.0, 42.0, 0.55)
			var scuff := _svf_bpf(_pink_noise(n, rng), 950.0 * jit, 1.0)
			_add_burst(out, scuff, 0.0, 52.0, 0.6, 0.002)
			_add_burst(out, scuff, 0.032, 48.0, 0.45, 0.002)
		"wood":
			_add_modal_partials(out, 165.0 * jit, [1.0, 1.78, 2.8], [0.55, 0.3, 0.15],
				[32.0, 44.0, 62.0], 0.0, 0.1, 1.2)
			var tap := _svf_lpf(_pink_noise(n, rng), 850.0, 0.8)
			_add_burst(out, tap, 0.028, 45.0, 0.38, 0.002)
		"metal":
			_add_modal_partials(out, 420.0 * jit, [1.0, 1.56, 2.34, 3.41], [0.35, 0.28, 0.18, 0.1],
				[26.0, 32.0, 42.0, 58.0], 0.0, 0.25, 1.38)
			_add_pitch_sweep(out, 150.0 * jit, 62.0, 40.0, 38.0, 0.48)
		"dirt":
			_add_pitch_sweep(out, 105.0 * jit, 42.0, 35.0, 36.0, 0.52)
			var grit := _svf_bpf(_crackle_noise(n, 0.032, rng), 1300.0 * jit, 0.95)
			var soft := _svf_lpf(_pink_noise(n, rng), 540.0, 0.8)
			_add_burst(out, soft, 0.0, 36.0, 0.55, 0.003)
			_add_burst(out, grit, 0.012, 28.0, 0.62, 0.004)
		"crawl":
			var cloth := _svf_bpf(_pink_noise(n, rng), 480.0 * jit, 1.0)
			_add_burst(out, cloth, 0.0, 22.0, 0.58, 0.008)
		"landing":
			_add_pitch_sweep(out, 120.0 * jit, 38.0, 26.0, 22.0, 0.95)
			_add_pitch_sweep(out, 110.0 * jit, 40.0, 28.0, 26.0, 0.72, 0.024, 0.14)
			var thump := _svf_lpf(_pink_noise(n, rng), 650.0, 0.75)
			var gear := _svf_bpf(_white_noise(n, rng), 2100.0 * jit, 1.4)
			_add_burst(out, thump, 0.0, 26.0, 0.75, 0.002)
			_add_burst(out, gear, 0.015, 34.0, 0.35, 0.004)
		"stance":
			var rustle := _svf_bpf(_pink_noise(n, rng), 760.0 * jit, 1.15)
			var sling := _svf_bpf(_white_noise(n, rng), 2400.0 * jit, 1.8)
			_add_burst(out, rustle, 0.0, 24.0, 0.52, 0.008)
			_add_burst(out, sling, 0.02, 42.0, 0.22, 0.004)

	return _finalize(out, 1.1, 0.74, 0.002, 0.02)


# === RELOAD STAGES, SWAPS, CLICKS & SHELL CLINKS ==============================

func _bake_reloads() -> Dictionary:
	var out := {}
	var stages := ["start", "mag_out", "mag_in", "bolt", "done", "cancel"]
	for wid in WEAPON_IDS:
		for st in stages:
			var arr: Array[AudioStreamWAV] = []
			for v in 2:
				arr.append(_make_reload_stage(wid, st, v))
			out["%s_%s" % [wid, st]] = arr
	for st in stages:
		out[st] = out["carbine_%s" % st]

	var holster: Array[AudioStreamWAV] = []
	var draw: Array[AudioStreamWAV] = []
	var clicks: Array[AudioStreamWAV] = []
	var shells: Array[AudioStreamWAV] = []
	for v in 2:
		holster.append(_make_swap(true, v))
		draw.append(_make_swap(false, v))
		clicks.append(_make_dry_click(v))
	for v in 3:
		shells.append(_make_shell_clink(v))
	out["swap_holster"] = holster
	out["swap_draw"] = draw
	out["click"] = clicks
	out["shell_clink"] = shells
	return out


func _make_reload_stage(wid: String, stage: String, v: int) -> AudioStreamWAV:
	var rng := _rng_for("rld_%s_%s" % [wid, stage], v)
	var pitch_scale := 1.18 if wid in ["pistol", "smg"] else (0.92 if wid in ["shotgun", "marksman"] else 1.0)
	pitch_scale *= rng.randf_range(0.95, 1.05)
	var dur := 0.22
	var n := int(SAMPLE_RATE * dur)
	var out := _buf(dur)

	match stage:
		"start":
			var cloth := _svf_bpf(_pink_noise(n, rng), 900.0 * pitch_scale, 1.2)
			_add_burst(out, cloth, 0.0, 26.0, 0.45, 0.006)
			_add_modal_partials(out, 2100.0 * pitch_scale, [1.0, 1.65], [0.32, 0.22], [80.0, 110.0], 0.04, 0.2, 1.4)
		"mag_out":
			if wid == "revolver":
				# Swing out cylinder + extractor click.
				_add_modal_partials(out, 2800.0 * pitch_scale, [1.0, 1.45, 2.2], [0.35, 0.25, 0.16], [70.0, 90.0, 110.0], 0.0, 0.3, 1.35)
				_add_modal_partials(out, 2300.0 * pitch_scale, [1.0, 1.7], [0.3, 0.2], [65.0, 90.0], 0.08, 0.2, 1.4)
			elif wid == "shotgun":
				var slide := _svf_bpf(_white_noise(n, rng), 1850.0 * pitch_scale, 1.6)
				_add_burst(out, slide, 0.0, 32.0, 0.5, 0.004)
				_add_modal_partials(out, 1500.0 * pitch_scale, [1.0, 1.5], [0.35, 0.2], [65.0, 85.0], 0.06, 0.3, 1.3)
			else:
				_add_modal_partials(out, 2400.0 * pitch_scale, [1.0, 1.58, 2.35], [0.32, 0.24, 0.14], [90.0, 115.0, 140.0], 0.0, 0.25, 1.4)
				var scrape := _svf_bpf(_white_noise(n, rng), 1700.0 * pitch_scale, 1.5)
				_add_burst(out, scrape, 0.03, 28.0, 0.42, 0.004)
		"mag_in":
			var thud := _svf_lpf(_pink_noise(n, rng), 520.0 * pitch_scale, 0.8)
			_add_burst(out, thud, 0.015, 38.0, 0.65, 0.002)
			_add_modal_partials(out, 1950.0 * pitch_scale, [1.0, 1.52, 2.42], [0.42, 0.3, 0.18], [75.0, 95.0, 120.0], 0.055, 0.4, 1.45)
		"bolt":
			_add_modal_partials(out, 2600.0 * pitch_scale, [1.0, 1.48, 2.3], [0.38, 0.26, 0.16], [85.0, 105.0, 130.0], 0.0, 0.35, 1.4)
			_add_modal_partials(out, 2250.0 * pitch_scale, [1.0, 1.62, 2.55], [0.45, 0.32, 0.2], [70.0, 90.0, 115.0], 0.085, 0.45, 1.5)
		"done":
			_add_modal_partials(out, 2400.0 * pitch_scale, [1.0, 1.54, 2.4], [0.42, 0.3, 0.18], [80.0, 100.0, 130.0], 0.0, 0.35, 1.42)
			_add_pitch_sweep(out, 260.0 * pitch_scale, 110.0, 50.0, 55.0, 0.42, 0.02, 0.06)
			_add_modal_partials(out, 3100.0 * pitch_scale, [1.0, 1.7], [0.32, 0.2], [95.0, 125.0], 0.065, 0.25, 1.38)
		"cancel":
			var rub := _svf_bpf(_pink_noise(n, rng), 680.0 * pitch_scale, 1.1)
			_add_burst(out, rub, 0.0, 32.0, 0.45, 0.005)
			_add_modal_partials(out, 1450.0 * pitch_scale, [1.0, 1.5], [0.2, 0.12], [90.0, 115.0], 0.02, 0.15, 1.3)

	return _finalize(out, 1.15, 0.78, 0.001, 0.02)


func _make_swap(holster: bool, v: int) -> AudioStreamWAV:
	var rng := _rng_for("swap_" + ("h" if holster else "d"), v)
	var jit := rng.randf_range(0.94, 1.06)
	var dur := 0.18
	var n := int(SAMPLE_RATE * dur)
	var out := _buf(dur)
	var sweep := _svf_sweep_bpf(_pink_noise(n, rng), (1100.0 if holster else 550.0) * jit,
		(480.0 if holster else 1400.0) * jit, 1.3)
	_add_burst(out, sweep, 0.0, 22.0, 0.65, 0.006)
	_add_modal_partials(out, (1650.0 if holster else 2550.0) * jit, [1.0, 1.62], [0.22, 0.15],
		[85.0, 115.0], 0.035 if holster else 0.06, 0.2, 1.35)
	return _finalize(out, 1.05, 0.7, 0.002, 0.02)


func _make_dry_click(v: int) -> AudioStreamWAV:
	var rng := _rng_for("dry_click", v)
	var jit := rng.randf_range(0.95, 1.05)
	var dur := 0.055
	var out := _buf(dur)
	_add_modal_partials(out, 3150.0 * jit, [1.0, 1.58, 2.38], [0.45, 0.3, 0.18],
		[150.0, 185.0, 220.0], 0.0, 0.35, 1.44)
	var snap := _svf_hpf(_white_noise(int(SAMPLE_RATE * dur), rng), 2200.0, 0.9)
	_add_burst(out, snap, 0.0, 190.0, 0.45, 0.0003)
	return _finalize(out, 1.15, 0.76, 0.0004, 0.008)


func _make_shell_clink(v: int) -> AudioStreamWAV:
	var rng := _rng_for("shell", v)
	var base := rng.randf_range(4200.0, 5600.0)
	var dur := 0.24
	var out := _buf(dur)
	# Three decaying bounces of a hollow brass casing.
	var times := [0.0, rng.randf_range(0.055, 0.08), rng.randf_range(0.095, 0.13)]
	var amps := [1.0, 0.58, 0.32]
	for idx in 3:
		var a: float = amps[idx]
		_add_modal_partials(out, base * rng.randf_range(0.97, 1.03),
			[1.0, 1.49, 2.18, 2.86],
			[0.35 * a, 0.28 * a, 0.18 * a, 0.1 * a],
			[90.0, 110.0, 140.0, 170.0],
			times[idx], 0.15, 1.32)
	return _finalize(out, 1.0, 0.58, 0.0005, 0.02)


# === THROWABLES, MELEE, HEAL, PICKUP & PLAYER STATE ===========================

func _bake_throwables() -> Dictionary:
	var out := {}
	var keys := [
		"melee_swing", "melee_hit",
		"smoke_throw", "smoke_bounce", "smoke_hiss",
		"frag_throw", "frag_bounce", "frag_explosion",
		"pickup",
		"heal_zip", "heal_bandage", "heal_done",
		"hurt", "down", "revive", "death", "revive_tick", "finish_tick",
	]
	for k in keys:
		var list: Array[AudioStreamWAV] = []
		for v in 2:
			list.append(_make_tactical_event(k, v))
		out[k] = list
	return out


func _make_tactical_event(kind: String, v: int) -> AudioStreamWAV:
	var rng := _rng_for("tac_" + kind, v)
	var jit := rng.randf_range(0.93, 1.07)

	match kind:
		"melee_swing":
			var dur := 0.22
			var n := int(SAMPLE_RATE * dur)
			var whoosh := _svf_sweep_bpf(_pink_noise(n, rng), 420.0 * jit, 1250.0 * jit, 1.4)
			var step := PI / float(n)
			var ang := 0.0
			for i in n:
				var e := sin(ang)
				whoosh[i] *= e * e * 1.2
				ang += step
			return _finalize(whoosh, 1.1, 0.78, 0.004, 0.02)
		"melee_hit":
			var dur := 0.22
			var n := int(SAMPLE_RATE * dur)
			var out := _buf(dur)
			_add_pitch_sweep(out, 190.0 * jit, 46.0, 32.0, 26.0, 1.0)
			var crunch := _svf_bpf(_crackle_noise(n, 0.035, rng), 1350.0 * jit, 1.1)
			_add_burst(out, crunch, 0.0, 36.0, 0.85, 0.001)
			return _finalize(out, 1.4, 0.88, 0.001, 0.02)
		"smoke_throw", "frag_throw":
			var dur := 0.2
			var n := int(SAMPLE_RATE * dur)
			var out := _buf(dur)
			var whoosh := _svf_sweep_bpf(_pink_noise(n, rng), 600.0 * jit, 1500.0 * jit, 1.3)
			_add_burst(out, whoosh, 0.0, 18.0, 0.7, 0.005)
			var pin_hz := 3400.0 if kind == "smoke_throw" else 4200.0
			_add_modal_partials(out, pin_hz * jit, [1.0, 1.72], [0.26, 0.16], [55.0, 75.0], 0.04, 0.2, 1.35)
			return _finalize(out, 1.05, 0.72, 0.002, 0.02)
		"smoke_bounce", "frag_bounce":
			var dur := 0.18
			var out := _buf(dur)
			var base := 920.0 if kind == "smoke_bounce" else 1350.0
			_add_modal_partials(out, base * jit, [1.0, 1.65, 2.45], [0.4, 0.28, 0.16], [38.0, 48.0, 68.0], 0.0, 0.3, 1.4)
			_add_pitch_sweep(out, 240.0 * jit, 80.0, 40.0, 42.0, 0.45)
			return _finalize(out, 1.15, 0.75, 0.001, 0.02)
		"smoke_hiss":
			var dur := 0.75
			var n := int(SAMPLE_RATE * dur)
			var out := _buf(dur)
			_add_modal_partials(out, 2100.0 * jit, [1.0, 1.8], [0.3, 0.2], [75.0, 95.0], 0.0, 0.25, 1.4)
			var hiss := _svf_bpf(_white_noise(n, rng), 3200.0 * jit, 0.9)
			_add_burst(out, hiss, 0.0, 2.0, 0.72, 0.03)
			return _finalize(out, 1.05, 0.72, 0.002, 0.06)
		"frag_explosion":
			var dur := 0.85
			var n := int(SAMPLE_RATE * dur)
			var out := _buf(dur)
			# Deep sub shockwave + sharp supersonic crack + rolling debris.
			_add_pitch_sweep(out, 115.0 * jit, 28.0, 12.0, 5.2, 1.45)
			var blast := _svf_sweep_lpf(_hybrid_noise(n, 0.5, rng), 7800.0, 180.0, 9.0, 0.78)
			_add_burst(out, blast, 0.0, 5.8, 1.35, 0.0005)
			var crack := _svf_hpf(_white_noise(int(SAMPLE_RATE * 0.08), rng), 1800.0, 0.8)
			_add_burst(out, crack, 0.0, 60.0, 0.9, 0.0004)
			var debris := _svf_bpf(_crackle_noise(n, 0.022, rng), 1350.0 * jit, 0.95)
			_add_burst(out, debris, 0.07, 3.2, 0.75, 0.02)
			_apply_early_reflections(out, [22.0, 55.0, 115.0], [0.35, 0.24, 0.14])
			return _finalize(out, 1.7, 0.94, 0.0005, 0.07)
		"pickup":
			var dur := 0.12
			var out := _buf(dur)
			_add_modal_partials(out, 2350.0 * jit, [1.0, 1.54], [0.35, 0.22], [95.0, 125.0], 0.0, 0.2, 1.35)
			_add_modal_partials(out, 3150.0 * jit, [1.0, 1.6], [0.28, 0.18], [110.0, 140.0], 0.038, 0.2, 1.4)
			return _finalize(out, 1.05, 0.72, 0.001, 0.015)
		"heal_zip":
			var dur := 0.24
			var n := int(SAMPLE_RATE * dur)
			var out := _buf(dur)
			var zip := _svf_sweep_bpf(_crackle_noise(n, 0.18, rng), 1800.0 * jit, 4200.0 * jit, 1.8)
			_add_burst(out, zip, 0.0, 9.0, 0.85, 0.005)
			return _finalize(out, 1.05, 0.7, 0.003, 0.02)
		"heal_bandage":
			var dur := 0.28
			var n := int(SAMPLE_RATE * dur)
			var out := _buf(dur)
			var cloth := _svf_bpf(_pink_noise(n, rng), 1050.0 * jit, 1.15)
			_add_burst(out, cloth, 0.0, 14.0, 0.7, 0.01)
			_add_burst(out, cloth, 0.09, 16.0, 0.55, 0.01)
			return _finalize(out, 1.0, 0.65, 0.005, 0.025)
		"heal_done":
			var dur := 0.22
			var out := _buf(dur)
			_add_modal_partials(out, 2200.0 * jit, [1.0, 1.52], [0.3, 0.18], [80.0, 105.0], 0.0, 0.2, 1.3)
			_add_pitch_sweep(out, 520.0 * jit, 780.0 * jit, 18.0, 18.0, 0.28, 0.03, 0.16)
			return _finalize(out, 1.0, 0.68, 0.002, 0.02)
		"hurt":
			var dur := 0.22
			var n := int(SAMPLE_RATE * dur)
			var out := _buf(dur)
			_add_pitch_sweep(out, 165.0 * jit, 52.0, 35.0, 28.0, 0.8)
			var gasp := _svf_bpf(_pink_noise(n, rng), 820.0 * jit, 1.5)
			_add_burst(out, gasp, 0.015, 16.0, 0.5, 0.006)
			return _finalize(out, 1.2, 0.78, 0.002, 0.02)
		"down":
			var dur := 0.42
			var n := int(SAMPLE_RATE * dur)
			var out := _buf(dur)
			_add_pitch_sweep(out, 130.0 * jit, 38.0, 18.0, 12.0, 1.0)
			var fall := _svf_lpf(_pink_noise(n, rng), 520.0, 0.8)
			_add_burst(out, fall, 0.02, 11.0, 0.8, 0.008)
			return _finalize(out, 1.3, 0.85, 0.002, 0.04)
		"revive":
			var dur := 0.30
			var n := int(SAMPLE_RATE * dur)
			var out := _buf(dur)
			var pat := _svf_lpf(_pink_noise(n, rng), 750.0, 0.8)
			_add_burst(out, pat, 0.0, 26.0, 0.6, 0.004)
			_add_pitch_sweep(out, 320.0 * jit, 540.0 * jit, 14.0, 14.0, 0.32, 0.04, 0.22)
			return _finalize(out, 1.0, 0.72, 0.003, 0.03)
		"death":
			var dur := 0.48
			var n := int(SAMPLE_RATE * dur)
			var out := _buf(dur)
			_add_pitch_sweep(out, 110.0 * jit, 32.0, 12.0, 8.0, 1.1)
			var thud := _svf_lpf(_pink_noise(n, rng), 380.0, 0.75)
			_add_burst(out, thud, 0.0, 9.0, 0.75, 0.006)
			return _finalize(out, 1.35, 0.84, 0.003, 0.05)
		"revive_tick", "finish_tick":
			var dur := 0.08
			var out := _buf(dur)
			var f := 1750.0 if kind == "revive_tick" else 1150.0
			_add_modal_partials(out, f * jit, [1.0, 1.6], [0.28, 0.16], [95.0, 130.0], 0.0, 0.2, 1.35)
			return _finalize(out, 1.0, 0.58, 0.001, 0.01)

	return _finalize(_buf(0.1), 1.0, 0.5, 0.001, 0.01)


# === HITMARKERS ===============================================================

func _bake_hitmarkers() -> Dictionary:
	var body: Array[AudioStreamWAV] = []
	var head: Array[AudioStreamWAV] = []
	var kill: Array[AudioStreamWAV] = []
	for v in 3:
		body.append(_make_hitmarker("body", v))
		head.append(_make_hitmarker("head", v))
		kill.append(_make_hitmarker("kill", v))
	return {"body": body, "head": head, "kill": kill}


func _make_hitmarker(kind: String, v: int) -> AudioStreamWAV:
	var rng := _rng_for("hm_" + kind, v)
	var jit := rng.randf_range(0.96, 1.04)
	match kind:
		"body":
			var dur := 0.045
			var n := int(SAMPLE_RATE * dur)
			var out := _buf(dur)
			var click := _svf_bpf(_white_noise(n, rng), 1950.0 * jit, 1.6)
			_add_burst(out, click, 0.0, 115.0, 0.9, 0.0004)
			_add_pitch_sweep(out, 460.0 * jit, 180.0, 120.0, 110.0, 0.45, 0.0, 0.03)
			return _finalize(out, 1.2, 0.72, 0.0003, 0.008)
		"head":
			var dur := 0.09
			var n := int(SAMPLE_RATE * dur)
			var out := _buf(dur)
			_add_modal_partials(out, 2850.0 * jit, [1.0, 1.52, 2.28], [0.42, 0.34, 0.18],
				[62.0, 75.0, 95.0], 0.0, 0.3, 1.41)
			var snap := _svf_hpf(_white_noise(n, rng), 2400.0, 0.9)
			_add_burst(out, snap, 0.0, 100.0, 0.5, 0.0004)
			return _finalize(out, 1.2, 0.82, 0.0003, 0.012)
		"kill":
			var dur := 0.16
			var n := int(SAMPLE_RATE * dur)
			var out := _buf(dur)
			_add_pitch_sweep(out, 145.0 * jit, 46.0, 34.0, 24.0, 1.0)
			var tick := _svf_bpf(_white_noise(n, rng), 2400.0 * jit, 1.5)
			_add_burst(out, tick, 0.0, 85.0, 0.65, 0.0004)
			return _finalize(out, 1.35, 0.86, 0.0004, 0.02)
	return _finalize(_buf(0.05), 1.0, 0.5, 0.001, 0.01)


# === UI & MATCH CUES ==========================================================

func _bake_ui_and_match() -> Dictionary:
	var out := {}
	var ui_keys := ["focus", "click", "back", "error", "host_found", "menu_open", "menu_close"]
	for k in ui_keys:
		var list: Array[AudioStreamWAV] = []
		for v in 2:
			list.append(_make_ui_cue(k, v))
		out[k] = list
	var match_keys := [
		"countdown_tick", "fight_horn",
		"round_win", "round_loss", "round_draw",
		"match_win", "match_loss",
		"ping", "feed_alert",
	]
	for k in match_keys:
		out[k] = [_make_match_cue(k, 0)]
	return out


func _make_ui_cue(kind: String, v: int) -> AudioStreamWAV:
	var rng := _rng_for("ui_" + kind, v)
	var jit := rng.randf_range(0.97, 1.03)
	match kind:
		"focus":
			var out := _buf(0.03)
			_add_pitch_sweep(out, 980.0 * jit, 640.0, 140.0, 140.0, 0.35)
			return _finalize(out, 1.0, 0.38, 0.001, 0.006)
		"click":
			var out := _buf(0.045)
			_add_modal_partials(out, 1650.0 * jit, [1.0, 1.62], [0.35, 0.22], [120.0, 155.0], 0.0, 0.2, 1.35)
			_add_pitch_sweep(out, 520.0 * jit, 220.0, 110.0, 110.0, 0.4)
			return _finalize(out, 1.1, 0.58, 0.0005, 0.008)
		"back":
			var out := _buf(0.07)
			_add_pitch_sweep(out, 520.0 * jit, 260.0, 75.0, 70.0, 0.45)
			return _finalize(out, 1.0, 0.52, 0.001, 0.012)
		"error":
			var out := _buf(0.16)
			_add_pitch_sweep(out, 185.0 * jit, 155.0, 22.0, 28.0, 0.55, 0.0, 0.065)
			_add_pitch_sweep(out, 160.0 * jit, 130.0, 22.0, 26.0, 0.55, 0.075, 0.07)
			return _finalize(out, 1.2, 0.6, 0.002, 0.015)
		"host_found":
			var out := _buf(0.18)
			_add_pitch_sweep(out, 660.0 * jit, 665.0, 5.0, 32.0, 0.36, 0.0, 0.07)
			_add_pitch_sweep(out, 990.0 * jit, 995.0, 5.0, 26.0, 0.4, 0.065, 0.09)
			return _finalize(out, 1.0, 0.55, 0.003, 0.02)
		"menu_open":
			var dur := 0.14
			var n := int(SAMPLE_RATE * dur)
			var out := _buf(dur)
			var air := _svf_sweep_bpf(_pink_noise(n, rng), 340.0, 1100.0, 1.2)
			_add_burst(out, air, 0.0, 22.0, 0.42, 0.006)
			_add_pitch_sweep(out, 360.0 * jit, 580.0 * jit, 25.0, 30.0, 0.3, 0.01, 0.1)
			return _finalize(out, 1.0, 0.52, 0.003, 0.02)
		"menu_close":
			var dur := 0.12
			var n := int(SAMPLE_RATE * dur)
			var out := _buf(dur)
			var air := _svf_sweep_bpf(_pink_noise(n, rng), 900.0, 280.0, 1.2)
			_add_burst(out, air, 0.0, 28.0, 0.42, 0.004)
			_add_pitch_sweep(out, 480.0 * jit, 240.0 * jit, 30.0, 35.0, 0.3, 0.0, 0.09)
			return _finalize(out, 1.0, 0.52, 0.002, 0.02)
	return _finalize(_buf(0.05), 1.0, 0.4, 0.001, 0.01)


func _make_match_cue(kind: String, v: int) -> AudioStreamWAV:
	var rng := _rng_for("match_" + kind, v)
	var jit := rng.randf_range(0.985, 1.015)
	match kind:
		"countdown_tick":
			var out := _buf(0.11)
			_add_pitch_sweep(out, 880.0 * jit, 860.0, 10.0, 42.0, 0.45)
			_add_modal_partials(out, 1760.0 * jit, [1.0, 1.5], [0.18, 0.08], [65.0, 90.0], 0.0, 0.1, 1.2)
			return _finalize(out, 1.0, 0.62, 0.002, 0.015)
		"fight_horn":
			var dur := 0.72
			var n := int(SAMPLE_RATE * dur)
			var out := _buf(dur)
			# Gritty industrial low horn + sub impact.
			_add_pitch_sweep(out, 110.0 * jit, 98.0 * jit, 4.0, 3.8, 0.55)
			_add_modal_partials(out, 146.8 * jit, [1.0, 1.5, 2.0, 2.98], [0.42, 0.3, 0.22, 0.14],
				[3.6, 4.2, 5.0, 6.5], 0.0, 0.45, 1.0)
			var air := _svf_bpf(_pink_noise(n, rng), 520.0, 1.3)
			_add_burst(out, air, 0.0, 4.5, 0.45, 0.02)
			return _finalize(out, 1.35, 0.82, 0.01, 0.08)
		"round_win":
			var out := _buf(0.55)
			_add_pitch_sweep(out, 220.0 * jit, 220.0, 1.0, 5.5, 0.38, 0.0, 0.25)
			_add_pitch_sweep(out, 277.18 * jit, 277.18, 1.0, 5.0, 0.36, 0.11, 0.38)
			_add_pitch_sweep(out, 329.63 * jit, 329.63, 1.0, 4.5, 0.42, 0.22, 0.33)
			return _finalize(out, 1.05, 0.7, 0.006, 0.06)
		"round_loss":
			var out := _buf(0.6)
			_add_pitch_sweep(out, 196.0 * jit, 185.0, 3.0, 5.0, 0.42, 0.0, 0.28)
			_add_pitch_sweep(out, 146.8 * jit, 138.0, 2.5, 4.0, 0.48, 0.18, 0.4)
			return _finalize(out, 1.1, 0.7, 0.008, 0.07)
		"round_draw":
			var out := _buf(0.4)
			_add_pitch_sweep(out, 220.0 * jit, 220.0, 1.0, 7.0, 0.36, 0.0, 0.15)
			_add_pitch_sweep(out, 220.0 * jit, 220.0, 1.0, 6.0, 0.36, 0.18, 0.2)
			return _finalize(out, 1.0, 0.64, 0.006, 0.04)
		"match_win":
			var out := _buf(0.85)
			var notes := [220.0, 277.18, 329.63, 440.0]
			var starts := [0.0, 0.12, 0.24, 0.38]
			for idx in notes.size():
				_add_modal_partials(out, notes[idx] * jit, [1.0, 1.5, 2.0], [0.36, 0.22, 0.12],
					[4.5, 6.0, 8.0], starts[idx], 0.15, 1.0)
			return _finalize(out, 1.1, 0.78, 0.008, 0.09)
		"match_loss":
			var out := _buf(0.85)
			var notes := [196.0, 174.61, 146.83, 110.0]
			var starts := [0.0, 0.15, 0.32, 0.48]
			for idx in notes.size():
				_add_modal_partials(out, notes[idx] * jit, [1.0, 1.5], [0.38, 0.2],
					[4.2, 5.5], starts[idx], 0.2, 1.0)
			return _finalize(out, 1.15, 0.76, 0.01, 0.1)
		"ping":
			var out := _buf(0.14)
			_add_pitch_sweep(out, 1320.0 * jit, 1760.0 * jit, 32.0, 28.0, 0.4)
			return _finalize(out, 1.0, 0.62, 0.002, 0.02)
		"feed_alert":
			var out := _buf(0.06)
			_add_pitch_sweep(out, 740.0 * jit, 560.0, 65.0, 65.0, 0.32)
			return _finalize(out, 1.0, 0.48, 0.002, 0.01)
	return _finalize(_buf(0.1), 1.0, 0.5, 0.002, 0.01)


# === AMBIENCE LOOPS ===========================================================

func _bake_ambience() -> Dictionary:
	return {
		"outdoor": [_make_amb_outdoor(0)],
		"indoor": [_make_amb_indoor(0)],
	}


func _make_amb_outdoor(v: int) -> AudioStreamWAV:
	var rng := _rng_for("amb_out", v)
	var loop_dur := 1.9
	var xfade_dur := 0.25
	var loop_n := int(SAMPLE_RATE * loop_dur)
	var xfade_n := int(SAMPLE_RATE * xfade_dur)
	var total_n := loop_n + xfade_n

	var wind := _svf_lpf(_pink_noise(total_n, rng), 420.0, 0.85)
	var gust := _svf_bpf(_pink_noise(total_n, rng), 210.0, 1.4)
	var phase_step := TAU * 2.0 / float(loop_n)
	var phase := 0.0
	for i in total_n:
		var sway := 0.72 + 0.28 * sin(phase)
		wind[i] = wind[i] * sway * 0.65 + gust[i] * (0.45 + 0.35 * cos(phase * 2.0))
		phase += phase_step
	return _finalize_loop(wind, loop_n, xfade_n, 1.0, 0.42)


func _make_amb_indoor(v: int) -> AudioStreamWAV:
	var rng := _rng_for("amb_in", v)
	var loop_dur := 1.8
	var xfade_dur := 0.25
	var loop_n := int(SAMPLE_RATE * loop_dur)
	var xfade_n := int(SAMPLE_RATE * xfade_dur)
	var total_n := loop_n + xfade_n

	var room := _svf_lpf(_pink_noise(total_n, rng), 185.0, 0.75)
	var draft := _svf_bpf(_pink_noise(total_n, rng), 320.0, 1.5)
	for i in total_n:
		room[i] = room[i] * 0.75 + draft[i] * 0.25
	return _finalize_loop(room, loop_n, xfade_n, 1.0, 0.38)


# === PHYSIOLOGY LOOPS =========================================================

func _bake_physiology() -> Dictionary:
	var tired: Array[AudioStreamWAV] = []
	var panic: Array[AudioStreamWAV] = []
	var hb: Array[AudioStreamWAV] = []
	for v in 2:
		tired.append(_make_breath(false, v))
		panic.append(_make_breath(true, v))
		hb.append(_make_heartbeat(v))
	return {
		"breath_tired": tired,
		"breath_panic": panic,
		"heartbeat": hb,
		"tinnitus": [_make_tinnitus(0)],
	}


func _make_breath(is_panic: bool, v: int) -> AudioStreamWAV:
	var rng := _rng_for("breath_" + ("p" if is_panic else "t"), v)
	var loop_dur := 1.2 if is_panic else 1.45
	var xfade_dur := 0.10
	var loop_n := int(SAMPLE_RATE * loop_dur)
	var xfade_n := int(SAMPLE_RATE * xfade_dur)
	var total_n := loop_n + xfade_n

	var air_in := _svf_bpf(_pink_noise(total_n, rng), 680.0 if is_panic else 520.0, 1.45)
	var air_ex := _svf_bpf(_pink_noise(total_n, rng), 430.0 if is_panic else 340.0, 1.35)
	var inv_loop := 1.0 / float(loop_n)
	var g_in := 0.9 if is_panic else 0.7
	var g_ex := 1.05 if is_panic else 0.8
	var pi_over_42 := PI / 0.42
	var pi_over_48 := PI / 0.48
	var u := 0.0
	for i in total_n:
		var s := 0.0
		if u < 0.42:
			s = air_in[i] * sin(u * pi_over_42) * g_in
		elif u >= 0.46 and u <= 0.94:
			s = air_ex[i] * sin((u - 0.46) * pi_over_48) * g_ex
		air_in[i] = s
		u += inv_loop
		if u >= 1.0:
			u -= 1.0
	return _finalize_loop(air_in, loop_n, xfade_n, 1.05, 0.56)


func _make_heartbeat(v: int) -> AudioStreamWAV:
	var rng := _rng_for("hb", v)
	var jit := rng.randf_range(0.96, 1.04)
	var loop_dur := 0.95
	var loop_n := int(SAMPLE_RATE * loop_dur)
	var out := _buf(loop_dur)
	# Lub-dub dual low thump.
	_add_pitch_sweep(out, 62.0 * jit, 34.0, 24.0, 18.0, 0.95, 0.04, 0.16)
	_add_pitch_sweep(out, 54.0 * jit, 30.0, 26.0, 20.0, 0.74, 0.25, 0.15)
	var w := _finalize(out, 1.15, 0.76, 0.005, 0.04)
	w.loop_mode = AudioStreamWAV.LOOP_FORWARD
	w.loop_begin = 0
	w.loop_end = loop_n
	return w


func _make_tinnitus(_v: int) -> AudioStreamWAV:
	var dur := 1.0
	var n := int(SAMPLE_RATE * dur)
	var out := _buf(dur)
	# Integer cycles per 1.0 s for mathematically exact zero-phase loop.
	var step1 := TAU * 4180.0 / float(SAMPLE_RATE)
	var step2 := TAU * 5260.0 / float(SAMPLE_RATE)
	var stepm := TAU * 3.0 / float(SAMPLE_RATE)
	var p1 := 0.0
	var p2 := 0.0
	var pm := 0.0
	for i in n:
		var mod := 0.9 + 0.1 * sin(pm)
		out[i] = (sin(p1) * 0.65 + sin(p2) * 0.35) * mod * 0.32
		p1 += step1
		p2 += step2
		pm += stepm
	var w := _finalize(out, 1.0, 0.34, 0.0, 0.0)
	w.loop_mode = AudioStreamWAV.LOOP_FORWARD
	w.loop_begin = 0
	w.loop_end = n
	return w


# === DSP ENGINE & FILTERS =====================================================

func _buf(seconds: float) -> PackedFloat32Array:
	var arr := PackedFloat32Array()
	arr.resize(maxi(1, int(round(seconds * float(SAMPLE_RATE)))))
	return arr


func _white_noise(n: int, rng: RandomNumberGenerator) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(n)
	var s: int = int(rng.randi()) & 0xffffffff
	for i in n:
		s = (s * 1664525 + 1013904223) & 0xffffffff
		out[i] = float((s >> 8) & 0xffffff) * _INV_24BIT - 1.0
	return out


func _pink_noise(n: int, rng: RandomNumberGenerator) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(n)
	var s: int = int(rng.randi()) & 0xffffffff
	# Paul Kellet 3-pole economy pink noise filter (+/-0.5 dB across audio band).
	var b0 := 0.0
	var b1 := 0.0
	var b2 := 0.0
	for i in n:
		s = (s * 1664525 + 1013904223) & 0xffffffff
		var w := float((s >> 8) & 0xffffff) * _INV_24BIT - 1.0
		b0 = 0.99765 * b0 + w * 0.0990460
		b1 = 0.96300 * b1 + w * 0.2965164
		b2 = 0.57000 * b2 + w * 1.0526913
		var p := (b0 + b1 + b2 + w * 0.1848) * 0.2
		out[i] = 1.0 if p > 1.0 else (-1.0 if p < -1.0 else p)
	return out


func _hybrid_noise(n: int, pink_mix: float, rng: RandomNumberGenerator) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(n)
	var s1: int = int(rng.randi()) & 0xffffffff
	var s2: int = int(rng.randi()) & 0xffffffff
	var pm := pink_mix * 0.2
	var wm := 1.0 - pink_mix
	var b0 := 0.0
	var b1 := 0.0
	var b2 := 0.0
	for i in n:
		s1 = (s1 * 1664525 + 1013904223) & 0xffffffff
		var w1 := float((s1 >> 8) & 0xffffff) * _INV_24BIT - 1.0
		b0 = 0.99765 * b0 + w1 * 0.0990460
		b1 = 0.96300 * b1 + w1 * 0.2965164
		b2 = 0.57000 * b2 + w1 * 1.0526913
		var p := (b0 + b1 + b2 + w1 * 0.1848) * pm
		s2 = (s2 * 1664525 + 1013904223) & 0xffffffff
		var w2 := float((s2 >> 8) & 0xffffff) * _INV_24BIT - 1.0
		var v := p + w2 * wm
		out[i] = 1.0 if v > 1.0 else (-1.0 if v < -1.0 else v)
	return out


func _crackle_noise(n: int, density: float, rng: RandomNumberGenerator) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(n)
	var s: int = int(rng.randi()) & 0xffffffff
	var thresh := int(density * 16777216.0)
	var hold := 0.0
	for i in n:
		s = (s * 1664525 + 1013904223) & 0xffffffff
		if ((s >> 8) & 0xffffff) < thresh:
			s = (s * 1664525 + 1013904223) & 0xffffffff
			hold += float((s >> 8) & 0xffffff) * _INV_24BIT - 1.0
		out[i] = 1.0 if hold > 1.0 else (-1.0 if hold < -1.0 else hold)
		hold *= 0.88
	return out


func _svf_lpf(src: PackedFloat32Array, cutoff_hz: float, q: float = 0.707) -> PackedFloat32Array:
	var n := src.size()
	var g := tan(PI * clampf(cutoff_hz, 20.0, float(SAMPLE_RATE) * 0.42) / float(SAMPLE_RATE))
	var k := 1.0 / clampf(q, 0.5, 8.0)
	var a1 := 1.0 / (1.0 + g * (g + k))
	var a2 := g * a1
	var a3 := g * a2
	var ic1 := 0.0
	var ic2 := 0.0
	for i in n:
		var v3 := src[i] - ic2
		var v1 := a1 * ic1 + a2 * v3
		var v2 := ic2 + a2 * ic1 + a3 * v3
		ic1 = 2.0 * v1 - ic1
		ic2 = 2.0 * v2 - ic2
		src[i] = v2
	return src


func _svf_hpf(src: PackedFloat32Array, cutoff_hz: float, q: float = 0.707) -> PackedFloat32Array:
	var n := src.size()
	var g := tan(PI * clampf(cutoff_hz, 20.0, float(SAMPLE_RATE) * 0.42) / float(SAMPLE_RATE))
	var k := 1.0 / clampf(q, 0.5, 8.0)
	var a1 := 1.0 / (1.0 + g * (g + k))
	var a2 := g * a1
	var a3 := g * a2
	var ic1 := 0.0
	var ic2 := 0.0
	for i in n:
		var x := src[i]
		var v3 := x - ic2
		var v1 := a1 * ic1 + a2 * v3
		var v2 := ic2 + a2 * ic1 + a3 * v3
		ic1 = 2.0 * v1 - ic1
		ic2 = 2.0 * v2 - ic2
		src[i] = x - k * v1 - v2
	return src


func _svf_bpf(src: PackedFloat32Array, center_hz: float, q: float = 1.2) -> PackedFloat32Array:
	var n := src.size()
	var g := tan(PI * clampf(center_hz, 20.0, float(SAMPLE_RATE) * 0.42) / float(SAMPLE_RATE))
	var k := 1.0 / clampf(q, 0.5, 8.0)
	var a1 := 1.0 / (1.0 + g * (g + k))
	var a2 := g * a1
	var a3 := g * a2
	var ic1 := 0.0
	var ic2 := 0.0
	for i in n:
		var v3 := src[i] - ic2
		var v1 := a1 * ic1 + a2 * v3
		var v2 := ic2 + a2 * ic1 + a3 * v3
		ic1 = 2.0 * v1 - ic1
		ic2 = 2.0 * v2 - ic2
		src[i] = v1
	return src


func _svf_sweep_lpf(src: PackedFloat32Array, hz_start: float, hz_end: float, rate: float, q: float = 0.75) -> PackedFloat32Array:
	var n := src.size()
	var k := 1.0 / clampf(q, 0.5, 8.0)
	var ic1 := 0.0
	var ic2 := 0.0
	var a1 := 0.0
	var a2 := 0.0
	var a3 := 0.0
	var hz_span := hz_start - hz_end
	var step_mul := exp(-rate * 32.0 / float(SAMPLE_RATE))
	var hz_env := 1.0
	for i in n:
		if (i & 31) == 0:
			var hz := clampf(hz_end + hz_span * hz_env, 20.0, _MAX_SVF_HZ)
			var g := tan(_PI_OVER_SR * hz)
			a1 = 1.0 / (1.0 + g * (g + k))
			a2 = g * a1
			a3 = g * a2
			hz_env *= step_mul
		var v3 := src[i] - ic2
		var v1 := a1 * ic1 + a2 * v3
		var v2 := ic2 + a2 * ic1 + a3 * v3
		ic1 = 2.0 * v1 - ic1
		ic2 = 2.0 * v2 - ic2
		src[i] = v2
	return src


func _svf_sweep_bpf(src: PackedFloat32Array, hz_start: float, hz_end: float, q: float = 1.4) -> PackedFloat32Array:
	var n := src.size()
	var k := 1.0 / clampf(q, 0.5, 8.0)
	var ic1 := 0.0
	var ic2 := 0.0
	var a1 := 0.0
	var a2 := 0.0
	var a3 := 0.0
	var inv_n := 1.0 / maxf(float(n - 1), 1.0)
	var hz_span := hz_end - hz_start
	for i in n:
		if (i & 31) == 0:
			var hz := clampf(hz_start + hz_span * (float(i) * inv_n), 20.0, _MAX_SVF_HZ)
			var g := tan(_PI_OVER_SR * hz)
			a1 = 1.0 / (1.0 + g * (g + k))
			a2 = g * a1
			a3 = g * a2
		var v3 := src[i] - ic2
		var v1 := a1 * ic1 + a2 * v3
		var v2 := ic2 + a2 * ic1 + a3 * v3
		ic1 = 2.0 * v1 - ic1
		ic2 = 2.0 * v2 - ic2
		src[i] = v1
	return src


func _add_pitch_sweep(dst: PackedFloat32Array, f_start: float, f_end: float, f_rate: float,
		amp_rate: float, amp: float, start_s: float = 0.0, dur_s: float = -1.0) -> void:
	var start_i := maxi(0, int(start_s * float(SAMPLE_RATE)))
	var end_i := dst.size() if dur_s < 0.0 else mini(dst.size(), start_i + int(dur_s * float(SAMPLE_RATE)))
	if start_i >= end_i:
		return
	var dt := 1.0 / float(SAMPLE_RATE)
	var tau_dt := TAU * dt
	var f_span := f_start - f_end
	var f_mul := exp(-f_rate * dt)
	var a_mul := exp(-amp_rate * dt)
	var atk_i := maxi(1, int(0.0015 * float(SAMPLE_RATE)))
	var inv_atk := 1.0 / float(atk_i)
	var cutoff := absf(amp) * 0.0003
	var phase := 0.0
	var f_env := 1.0
	var a_env := amp
	var ramp_end := mini(end_i, start_i + atk_i)
	for i in range(start_i, ramp_end):
		phase += tau_dt * (f_end + f_span * f_env)
		dst[i] += sin(phase) * a_env * (float(i - start_i) * inv_atk)
		f_env *= f_mul
		a_env *= a_mul
	for i in range(ramp_end, end_i):
		if a_env < cutoff:
			break
		phase += tau_dt * (f_end + f_span * f_env)
		dst[i] += sin(phase) * a_env
		f_env *= f_mul
		a_env *= a_mul


func _add_modal_partials(dst: PackedFloat32Array, base_hz: float, ratios: Array, amps: Array,
		decays: Array, start_s: float = 0.0, fm_depth: float = 0.0, fm_ratio: float = 1.41) -> void:
	var start_i := maxi(0, int(start_s * float(SAMPLE_RATE)))
	var n := dst.size()
	if start_i >= n:
		return
	var dt := 1.0 / float(SAMPLE_RATE)
	var tau_dt := TAU * dt
	var atk_i := maxi(1, int(0.0008 * float(SAMPLE_RATE)))
	var inv_atk := 1.0 / float(atk_i)
	var fm_step := tau_dt * (base_hz * fm_ratio)
	var use_fm := fm_depth > 0.0
	var ramp_end := mini(n, start_i + atk_i)
	for p in ratios.size():
		var freq := base_hz * float(ratios[p])
		if freq >= float(SAMPLE_RATE) * 0.45:
			continue
		var a := float(amps[p])
		var d := float(decays[p])
		var w_step := tau_dt * freq
		var d_mul := exp(-d * dt)
		var cutoff := a * 0.0005
		var ph := 0.0
		var env := a
		if use_fm:
			var fm_mul := exp(-d * 2.2 * dt)
			var fm_env := fm_depth
			var fm_ph := 0.0
			for i in range(start_i, ramp_end):
				dst[i] += sin(ph + fm_env * sin(fm_ph)) * env * (float(i - start_i) * inv_atk)
				ph += w_step
				fm_ph += fm_step
				env *= d_mul
				fm_env *= fm_mul
			for i in range(ramp_end, n):
				if env < cutoff:
					break
				dst[i] += sin(ph + fm_env * sin(fm_ph)) * env
				ph += w_step
				fm_ph += fm_step
				env *= d_mul
				fm_env *= fm_mul
		else:
			for i in range(start_i, ramp_end):
				dst[i] += sin(ph) * env * (float(i - start_i) * inv_atk)
				ph += w_step
				env *= d_mul
			for i in range(ramp_end, n):
				if env < cutoff:
					break
				dst[i] += sin(ph) * env
				ph += w_step
				env *= d_mul


func _add_burst(dst: PackedFloat32Array, src: PackedFloat32Array, start_s: float, decay_rate: float,
		amp: float, attack_s: float = 0.001) -> void:
	var start_i := maxi(0, int(start_s * float(SAMPLE_RATE)))
	var limit := mini(dst.size(), start_i + src.size())
	if start_i >= limit:
		return
	var dt := 1.0 / float(SAMPLE_RATE)
	var d_mul := exp(-decay_rate * dt)
	var atk_i := maxi(1, int(attack_s * float(SAMPLE_RATE)))
	var inv_atk := 1.0 / float(atk_i)
	var cutoff := amp * 0.0003
	var env := amp
	var ramp_end := mini(limit, start_i + atk_i)
	for i in range(start_i, ramp_end):
		var idx := i - start_i
		dst[i] += src[idx] * env * (float(idx) * inv_atk)
		env *= d_mul
	for i in range(ramp_end, limit):
		if env < cutoff:
			break
		dst[i] += src[i - start_i] * env
		env *= d_mul


func _apply_early_reflections(buf: PackedFloat32Array, taps_ms: Array, gains: Array) -> void:
	var orig := buf.duplicate()
	var n := buf.size()
	for k in taps_ms.size():
		var delay_i := int(float(taps_ms[k]) * 0.001 * float(SAMPLE_RATE))
		var g := float(gains[k])
		for i in range(delay_i, n):
			buf[i] += orig[i - delay_i] * g


# === PCM FINALIZATION =========================================================

func _finalize(buf: PackedFloat32Array, drive: float, norm_peak: float,
		fade_in_s: float, fade_out_s: float) -> AudioStreamWAV:
	var n := buf.size()
	var prev_x := 0.0
	var prev_y := 0.0
	var peak := 0.0001
	var fi := mini(n, int(fade_in_s * float(SAMPLE_RATE)))
	var fo := mini(n, int(fade_out_s * float(SAMPLE_RATE)))

	# Pass 1: Pade tanh soft-clipper + 1-pole DC blocker (~25 Hz HPF) in-place.
	for i in n:
		var d := buf[i] * drive
		var x: float
		if d > 3.0:
			x = 1.0
		elif d < -3.0:
			x = -1.0
		else:
			var d2 := d * d
			x = d * (27.0 + d2) / (27.0 + 9.0 * d2)
		var y := x - prev_x + 0.996 * prev_y
		prev_x = x
		prev_y = y
		buf[i] = y
		var ay := y if y >= 0.0 else -y
		if ay > peak:
			peak = ay

	if fi > 0:
		var inv_fi := 1.0 / float(fi)
		for i in fi:
			buf[i] *= float(i) * inv_fi
	if fo > 0:
		var inv_fo := 1.0 / float(fo)
		var fo_start := n - fo
		for i in range(fo_start, n):
			buf[i] *= float(n - 1 - i) * inv_fo

	var scale_i16 := (norm_peak / peak) * 32767.0
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in n:
		var v := int(buf[i] * scale_i16)
		if v > 32767:
			v = 32767
		elif v < -32768:
			v = -32768
		data.encode_s16(i * 2, v)

	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = SAMPLE_RATE
	w.stereo = false
	w.data = data
	return w


func _finalize_loop(raw: PackedFloat32Array, loop_n: int, xfade_n: int,
		drive: float, norm_peak: float) -> AudioStreamWAV:
	var loop_buf := raw.slice(0, loop_n)
	var xf := mini(xfade_n, mini(loop_n, raw.size() - loop_n))
	var step := (PI * 0.5) / maxf(float(xf), 1.0)
	for i in xf:
		var ang := float(i) * step
		loop_buf[i] = raw[i] * sin(ang) + raw[loop_n + i] * cos(ang)

	var w := _finalize(loop_buf, drive, norm_peak, 0.0, 0.0)
	w.loop_mode = AudioStreamWAV.LOOP_FORWARD
	w.loop_begin = 0
	w.loop_end = loop_n
	return w
