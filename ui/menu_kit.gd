class_name MenuKit
extends RefCounted
## Building blocks for the menus (settings, loadout, main menu, pause menu).
## Every row works with mouse, keyboard and a PS5 pad:
##   D-pad up/down moves between rows, left/right changes a choice or slider,
##   ✕ presses / cycles forward, ○ goes back (handled by the panel).

const ROW_H := 40.0


static func button(text: String, on_press: Callable, font_size := 19) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 44)
	b.add_theme_font_size_override("font_size", font_size)
	if on_press.is_valid():
		b.pressed.connect(on_press)
	return b


static func _row(label_text: String, hint := "") -> HBoxContainer:
	var row := HBoxContainer.new()
	row.custom_minimum_size = Vector2(0, ROW_H)
	row.add_theme_constant_override("separation", 14)
	var l := UiStyle.label(label_text, 17, UiStyle.INK)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	if hint != "":
		l.tooltip_text = hint
	row.add_child(l)
	return row


## A choice you flip through. options = [[value, "Shown text"], ...].
static func choice_row(label_text: String, options: Array, getter: Callable, setter: Callable, hint := "") -> HBoxContainer:
	var row := _row(label_text, hint)
	var b := CycleButton.new()
	b.options = options
	b.getter = getter
	b.setter = setter
	b.custom_minimum_size = Vector2(250, 36)
	b.add_theme_font_size_override("font_size", 17)
	row.add_child(b)
	b.refresh()
	return row


static func toggle_row(label_text: String, getter: Callable, setter: Callable, on_text := "On", off_text := "Off", hint := "") -> HBoxContainer:
	return choice_row(label_text, [[true, on_text], [false, off_text]], getter, setter, hint)


## A slider. fmt turns the value into the text shown next to it.
static func slider_row(label_text: String, lo: float, hi: float, step: float, getter: Callable,
		setter: Callable, fmt: Callable = Callable(), hint := "") -> HBoxContainer:
	var row := _row(label_text, hint)
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.custom_minimum_size = Vector2(170, 36)
	s.value = float(getter.call())
	s.focus_mode = Control.FOCUS_ALL
	var shown := UiStyle.label("", 16, UiStyle.MUTED)
	shown.custom_minimum_size = Vector2(66, 0)
	shown.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	shown.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var show := func(v: float):
		shown.text = fmt.call(v) if fmt.is_valid() else ("%.2f" % v)
	show.call(s.value)
	s.value_changed.connect(func(v: float):
		setter.call(v)
		show.call(v))
	row.add_child(s)
	row.add_child(shown)
	return row


static func percent(v: float) -> String:
	return "%d%%" % roundi(v * 100.0)


## Button that steps through a list of choices. ✕/click/→ = next, ← = previous.
class CycleButton extends Button:
	var options: Array = []
	var getter: Callable
	var setter: Callable

	func _ready() -> void:
		pressed.connect(func(): step(1))

	func _index() -> int:
		var cur: Variant = getter.call()
		for i in options.size():
			if options[i][0] == cur:
				return i
		return 0

	func step(d: int) -> void:
		if options.is_empty():
			return
		var i := (_index() + d + options.size()) % options.size()
		setter.call(options[i][0])
		refresh()

	func refresh() -> void:
		if options.is_empty():
			return
		text = "‹  %s  ›" % options[_index()][1]

	func _gui_input(event: InputEvent) -> void:
		if event.is_action_pressed("ui_left"):
			step(-1)
			accept_event()
		elif event.is_action_pressed("ui_right"):
			step(1)
			accept_event()
