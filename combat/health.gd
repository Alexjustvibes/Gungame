class_name Health
extends Node
## Hit points with no regeneration. The only way back up is a health kit.

signal damaged(amount: float, is_head: bool, from: Node)
signal healed(amount: float)
signal died(from: Node)
signal revived

@export var max_hp := 100.0
var hp := 100.0
var dead := false


func _ready() -> void:
	hp = max_hp


func take_damage(amount: float, is_head := false, from: Node = null) -> void:
	if dead or amount <= 0.0:
		return
	hp = maxf(hp - amount, 0.0)
	damaged.emit(amount, is_head, from)
	if hp <= 0.0:
		dead = true
		died.emit(from)


func heal(amount: float) -> void:
	if dead:
		return
	var before := hp
	hp = minf(hp + amount, max_hp)
	if hp > before:
		healed.emit(hp - before)


func reset() -> void:
	var was_dead := dead
	hp = max_hp
	dead = false
	healed.emit(0.0)
	if was_dead:
		revived.emit()


## Clients: apply the health the host says this character has.
func apply_state(new_hp: float, new_dead: bool) -> void:
	var before := hp
	var was_dead := dead
	hp = new_hp
	dead = new_dead
	if hp < before:
		damaged.emit(before - hp, false, null)
	elif hp > before:
		healed.emit(hp - before)
	if dead and not was_dead:
		died.emit(null)
	elif was_dead and not dead:
		revived.emit()


func fraction() -> float:
	return hp / max_hp
