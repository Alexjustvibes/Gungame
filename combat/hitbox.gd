class_name Hitbox
extends Area3D
## A damage zone (head or body) that bullets can hit. Hitboxes live on their own
## physics layer so bullets hit them, while movement only collides with the
## world and character capsules.

const LAYER_WORLD := 1        # level geometry
const LAYER_HITBOX := 2       # bullet-only damage zones
const LAYER_CHARACTER := 4    # player / bot movement capsules
const SHOT_MASK := LAYER_WORLD | LAYER_HITBOX

@export var zone := "body"   ## "head" or "body"
var health: Health
var entity: Node             ## who this hitbox belongs to


static func make(zone_name: String, shape: Shape3D, owner_health: Health, owner_entity: Node) -> Hitbox:
	var h := Hitbox.new()
	h.zone = zone_name
	h.health = owner_health
	h.entity = owner_entity
	h.collision_layer = LAYER_HITBOX
	h.collision_mask = 0
	h.monitoring = false
	h.monitorable = false
	var cs := CollisionShape3D.new()
	cs.shape = shape
	h.add_child(cs)
	return h


func is_head() -> bool:
	return zone == "head"
