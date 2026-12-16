extends Node
## Menus and HUD: every new screen builds, choices reach the game, nothing errors.
## Run:  Godot_console.exe --headless --path . res://tests/ui_test.tscn
## Your real settings are put back afterwards.

var failures := 0
var _saved := {}


func _check(name: String, ok: bool, detail := "") -> void:
	print(("PASS  " if ok else "FAIL  ") + name + ("  (" + detail + ")" if detail != "" else ""))
	if not ok:
		failures += 1


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _ready() -> void:
	# Live at the root so we survive the switch into the match scene.
	get_parent().remove_child.call_deferred(self)
	get_tree().root.add_child.call_deferred(self)
	_start.call_deferred()


func _start() -> void:
	await get_tree().process_frame
	for e in Settings.SCHEMA:
		_saved[e[0]] = Settings.get(e[0])
	await _run()
	for k in _saved:
		Settings.set(k, _saved[k])
	Settings.save()
	Settings.apply_all()
	print("\nRESULT: %s (%d failure(s))" % ["ALL PASS" if failures == 0 else "FAIL", failures])
	get_tree().quit(failures)


func _cycle_buttons(root: Node) -> Array:
	return root.find_children("*", "Button", true, false).filter(func(b): return b is MenuKit.CycleButton)


func _run() -> void:
	# --- main menu ---
	var menu: Control = load("res://ui/main_menu.tscn").instantiate()
	add_child(menu)
	await _frames(3)
	var cycles := _cycle_buttons(menu._main)
	_check("main menu has map, rounds, bots and skill choices", cycles.size() == 4, "%d choices" % cycles.size())
	Net.map_name = "yard"
	cycles[0].step(1)
	_check("map choice switches to Sluiceway", Net.map_name == "sluice" and Settings.map_name == "sluice", Net.map_name)
	cycles[0].step(1)
	_check("map choice wraps back to Cinder Yard", Net.map_name == "yard")
	var r0: int = Net.rounds_to_win
	cycles[1].step(1)
	_check("rounds-to-win choice changes the match length", Net.rounds_to_win != r0, "%d -> %d" % [r0, Net.rounds_to_win])

	# --- settings: every tab builds, a change applies ---
	menu._open(menu._settings)
	for t in SettingsPanel.TABS.size():
		menu._settings.show_tab(t)
		await _frames(2)
		var rows: int = menu._settings._rows.get_child_count()
		_check("settings tab '%s' has options" % SettingsPanel.TABS[t], rows >= 5, "%d rows" % rows)
	menu._settings.show_tab(0)
	await _frames(2)
	var inv: bool = Settings.invert_y
	for b in _cycle_buttons(menu._settings):
		if b.getter.call() is bool and b.get_parent().get_child(0).text.begins_with("Invert"):
			b.step(1)
	_check("invert-Y setting reaches the controls", Settings.invert_y != inv and Controls.invert_y == Settings.invert_y)
	menu._settings.close()
	_check("closing settings brings the menu back", menu._main.visible)

	# --- loadout ---
	menu._open(menu._loadout)
	await _frames(2)
	var lc := _cycle_buttons(menu._loadout)
	_check("loadout has primary, sidearm and throwable", lc.size() == 3)
	var seen := {}
	for i in WeaponData.primaries().size():
		lc[0].step(1)
		seen[Settings.loadout_primary] = true
	_check("every primary can be picked", seen.size() == WeaponData.primaries().size(), str(seen.keys()))
	lc[2].step(1)
	_check("throwable switches smoke <-> frag", Settings.loadout_tactical in ["smoke", "frag"])
	menu._loadout.close()
	menu.queue_free()
	await _frames(2)

	# --- in a game: HUD, scoreboard, pause menu ---
	Net.player_name = "Tester"
	Net.map_name = "range"
	Net.play_solo()
	var t := 0
	var game: Node = null
	while t < 100:  # up to 25 s
		await get_tree().create_timer(0.25).timeout
		t += 1
		game = get_tree().current_scene
		if game and game.get_node_or_null("Match") and game.get_node("Match").phase == Match.Phase.LIVE:
			break
	var m: Match = game.get_node_or_null("Match") if game else null
	_check("solo match goes live", m != null and m.phase == Match.Phase.LIVE)
	if m == null:
		return
	var hud := game.find_children("*", "CanvasLayer", true, false).filter(func(n): return n.has_method("set_match"))
	var me := get_tree().get_first_node_in_group("local_player") as Player
	_check("HUD and local player exist", not hud.is_empty() and me != null)
	if hud.is_empty() or me == null:
		return
	Input.action_press("scoreboard")
	await _frames(3)
	var sb: Scoreboard = hud[0]._scoreboard
	_check("scoreboard shows while held", sb.visible)
	var cells := 0
	for g in sb._grids:
		cells += g.get_child_count()
	_check("scoreboard lists all four players", cells == 2 * 2 * (Scoreboard.COLUMNS.size() + 1) + 2 * (Scoreboard.COLUMNS.size() + 1), "%d cells" % cells)
	Input.action_release("scoreboard")
	await _frames(2)
	_check("scoreboard hides on release", not sb.visible)
	# Throw / melee actions used to break the HUD's action label.
	for a in [PlayerCombat.Action.THROW, PlayerCombat.Action.MELEE]:
		me.combat.action = a
		await _frames(2)
	me.combat.action = PlayerCombat.Action.NONE
	_check("HUD survives throw and melee actions", is_instance_valid(hud[0]))
	_check("grenade counter shown", hud[0]._tactical.text.begins_with("Smoke") or hud[0]._tactical.text.begins_with("Frag"), hud[0]._tactical.text)
	var pm := game.find_children("*", "CanvasLayer", true, false).filter(func(n): return n.has_method("_open_sub"))
	_check("pause menu exists", not pm.is_empty())
	if not pm.is_empty():
		pm[0].open()
		pm[0]._open_sub(pm[0]._settings)
		await _frames(3)
		_check("settings open from the pause menu", pm[0]._settings.visible and not pm[0]._col.visible)
		pm[0]._settings.close()
		_check("back from settings returns to the pause menu", pm[0]._col.visible)
		pm[0].close()
	Net.leave("")
	await _frames(5)
