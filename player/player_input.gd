class_name PlayerInput
extends RefCounted
## One tick of "what this player wants to do".
## The local player fills it from the keyboard/controller. Later steps fill it
## from the network (remote players) or from AI (bots), so the player code
## never needs to know who is driving it.

var move := Vector2.ZERO        ## x = strafe, y = forward(-)/back(+), length 0..1
var look := Vector2.ZERO        ## yaw/pitch change this tick, radians
var aim := false
var fire := false
var sprint := false
var crouch_pressed := false     ## true only on the tick the button went down
var reload_pressed := false
var interact := false
var swap_shoulder_pressed := false
var swap_weapon_pressed := false
var heal := false               ## held: healing only completes if held the whole time
var weapon_slot: int = -1       ## -1 = none, 0 = primary, 1 = secondary
var tactical_held := false
var tactical_released := false
var ping_pressed := false
var melee_pressed := false
