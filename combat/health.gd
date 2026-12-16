class_name Health
extends Node
## Hit points with no regeneration. The only way back up is a health kit.
##
## In a match, dropping to 0 puts you DOWN instead of dead: you get a small
## "bleed" pool that drains over ~20 s. A teammate can revive you, an enemy
## can finish you (or just shoot you again). When the pool hits 0 you're dead.

signal damaged(amount: float, is_head: bool, from: Node)
signal healed(amount: float)
signal went_down(from: Node)
signal got_up
signal died(from: Node)
signal revived   ## back from dead (respawn / new round)
signal damage_cue(from_pos: Vector3, amount: float, is_head: bool)

const DOWNED_POOL := 30.0
const BLEED_PER_SEC := 1.5

@export var max_hp := 100.0
var hp := 100.0
var dead := false
var downed := false
var allow_downed := false   ## turned on by the match; off in practice/warmup
var last_attacker_pos := Vector3.ZERO


func _ready() -> void:
	hp = max_hp


func is_up() -> bool:
	return not dead and not downed


func take_damage(amount: float, is_head := false, from: Node = null) -> void:
	if dead or amount <= 0.0:
		return
	if from is Node3D:
		last_attacker_pos = (from as Node3D).global_position
	hp = maxf(hp - amount, 0.0)
	damaged.emit(amount, is_head, from)
	if hp > 0.0:
		return
	if allow_downed and not downed:
		downed = true
		hp = DOWNED_POOL
		went_down.emit(from)
	else:
		_die(from)


## Downed players slowly bleed out. No signals per tick (the match sends
## updates a few times a second instead).
func bleed(amount: float) -> void:
	if not downed or dead:
		return
	hp = maxf(hp - amount, 0.0)
	if hp <= 0.0:
		_die(null)


func revive_from_downed(new_hp: float) -> void:
	if not downed or dead:
		return
	downed = false
	hp = new_hp
	got_up.emit()


func kill(from: Node = null) -> void:
	if not dead:
		hp = 0.0
		_die(from)


func _die(from: Node) -> void:
	downed = false
	dead = true
	hp = 0.0
	died.emit(from)


func heal(amount: float) -> void:
	if dead or downed:
		return
	var before := hp
	hp = minf(hp + amount, max_hp)
	if hp > before:
		healed.emit(hp - before)


func reset() -> void:
	var was_dead := dead
	var was_downed := downed
	hp = max_hp
	dead = false
	downed = false
	last_attacker_pos = Vector3.ZERO
	healed.emit(0.0)
	if was_downed:
		got_up.emit()
	if was_dead:
		revived.emit()


## Clients: apply the health the host says this character has.
func apply_state(new_hp: float, new_dead: bool, new_downed: bool) -> void:
	var before := hp
	var was_dead := dead
	var was_downed := downed
	hp = new_hp
	dead = new_dead
	downed = new_downed
	if new_downed and not was_downed and not new_dead:
		went_down.emit(null)
	elif hp < before and not new_downed:
		damaged.emit(before - hp, false, null)
	elif hp > before and not new_downed:
		healed.emit(hp - before)
	if was_downed and not new_downed and not new_dead:
		got_up.emit()
	if new_dead and not was_dead:
		died.emit(null)
	elif was_dead and not new_dead:
		revived.emit()


func fraction() -> float:
	return hp / (DOWNED_POOL if downed else max_hp)
