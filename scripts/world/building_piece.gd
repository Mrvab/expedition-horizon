class_name BuildingPiece
extends RefCounted

## BuildingPiece
## Represents one destructible structural module (Support Column, Wall Panel,
## Floor Slab, Roof Panel, or Stair Ramp) inside a DestructibleBuilding.

enum PieceRole {
	COLUMN,
	WALL,
	FLOOR,
	ROOF,
	STAIR,
	PLINTH
}

var piece_idx: int = -1
var role: int = PieceRole.WALL
var story: int = 0
var mesh_key: String = ""
var is_ground_column: bool = false
var is_destructible: bool = true

var local_origin: Vector3 = Vector3.ZERO
var center_local: Vector3 = Vector3.ZERO
var half_extents: Vector3 = Vector3(1.0, 1.0, 1.0)
var world_center: Vector3 = Vector3.ZERO

var max_hp: float = 100.0
var hp: float = 100.0
var bullet_damage_mult: float = 1.0
var blast_damage_mult: float = 1.0
var broken: bool = false
var hit_flash_timer: float = 0.0

var mesh_inst: MeshInstance3D = null
var col_shapes: Array[CollisionShape3D] = []
var debris_color: Color = Color(0.55, 0.52, 0.48)

func get_damage_ratio() -> float:
	if max_hp <= 0.001:
		return 0.0
	return clampf(1.0 - (hp / max_hp), 0.0, 1.0)

func apply_damage(raw_damage: float, source_kind: String) -> float:
	if not is_destructible or broken:
		return 0.0
	var mult: float = bullet_damage_mult
	if source_kind == "rpg" or source_kind == "explosive" or source_kind == "explosive_rpg7":
		mult = blast_damage_mult
	elif source_kind == "vehicle":
		mult = 1.15
	elif source_kind == "fire_axe" or source_kind == "melee":
		mult = 1.0 if role != PieceRole.COLUMN else 0.70

	var eff_dmg: float = maxf(1.0, raw_damage * mult)
	hp = maxf(0.0, hp - eff_dmg)
	hit_flash_timer = 0.14
	return eff_dmg
