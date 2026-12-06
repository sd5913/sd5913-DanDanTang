extends RefCounted

const INK := Color("#46465e")
const SOURCE_INK := Color("#f1e7e6")
const RASTER_SCALE := 3.0
const DEVICE_BLUEPRINT := preload("res://assets/ui/backpack/blueprint-phone.svg")

const ITEMS := {
	"item.capacity": preload("res://assets/ui/backpack/capacity.svg"),
	"item.repair": preload("res://assets/ui/backpack/repair.svg"),
	"item.signal": preload("res://assets/ui/backpack/signal.svg"),
	"building.wall": preload("res://assets/ui/backpack/wall.svg"),
	"item.explosive": preload("res://assets/ui/backpack/explosive.svg"),
	"item.title.warden": preload("res://assets/ui/backpack/title-warden.svg"),
	"building.base": preload("res://assets/ui/backpack/base.svg"),
}
const WEAPONS := {
	"weapon.pistol": preload("res://assets/ui/backpack/device-nokia.svg"),
	"weapon.smg": preload("res://assets/ui/backpack/device-smartphone.svg"),
	"weapon.shotgun": preload("res://assets/ui/backpack/device-desk-phone.svg"),
	"weapon.sniper_rifle": preload("res://assets/ui/backpack/device-orchard.svg"),
	"weapon.machine_gun": preload("res://assets/ui/backpack/device-android.svg"),
}
const UPGRADES := {
	"form.extractor": preload("res://assets/ui/backpack/upgrade-coffee.svg"),
	"form.sniper": preload("res://assets/ui/backpack/upgrade-stapler.svg"),
	"form.shotgun": preload("res://assets/ui/backpack/upgrade-printer.svg"),
	"form.gatling": preload("res://assets/ui/backpack/upgrade-water.svg"),
	"form.lookout": preload("res://assets/ui/backpack/upgrade-phone-station.svg"),
}
const BLUEPRINTS := {
	"form.extractor": preload("res://assets/ui/backpack/blueprint-coffee.svg"),
	"form.sniper": preload("res://assets/ui/backpack/blueprint-stapler.svg"),
	"form.shotgun": preload("res://assets/ui/backpack/blueprint-printer.svg"),
	"form.gatling": preload("res://assets/ui/backpack/blueprint-water.svg"),
	"form.lookout": preload("res://assets/ui/backpack/blueprint-phone-station.svg"),
}
const TOWERS := {
	"form.basic": preload("res://assets/ui/backpack/tower-basic.svg"),
	"form.shotgun": preload("res://assets/ui/backpack/tower-printer.svg"),
	"form.extractor": preload("res://assets/ui/backpack/tower-coffee.svg"),
	"form.lookout": preload("res://assets/ui/backpack/tower-phone-station.svg"),
	"form.gatling": preload("res://assets/ui/backpack/tower-water.svg"),
	"form.sniper": preload("res://assets/ui/backpack/tower-stapler.svg"),
}


static func for_item(item: Dictionary) -> Texture2D:
	var id := String(item.get("content_id", ""))
	match String(item.get("kind", "")):
		"tower": return TOWERS.get(item.get("state", {}).get("form", "form.basic"))
		"form": return UPGRADES.get(id)
		"blueprint": return BLUEPRINTS.get(id)
		"weapon": return WEAPONS.get(id)
		"weapon_part": return DEVICE_BLUEPRINT
		_: return ITEMS.get(id)


static func draw_icon(canvas: CanvasItem, art: Texture2D, frame: Rect2, unit: float, rotated: bool) -> void:
	var bounds := art.get_size() * (unit / RASTER_SCALE)
	var tint := Color(INK.r / SOURCE_INK.r, INK.g / SOURCE_INK.g, INK.b / SOURCE_INK.b)
	canvas.draw_set_transform(frame.get_center(), PI * .5 if rotated else 0.0)
	canvas.draw_texture_rect(art, Rect2(-bounds * .5, bounds), false, tint)
	canvas.draw_set_transform(Vector2.ZERO)
