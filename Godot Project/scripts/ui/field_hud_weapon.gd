extends "res://scripts/ui/field_hud_icon.gd"

const EMPTY := preload("res://assets/ui/hud/weapon_slots/empty.png")
const DIAMOND_SIDE := 90.36
const ART_BLEED := 8.0
const KEY_WIDTH := 24.0
const LEFT_KEY_GAP := 23.0
const RIGHT_KEY_GAP := 14.64
const WEAPON_ART := {
	"weapon.pistol": {
		"active": preload("res://assets/ui/hud/weapon_slots/nokia-active.png"),
		"idle": preload("res://assets/ui/hud/weapon_slots/nokia-idle.png"),
	},
	"weapon.smg": {
		"active": preload("res://assets/ui/hud/weapon_slots/smartphone-active.png"),
		"idle": preload("res://assets/ui/hud/weapon_slots/smartphone-idle.png"),
	},
	"weapon.shotgun": {
		"active": preload("res://assets/ui/hud/weapon_slots/desk-phone-active.png"),
		"idle": preload("res://assets/ui/hud/weapon_slots/desk-phone-idle.png"),
	},
	"weapon.sniper_rifle": {
		"active": preload("res://assets/ui/hud/weapon_slots/orchard-active.png"),
		"idle": preload("res://assets/ui/hud/weapon_slots/orchard-idle.png"),
	},
	"weapon.machine_gun": {
		"active": preload("res://assets/ui/hud/weapon_slots/android-active.png"),
		"idle": preload("res://assets/ui/hud/weapon_slots/android-idle.png"),
	},
}


func setup_weapon(key_paper: Texture2D, font: Font, caption: String, left_slot: bool) -> void:
	var art_x := KEY_WIDTH + LEFT_KEY_GAP if left_slot else 0.0
	set_art_frame(Rect2(Vector2(art_x, 0.0), Vector2.ONE * DIAMOND_SIDE), true)
	var key_x := 0.0 if left_slot else DIAMOND_SIDE + RIGHT_KEY_GAP
	setup(key_paper, font, caption, Vector2(key_x, 29.0), KEY_WIDTH, ART_BLEED)
	set_art(EMPTY, EMPTY)


func diamond_center_x() -> float:
	return _art_frame.get_center().x * _unit


func set_weapon(content_id: String, selected: bool) -> void:
	var states: Dictionary = WEAPON_ART.get(content_id, {})
	var art: Texture2D = states.get("active" if selected else "idle", EMPTY)
	set_art(art, art)
