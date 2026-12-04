extends RefCounted
## Visual identities retain existing form statistics, research and item IDs.
## Maps created before the furniture recipe keep their original device behavior.

const Layout := preload("res://scripts/world/world_layout.gd")
const OfficeText := preload("res://scripts/ui/office_text.gd")

const DEVICES := {
	"form.basic": {"id": "plant", "ground": true, "desk": true},
	"form.shotgun": {"id": "printer", "ground": false, "desk": true},
	"form.extractor": {"id": "coffee", "ground": false, "desk": true},
	"form.gatling": {"id": "water", "ground": true, "desk": false},
}


static func device_for(world: Node, form: String) -> String:
	if world.recipe_version() < Layout.OFFICE_RECIPE_VERSION:
		return ""
	return DEVICES.get(form, {}).get("id", "")


static func allows(world: Node, cell: Vector2i, form: String) -> bool:
	if device_for(world, form).is_empty():
		return true
	var device: Dictionary = DEVICES[form]
	var support: String = world.floor_support(cell)
	if support == "ground":
		return device["ground"]
	var furniture: Dictionary = world.furniture_at(cell)
	return support == "soil" and device["desk"] and float(furniture.get("surface_height", 0.0)) > 0.0


static func muzzles(world: Node, cell: Vector2i, form: String) -> PackedVector3Array:
	if not allows(world, cell, form):
		return PackedVector3Array()
	if device_for(world, form) == "printer":
		# The original printer is 0.233 m high and its output tray faces +X.
		# The normal turret's 0.66 m pivot would fire above the mounted prop.
		var opening: Vector3 = world.tower_support_point(cell) + Vector3(0.211, 0.18, 0.0)
		return PackedVector3Array([opening])
	return world.tower_muzzles(cell)


static func label(device: String, fallback: String) -> String:
	match device:
		"plant": return OfficeText.line("盆栽防御塔")
		"printer": return OfficeText.line("打印机霰弹塔")
		"coffee": return OfficeText.line("咖啡机提取塔")
		"water": return OfficeText.line("饮水机连射塔")
	return fallback
