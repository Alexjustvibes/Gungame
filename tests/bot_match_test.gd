extends Node3D
## Four bots play a whole match against each other. Catches bots that get stuck,
## never find each other, never revive, or rounds that always time out.
##   Godot_console.exe --headless --path . res://tests/bot_match_test.tscn --fixed-fps 60 -- --level=normal [--map=range]

const PLAYER_SCENE := preload("res://player/player.tscn")

var m: Match
var players_root: Node3D
var bots: Array[Player] = []
var brains: Array[BotBrain] = []
var failures := 0
var events: Array[String] = []
var level := "normal"
var map_name := "yard"


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--level="):
			level = a.trim_prefix("--level=")
		if a.begins_with("--map="):
			map_name = a.trim_prefix("--map=")
	var map: GameMap = RangeMap.new() if map_name == "range" else CinderYard.new()
	add_child(map)
	players_root = Node3D.new()
	players_root.name = "Players"
	add_child(players_root)
	m = Match.new()
	m.players_root = players_root
	m.countdown_time = 2.0
	m.round_over_time = 1.0
	m.match_over_time = 1.0
	add_child(m)
	m.event.connect(func(t: String): events.append(t))
	for k in 4:
		var t := k / 2
		var p: Player = PLAYER_SCENE.instantiate()
		p.name = "%s%d" % ["A" if t == 0 else "B", k % 2 + 1]
		p.display_name = str(p.name)
		p.is_local = false
		p.is_bot = true
		p.set_meta("team", t)
		p.position = map.spawn_point(t, k % 2)[0]
		players_root.add_child(p)
		m.server_add_player(p)
		var b := BotBrain.new()
		p.add_child(b)
		b.setup(p, m, level)
		b.role = "anchor" if k % 2 == 0 else "flanker"
		bots.append(p)
		brains.append(b)
	await _ticks(10)
	await _run()
	print("\nRESULT: %s (%d failure(s))" % ["ALL PASS" if failures == 0 else "FAIL", failures])
	get_tree().quit(failures)


func _ticks(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func _check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s  %s" % ["PASS" if ok else "FAIL", name, ("(%s)" % detail) if detail != "" else ""])
	if not ok:
		failures += 1


func _run() -> void:
	m.server_start_match()
	var rounds: Array[Dictionary] = []
	var cur := {}
	var last_pos := {}
	var still := {}
	var worst_still := 0.0
	var worst_who := ""
	var t := 0.0
	var prev_phase := m.phase
	while m.phase != Match.Phase.MATCH_OVER and t < 30.0 * 60.0:
		await get_tree().physics_frame
		t += 1.0 / 60.0
		if m.phase == Match.Phase.LIVE and prev_phase != Match.Phase.LIVE:
			cur = {"start": t, "moved": {}, "events_from": events.size()}
			for p in bots:
				last_pos[p] = p.global_position
				still[p] = 0.0
				cur.moved[p.name] = 0.0
		if m.phase == Match.Phase.LIVE:
			for p in bots:
				var step: float = Vector2(p.global_position.x - last_pos[p].x, p.global_position.z - last_pos[p].z).length()
				last_pos[p] = p.global_position
				cur.moved[p.name] += step
				# "Stuck" = up, not in a fight / healing / reviving, and not moving.
				var b: BotBrain = brains[bots.find(p)]
				var busy := b.mode in [BotBrain.Mode.ENGAGE, BotBrain.Mode.COVER, BotBrain.Mode.HEAL,
					BotBrain.Mode.REVIVE, BotBrain.Mode.FINISH, BotBrain.Mode.IDLE]
				if p.health.is_up() and not busy and step < 0.01:
					still[p] += 1.0 / 60.0
					if still[p] > worst_still:
						worst_still = still[p]
						worst_who = "%s mode %d at %s" % [p.name, b.mode, p.global_position.snapped(Vector3.ONE * 0.1)]
				else:
					still[p] = 0.0
		if m.phase == Match.Phase.LIVE and m.time_left < 0.05 + 1.0 / 60.0 and m.time_left > 0.0:
			for p in bots:
				var b: BotBrain = brains[bots.find(p)]
				print("      at time-out: %s mode %d hp %.0f up %s ammo %d+%d / pistol %d+%d at %s known %s" % [p.name, b.mode, p.health.hp, p.health.is_up(),
					p.combat.mags[0], p.combat.reserves[0], p.combat.mags[1], p.combat.reserves[1], p.global_position.snapped(Vector3.ONE * 0.1), b._known.keys()])
		if prev_phase == Match.Phase.LIVE and m.phase != Match.Phase.LIVE:
			cur["length"] = t - cur.start
			cur["timeout"] = m.time_left <= 0.05
			cur["winner"] = m.round_winner
			cur["events"] = events.slice(cur.events_from)
			rounds.append(cur)
			var moved := []
			for k in cur.moved:
				moved.append("%s %.0fm" % [k, cur.moved[k]])
			print("   round %d: %s in %.0f s%s | %s | %s" % [rounds.size(),
				"draw" if cur.winner < 0 else Match.TEAM_NAMES[cur.winner], cur.length,
				" (time out)" if cur.timeout else "", ", ".join(moved), "; ".join(cur.events)])
		prev_phase = m.phase

	_check("the match finishes", m.phase == Match.Phase.MATCH_OVER, "score %s after %d rounds, %.0f s" % [m.score, rounds.size(), t])
	var elim := rounds.filter(func(r): return not r.timeout).size()
	_check("most rounds are won by a team getting wiped (bots find each other)", elim * 3 >= rounds.size() * 2, "%d of %d" % [elim, rounds.size()])
	var lazy := []
	for r in rounds:
		for k in r.moved:
			if r.moved[k] < 8.0 and r.length > 25.0:
				lazy.append("%s %.0fm" % [k, r.moved[k]])
	_check("every bot moves around in every round", lazy.is_empty(), ", ".join(lazy))
	_check("no bot stands stuck for long", worst_still < 8.0, "worst %.1f s: %s" % [worst_still, worst_who])
	var revives := events.filter(func(e): return "revived" in e).size()
	var finishes := events.filter(func(e): return "finished" in e).size()
	var downs := events.filter(func(e): return "downed" in e).size()
	# Not a check: quick double-downs leave nobody to revive (bot_test covers revive/finish).
	print("   %d downs, %d revives, %d finishes, %d bled out" % [downs, revives, finishes, events.filter(func(e): return "bled out" in e).size()])
	var shots := 0
	for b in brains:
		shots += b.stats.shots
	print("   shots fired: %d, final score %s, avg round %.0f s" % [shots, m.score,
		rounds.reduce(func(acc, r): return acc + r.length, 0.0) / maxf(rounds.size(), 1)])
