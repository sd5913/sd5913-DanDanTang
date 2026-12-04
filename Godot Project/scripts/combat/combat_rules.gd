extends RefCounted

const TICK_SECONDS := 0.01
const DIRECTIONS: Array[Vector2i] = [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]
const NO_CELL := Vector2i(-1, -1)
const DEFAULT_POSE := Vector3(INF, INF, INF)

# New player-weapon values are provisional pending BALANCE_REWORK01.
# Range is measured from the bore pivot. Angles describe the full cone.
# Soil is applied once per struck object, including for a multi-pellet shell.
const WEAPONS := {
	"weapon.pistol": {
		"damage": 3.0, "soil": 1.0, "range": 8.0, "cooldown_ticks": 19,
		"magazine": 10, "reserve": -1, "reload_ticks": 100, "pellets": 1, "spread_degrees": 0.0,
		"acquisition": "starter", "ammo_site": "", "ammo_item": "", "ammo_pack": 0,
	},
	"weapon.smg": {
		"damage": 2.0, "soil": 1.0, "range": 8.0, "cooldown_ticks": 9,
		"magazine": 24, "reserve": 48, "reload_ticks": 120, "pellets": 1, "spread_degrees": 0.0,
		"acquisition": "smg_parts", "ammo_site": "red.armory", "ammo_item": "item.smg_ammo", "ammo_pack": 24,
	},
	"weapon.shotgun": {
		"damage": 1.5, "soil": 1.0, "range": 6.6, "cooldown_ticks": 70,
		"magazine": 6, "reserve": 24, "reload_ticks": 165, "pellets": 9, "spread_degrees": 18.0,
		"hint": "近距离散射，可同时命中多个目标。",
		"acquisition": "field.supplies.south", "ammo_site": "field.supplies.mid",
		"ammo_item": "item.shotgun_ammo", "ammo_pack": 12,
	},
	"weapon.sniper_rifle": {
		"damage": 14.0, "soil": 1.5, "range": 21.0, "cooldown_ticks": 115,
		"magazine": 4, "reserve": 16, "reload_ticks": 195, "pellets": 1, "spread_degrees": 0.0,
		"hint": "远射程单发，适合重装目标。", "hud_caption": "狙击",
		"acquisition": "field.supplies.mid", "ammo_site": "red.armory",
		"ammo_item": "item.sniper_rifle_ammo", "ammo_pack": 8,
	},
	"weapon.machine_gun": {
		"damage": 2.0, "soil": 0.65, "range": 11.4, "cooldown_ticks": 8,
		"magazine": 48, "reserve": 96, "reload_ticks": 245, "pellets": 1, "spread_degrees": 0.0,
		"hint": "大弹匣持续射击，装填时间较长。",
		"acquisition": "red.armory", "ammo_site": "red.vault",
		"ammo_item": "item.machine_gun_ammo", "ammo_pack": 48,
	},
}

const BUILDINGS := {
	"tower": {"id": "building.tower", "cost": 5, "hp": 12.0},
	"wall": {"id": "building.wall", "cost": 5, "hp": 10.0},
	"base": {"id": "building.base", "cost": 20, "hp": 30.0},
}
const DOOR_TICKS := 1000
const SALVAGE_TICKS := 35
const REDEPLOY_TICKS := 80
const HIGHLAND_MULTIPLIER := 0.25
const BASE_PERIODS := [300, 250, 200, 150]
const WALL_HP_PER_LEVEL := 10.0
const WALL_REPAIR_FRACTION := 0.5

const FORMS := {
	"form.basic": {"damage": 2.0, "attack_gain": 1.0, "range": 6.0, "range_gain": 0.5, "cooldown": 55, "cooldown_gain": 0.0, "modules": true},
	"form.shotgun": {"damage": 3.0, "attack_gain": 0.7, "range": 1.0, "range_gain": 0.025, "cooldown": 250, "cooldown_gain": 6.5, "modules": true},
	"form.extractor": {"damage": 0.0, "attack_gain": 0.0, "range": 4.0, "range_gain": 0.15, "cooldown": 160, "cooldown_gain": 10.0, "modules": false},
	"form.lookout": {"damage": 0.0, "attack_gain": 0.0, "range": 8.0, "range_gain": 0.2, "cooldown": 3000, "cooldown_gain": 0.0, "modules": false},
	"form.gatling": {"damage": 1.0, "attack_gain": 0.3, "range": 3.0, "range_gain": 0.12, "cooldown": 28, "cooldown_gain": 1.8, "modules": true},
	"form.sniper": {"damage": 5.0, "attack_gain": 0.8, "range": 8.0, "range_gain": 0.4, "cooldown": 160, "cooldown_gain": 4.5, "modules": true},
}

const TOWER_PERIODS := [55, 48, 42, 37, 34, 31, 28, 26, 24, 22, 20]
const FORM_RESEARCH := {
	"form.basic": {},
	"form.shotgun": {"attack": 3},
	"form.extractor": {"speed": 3},
	"form.lookout": {"range": 3},
	"form.gatling": {"attack": 5, "speed": 5},
	"form.sniper": {"attack": 5, "range": 5},
}

const ELEMENTS := ["gold", "wood", "water", "fire", "earth"]
const AURA_RADIUS := 1.5
const SUPPORT_RADIUS := 2.0
const AURA_INTERVAL := 50
const FIRE_INTERVAL := 100
const FIRE_TIME := 300
const WATER_TIME := 200
const WATER_MULTIPLIER := 0.75
const GOLD_RADIUS := 0.8
const GOLD_MULTIPLIER := 0.5
const GOLD_PIERCE_TARGETS := 3
const SHOTGUN_COVERAGE := 1.25
const SHOTGUN_GOLD_COVERAGE := 1.5
const IMPACT_TINT := Color("bc645d")
const LOOKOUT_TIME := 1000
const LOOKOUT_RADIUS := 3.0
const FEAR_WALL_MULTIPLIER := 0.5

const RAIDER_LIMIT := 50
const CAMP_SCOUT_SIZE := 3
const CAMP_SCOUT_CHECK_TICKS := 100
const LIVING_LIMIT := 200
const NORMAL_LIMIT := 138
const FIRST_PRODUCTION := 132
const RESERVE_PRODUCTION := 300
const RESERVE_BURST := 10
const REST_TICKS := 3000
const CAMP_QUIET_TICKS := 800
const CAMP_PHASE_TICKS := 18000
const CAMP_HEALTH := [72.0, 104.0, 140.0]
const CAMP_FLAG_OFFSET := Vector3(0.0, 2.15, 0.0)
const CAMP_FLAG_SIZE := Vector3(0.56, 0.32, 0.07)
const CAMP_FRENZY := 1.5
const CELL_CAPACITY := 8
const WALL_SLOTS := 4
const PLAYER_SLOTS := 2
const VISION_RADIUS := 5.0
const VISION_TICKS := 18
const MEMORY_TICKS := 1000
const ANGER_BLOCK_TICKS := 30
const SELF_DEFENSE_TICKS := 150
const HIT_GRACE := 20
const HORDE_TICKS := 72
const WAVE_BUDGETS := {"pioneer": 14, "main": 46, "demon": 1}

const ENEMIES := {
	"soldier": {"hp": 12.0, "speed": 2.0, "radius": 0.115, "height": 0.49, "cells": 1, "slots": 1, "player": 1.0, "wall": 1.0, "windup": 16, "wall_period": 65, "player_period": 85, "gold": 1, "dig": 0.0},
	"medium": {"hp": 21.0, "speed": 1.7, "radius": 0.19, "height": 0.64, "cells": 4, "slots": 2, "player": 1.5, "wall": 2.0, "windup": 26, "wall_period": 80, "player_period": 95, "gold": 2, "dig": 0.0},
	"heavy": {"hp": 36.0, "speed": 1.37, "radius": 0.31, "height": 0.89, "cells": 8, "slots": 4, "player": 2.0, "wall": 8.0, "windup": 90, "wall_period": 210, "player_period": 150, "gold": 3, "dig": 0.0},
	"ranged": {"hp": 16.0, "speed": 1.65, "radius": 0.14, "height": 0.62, "cells": 1, "slots": 1, "player": 1.5, "wall": 2.0, "windup": 55, "wall_period": 170, "player_period": 165, "gold": 2, "dig": 0.0},
	"sapper": {"hp": 18.0, "speed": 1.65, "radius": 0.16, "height": 0.58, "cells": 1, "slots": 1, "player": 1.0, "wall": 2.0, "windup": 26, "wall_period": 82, "player_period": 95, "gold": 1, "dig": 2.0},
	"boss": {"hp": 180.0, "speed": 1.45, "radius": 0.40, "height": 1.25, "cells": 8, "slots": 4, "player": 5.0, "wall": 27.0, "windup": 200, "wall_period": 500, "player_period": 500, "gold": 10, "dig": 0.0},
	"demon": {"hp": 300.0, "speed": 1.30, "radius": 0.40, "height": 1.37, "cells": 8, "slots": 4, "player": 4.0, "wall": 11.0, "windup": 115, "wall_period": 300, "player_period": 300, "gold": 0, "dig": 6.0},
}

const BLAST := {"range": 5.0, "radius": 1.5, "enemy_damage": 15.0, "soil_damage": 15.0, "flight": 55, "height": 1.35}
const RANGED_SPEED := 8.0
const RANGED_RANGE := 4.1
const MELEE_HAND_REACH := 0.11
const PLAYER_RADIUS := 0.24


static func weapon_definition(id: String) -> Dictionary:
	return WEAPONS.get(id, {})


static func read_position(value: Variant, fallback: Vector3 = Vector3.ZERO) -> Vector3:
	if value is Vector3:
		return value
	if value is Array and value.size() >= 3:
		return Vector3(float(value[0]), float(value[1]), float(value[2]))
	return fallback


static func write_position(value: Vector3) -> Array:
	return [value.x, value.y, value.z]


static func read_cell(value: Variant) -> Vector2i:
	if value is Vector2i:
		return value
	if value is Array and value.size() >= 2:
		return Vector2i(int(value[0]), int(value[1]))
	return NO_CELL


static func planar_distance(a: Vector3, b: Vector3) -> float:
	return sqrt(planar_distance_squared(a, b))


static func planar_distance_squared(a: Vector3, b: Vector3) -> float:
	var x := a.x - b.x
	var z := a.z - b.z
	return x * x + z * z


static func result(ok: bool, reason: String = "") -> Dictionary:
	return {"ok": ok, "reason": reason, "message": reason}


static func closest_segment_parameter(a: Vector3, b: Vector3, point: Vector3) -> float:
	var span := b - a
	return clampf((point - a).dot(span) / maxf(0.000001, span.length_squared()), 0.0, 1.0)


static func body_contact(a: Vector3, b: Vector3, center: Vector3, radius: float) -> float:
	var direction := b - a
	var length_squared := direction.length_squared()
	if length_squared < 0.000001:
		return INF
	var delta := a - center
	var along := delta.dot(direction)
	var collision := radius * radius - delta.length_squared()
	if collision >= 0.0:
		return 0.0
	var discriminant := along * along + length_squared * collision
	if discriminant < 0.0:
		return INF
	var fraction := (-along - sqrt(discriminant)) / length_squared
	return fraction if fraction >= 0.0 and fraction <= 1.0 else INF
