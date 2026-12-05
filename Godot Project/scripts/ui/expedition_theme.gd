extends RefCounted

const Phone := preload("res://scripts/ui/office_phone_catalog.gd")
const PHONE_COMPONENT_ICON_PREFIX := "phone-component:"
const PHONE_ICON_PREFIX := "device/"

const OfficeText := preload("res://scripts/ui/office_text.gd")

const BACKGROUND := Color("#101c22")
const PANEL := Color("#1b2d33")
const RAISED := Color("#2b4147")
const EDGE := Color("#56716e")
const TEXT := Color("#f7eddb")
const MUTED := Color("#cbd8d2")
const FOCUS := Color("#f3c27b")
const CONFIRM := Color("#9dd4b9")
const DANGER := Color("#f49384")
const INFO := Color("#91ced4")
const NOTICE_PAPER := Color("#e8dec9")
const NOTICE_INK := Color("#20302e")
const NOTICE_DETAIL := Color("#3e514b")
const DISPATCH_INK := Color("#edc08a")
const DESK := Color("#25262d")
const PAPER := Color("#f1e7e6")
const PAPER_INK := Color("#32333a")
const PAPER_MUTED := Color("#5a515d")
const PAPER_BLUE := Color("#4f4fac")
const PAPER_RED := Color("#a3485c")
const PAPER_EDGE := Color("#c5b8bc")
const PAUSE_NOTE := preload("res://assets/ui/hud/pause-paper-note.png")
const STATION_TICKET := preload("res://assets/ui/hud/station-ticket.png")
const BODY := 24
const SMALL := 18
const HEADING := 32
const BUTTON_HEIGHT := 52
const SCREEN_MARGIN := 28
const ICON_PATH := "res://assets/ui/icons/"
const FONT_PATH := "res://assets/ui/fonts/NotoSansSC.ttf"

static var _font: Font
static var _font_weights: Dictionary = {}
static var _icons: Dictionary = {}


static func scale_for(options: Dictionary) -> float:
	var scale := float(options.get("ui_scale", 1.25 if options.get("large_text", false) else 1.0))
	return scale if scale in [1.0, 1.25, 1.5] else 1.0


static func build(scale: float) -> Theme:
	var theme := Theme.new()
	theme.default_font = _weighted_typeface(500)
	theme.default_font_size = roundi(BODY * scale)
	theme.set_color("font_color", "Label", TEXT)
	theme.set_stylebox("panel", "PanelContainer", flat(PANEL, EDGE, 7, 14, 12, scale))
	theme.set_stylebox("panel", "Panel", flat(PANEL, EDGE, 7, 14, 12, scale))
	_panel(theme, &"HudSurface", Color(PANEL, 0.97), EDGE, 7, 14, 10, scale)
	_panel(theme, &"QuietSurface", Color(BACKGROUND, 0.96), EDGE, 7, 13, 8, scale)
	_panel(theme, &"ToastSurface", Color(BACKGROUND, 0.96), EDGE, 7, 18, 9, scale)
	_panel(theme, &"AlertSurface", Color("#402b2b"), Color(DANGER, 0.85), 7, 18, 9, scale)
	_panel(theme, &"IntranetSurface", Color(PANEL, 0.99), EDGE, 8, 18, 14, scale)
	_panel(theme, &"NoticePaper", NOTICE_PAPER, Color("#b4a58a"), 5, 23, 16, scale)
	_panel(theme, &"DeskPaper", PAPER, Color.TRANSPARENT, 3, 25, 20, scale)
	_panel(theme, &"DeskSurface", Color("#33343e"), Color("#646075"), 3, 15, 12, scale)
	_panel(theme, &"DeskStatus", Color("#e6dbdc"), Color.TRANSPARENT, 3, 14, 9, scale)
	_panel(theme, &"InventoryPaper", Color("#d3c9c7"), Color.TRANSPARENT, 6, 15, 11, scale)
	_panel(theme, &"FlightCurrent", PAPER_BLUE, Color.TRANSPARENT, 4, 4, 3, scale)
	_panel(theme, &"FlightDone", Color("#52546a"), Color.TRANSPARENT, 4, 4, 3, scale)
	_panel(theme, &"FlightStep", Color("#30323b"), Color.TRANSPARENT, 4, 4, 3, scale)
	_station_ticket(theme, scale)
	_panel(theme, &"StationCard", Color("#25263b"), Color("#64638c"), 3, 12, 9, scale)
	var employee := _panel(theme, &"EmployeeSurface", Color("#19342e", 0.97), Color("#639181"), 7, 14, 10, scale)
	employee.border_width_left = maxi(2, roundi(3.0 * scale))
	var dispatch := _panel(theme, &"DispatchSurface", Color("#2d2826", 0.98), Color("#8e7056"), 7, 15, 9, scale)
	dispatch.border_width_top = maxi(2, roundi(3.0 * scale))
	var rule := StyleBoxLine.new()
	rule.color = EDGE
	rule.thickness = maxi(1, roundi(scale))
	theme.set_type_variation(&"IntranetRule", &"HSeparator")
	theme.set_stylebox("separator", "IntranetRule", rule)
	theme.set_constant("separation", "IntranetRule", roundi(5.0 * scale))
	_button(theme, &"Button", RAISED, EDGE, TEXT, scale)
	_button(theme, &"PrimaryButton", CONFIRM, CONFIRM, BACKGROUND, scale)
	theme.set_font("font", "PrimaryButton", _weighted_typeface(650))
	_button(theme, &"SelectedButton", Color("#55432e"), FOCUS, TEXT, scale)
	_button(theme, &"ItemButton", RAISED, EDGE, TEXT, scale, 3, 2)
	_button(theme, &"SelectedItemButton", Color("#55432e"), FOCUS, TEXT, scale, 3, 2)
	_button(theme, &"DeskPrimary", PAPER_BLUE, PAPER_BLUE, PAPER, scale, 16, 7)
	_button(theme, &"DeskButton", Color("#e6dbdc"), PAPER_EDGE, PAPER_INK, scale, 11, 6)
	_button(theme, &"DeskLink", PAPER, PAPER_EDGE, PAPER_MUTED, scale, 9, 4)
	_button(theme, &"StationTab", PAPER, Color.TRANSPARENT, PAPER_INK, scale, 12, 5)
	_button(theme, &"StationSelected", Color("#ebc866"), Color.TRANSPARENT, PAPER_INK, scale, 12, 5)
	_button(theme, &"StationRow", Color("#414277"), Color("#666697"), PAPER, scale, 9, 4)
	theme.set_font("font", "DeskPrimary", _weighted_typeface(650))
	theme.set_type_variation(&"PaperItemButton", &"Button")
	for state: String in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		theme.set_stylebox(state, "PaperItemButton", StyleBoxEmpty.new())
	theme.set_stylebox("focus", "PaperItemButton", _focus(scale))
	_paper_note(theme, &"PausePrimary", PAPER_BLUE, PAPER, scale)
	_paper_note(theme, &"PauseNote", PAPER, PAPER_INK, scale)
	_paper_note(theme, &"PauseDanger", PAPER_RED, PAPER, scale)
	theme.set_type_variation(&"PauseLanguagePaper", &"PanelContainer")
	theme.set_stylebox("panel", "PauseLanguagePaper", theme.get_stylebox("normal", "PauseNote"))
	for type: StringName in [&"CheckButton", &"CheckBox", &"OptionButton", &"LineEdit"]:
		theme.set_color("font_color", type, TEXT)
		theme.set_color("font_focus_color", type, TEXT)
		theme.set_font_size("font_size", type, roundi(BODY * scale))
	theme.set_stylebox("normal", "LineEdit", flat(BACKGROUND, EDGE, 6, 13, 10, scale))
	theme.set_stylebox("focus", "LineEdit", _focus(scale))
	theme.set_color("font_placeholder_color", "LineEdit", MUTED)
	theme.set_color("font_selected_color", "LineEdit", BACKGROUND)
	theme.set_color("selection_color", "LineEdit", FOCUS)
	theme.set_stylebox("background", "ProgressBar", flat(BACKGROUND, EDGE, 2, 0, 0, scale))
	theme.set_stylebox("fill", "ProgressBar", flat(CONFIRM, Color.TRANSPARENT, 2, 0, 0, scale))
	theme.set_type_variation(&"ObjectiveProgress", &"ProgressBar")
	theme.set_stylebox("fill", "ObjectiveProgress", flat(INFO, Color.TRANSPARENT, 2, 0, 0, scale))
	theme.set_type_variation(&"ReceiptProgress", &"ProgressBar")
	theme.set_stylebox("background", "ReceiptProgress", flat(PAPER_EDGE, Color.TRANSPARENT, 4, 0, 0, scale))
	theme.set_stylebox("fill", "ReceiptProgress", flat(PAPER_BLUE, Color.TRANSPARENT, 4, 0, 0, scale))
	theme.set_type_variation(&"DispatchProgress", &"ProgressBar")
	theme.set_stylebox("background", "DispatchProgress", flat(Color("#201d1b"), Color("#8e7056"), 2, 0, 0, scale))
	theme.set_stylebox("fill", "DispatchProgress", flat(DISPATCH_INK, Color.TRANSPARENT, 2, 0, 0, scale))
	theme.set_constant("separation", "HBoxContainer", roundi(8 * scale))
	theme.set_constant("separation", "VBoxContainer", roundi(8 * scale))
	for axis: StringName in [&"h_separation", &"v_separation"]:
		theme.set_constant(axis, "HFlowContainer", roundi(8 * scale))
		theme.set_constant(axis, "GridContainer", roundi(8 * scale))
	return theme


static func _station_ticket(theme: Theme, scale: float) -> void:
	var ticket := StyleBoxTexture.new()
	ticket.texture = STATION_TICKET
	ticket.set_texture_margin(SIDE_TOP, 16)
	ticket.set_texture_margin(SIDE_BOTTOM, 16)
	ticket.set_content_margin(SIDE_LEFT, 18.0 * scale)
	ticket.set_content_margin(SIDE_RIGHT, 18.0 * scale)
	ticket.set_content_margin(SIDE_TOP, 23.0 * scale)
	ticket.set_content_margin(SIDE_BOTTOM, 20.0 * scale)
	theme.set_type_variation(&"StationTicket", &"PanelContainer")
	theme.set_stylebox("panel", "StationTicket", ticket)


static func flat(color: Color, border: Color, radius: int, horizontal: int, vertical: int, scale: float = 1.0) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.border_color = border
	style.set_border_width_all(0 if border.a == 0.0 else maxi(1, roundi(scale)))
	style.set_corner_radius_all(roundi(radius * scale))
	style.content_margin_left = horizontal * scale
	style.content_margin_right = horizontal * scale
	style.content_margin_top = vertical * scale
	style.content_margin_bottom = vertical * scale
	return style


static func icon(id: String) -> Texture2D:
	if id.is_empty():
		return null
	if id.begins_with(PHONE_COMPONENT_ICON_PREFIX):
		return Phone.component_icon_for(id.trim_prefix(PHONE_COMPONENT_ICON_PREFIX))
	if id.begins_with(PHONE_ICON_PREFIX):
		return Phone.icon_for(id.trim_prefix(PHONE_ICON_PREFIX))
	if not _icons.has(id):
		var path := ICON_PATH + id + ".svg"
		if ResourceLoader.exists(path, "Texture2D"):
			_icons[id] = load(path) as Texture2D
	return _icons.get(id) as Texture2D


static func item_icon(item: Dictionary) -> String:
	var content_id := String(item.get("content_id", ""))
	match String(item.get("kind", "")):
		"weapon":
			return PHONE_ICON_PREFIX + content_id if Phone.has(content_id) else ""
		"ammo":
			var device := "weapon." + content_id.trim_prefix("item.").trim_suffix("_ammo")
			return PHONE_ICON_PREFIX + device if Phone.has(device) else "backpack"
		"tower", "wall", "base": return String(item.kind)
		"weapon_part":
			return PHONE_COMPONENT_ICON_PREFIX + content_id if Phone.component_icon_for(content_id) != null else "blueprint"
		"blueprint", "form": return "blueprint"
		"repair": return "repair"
		"signal": return "radio"
		"capacity", "container": return "backpack"
		"explosive": return "warning"
		"module", "element":
			var element := String(item.get("content_id", "")).get_slice(".", 1)
			return "element_" + ("metal" if element == "gold" else element)
	return ""


static func weapon_ammo(item: Dictionary, tick: int) -> String:
	if item.get("content_id", "") == "weapon.pistol":
		return OfficeText.line("∞ · 无需换弹")
	var state: Dictionary = item.get("state", {})
	if int(state.get("reload_until", 0)) > tick:
		return OfficeText.line("装填中")
	var reserve := int(state.get("reserve", 0))
	return "%d / %s" % [int(state.get("ammo", 0)), "∞" if reserve < 0 else str(reserve)]


static func size_text(control: Control, point_size: int, scale: float) -> void:
	control.set_meta(&"base_font_size", point_size)
	control.add_theme_font_size_override("font_size", roundi(point_size * scale))
	if point_size >= 26 and control is Label:
		control.add_theme_font_override("font", _weighted_typeface(650))


static func resize_text_tree(node: Node, scale: float) -> void:
	if node is Control and node.has_meta(&"base_font_size"):
		node.add_theme_font_size_override("font_size", roundi(int(node.get_meta(&"base_font_size")) * scale))
	for child: Node in node.get_children():
		resize_text_tree(child, scale)


static func update_text(label: Label, words: String) -> void:
	if label.text != words:
		label.text = words


static func prepare_label_glyphs(control: Control, words: String) -> void:
	var font := control.get_theme_font("font")
	var faces := font.get_rids()
	if faces.is_empty():
		return
	var server := TextServerManager.get_primary_interface()
	var size := Vector2i(control.get_theme_font_size("font_size"), 0)
	var seen: Dictionary = {}
	for index: int in words.length():
		var character := words.unicode_at(index)
		if not seen.has(character):
			seen[character] = true
			server.font_render_range(faces[0], size, character, character)


static func _typeface() -> Font:
	if not _font:
		if ResourceLoader.exists(FONT_PATH, "FontFile"):
			_font = load(FONT_PATH) as Font
		if not _font:
			var fallback := SystemFont.new()
			fallback.font_names = PackedStringArray(["Microsoft YaHei UI", "Microsoft YaHei", "Segoe UI"])
			_font = fallback
	return _font


static func _weighted_typeface(weight: int) -> Font:
	if not _font_weights.has(weight):
		var variation := FontVariation.new()
		variation.base_font = _typeface()
		var weight_tag := TextServerManager.get_primary_interface().name_to_tag("wght")
		if variation.base_font.get_supported_variation_list().has(weight_tag):
			variation.variation_opentype = {weight_tag: weight}
		else:
			variation.variation_embolden = 0.45 if weight >= 650 else 0.15
		_font_weights[weight] = variation
	return _font_weights[weight]


static func _panel(theme: Theme, type: StringName, color: Color, border: Color, radius: int, horizontal: int, vertical: int, scale: float) -> StyleBoxFlat:
	var style := flat(color, border, radius, horizontal, vertical, scale)
	theme.set_type_variation(type, &"PanelContainer")
	theme.set_stylebox("panel", type, style)
	return style


static func _button(theme: Theme, type: StringName, color: Color, border: Color, ink: Color, scale: float, horizontal: int = 13, vertical: int = 9) -> void:
	if type != &"Button":
		theme.set_type_variation(type, &"Button")
	theme.set_stylebox("normal", type, flat(color, border, 6, horizontal, vertical, scale))
	theme.set_stylebox("hover", type, flat(color.lightened(0.12), FOCUS, 6, horizontal, vertical, scale))
	theme.set_stylebox("pressed", type, flat(color.darkened(0.09), FOCUS, 6, horizontal, vertical, scale))
	theme.set_stylebox("hover_pressed", type, flat(color.lightened(0.04), FOCUS, 6, horizontal, vertical, scale))
	theme.set_stylebox("disabled", type, flat(BACKGROUND, EDGE, 6, horizontal, vertical, scale))
	theme.set_stylebox("focus", type, _focus(scale))
	for state: String in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
		theme.set_color(state, type, ink)
	theme.set_color("font_disabled_color", type, MUTED)
	for state: String in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_hover_pressed_color", "icon_focus_color"]:
		theme.set_color(state, type, ink)
	theme.set_color("icon_disabled_color", type, MUTED)
	theme.set_constant("h_separation", type, roundi(8 * scale))
	theme.set_constant("icon_max_width", type, roundi(26 * scale))


static func _focus(scale: float) -> StyleBoxFlat:
	var box := flat(Color.TRANSPARENT, FOCUS, 6, 0, 0, scale)
	box.set_border_width_all(maxi(2, roundi(scale * 2)))
	box.draw_center = false
	return box


static func _paper_note(theme: Theme, type: StringName, color: Color, ink: Color, scale: float) -> void:
	theme.set_type_variation(type, &"Button")
	var states := {
		"normal": color,
		"hover": color.darkened(.08) if color == PAPER else color.lightened(.10),
		"pressed": color.darkened(.16),
		"hover_pressed": color.darkened(.12),
		"disabled": Color("#b6aeb0"),
	}
	for state: String in states:
		var paper := StyleBoxTexture.new()
		paper.texture = PAUSE_NOTE
		paper.modulate_color = states[state]
		paper.set_texture_margin(SIDE_LEFT, 32)
		paper.set_texture_margin(SIDE_RIGHT, 15)
		paper.set_texture_margin(SIDE_TOP, 13)
		paper.set_texture_margin(SIDE_BOTTOM, 27)
		paper.set_content_margin(SIDE_LEFT, 26.0 * scale)
		paper.set_content_margin(SIDE_RIGHT, 19.0 * scale)
		paper.set_content_margin(SIDE_TOP, 9.0 * scale)
		paper.set_content_margin(SIDE_BOTTOM, 13.0 * scale)
		theme.set_stylebox(state, type, paper)
	var focus := _focus(scale)
	focus.set_expand_margin(SIDE_LEFT, -8.0)
	theme.set_stylebox("focus", type, focus)
	for state: String in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
		theme.set_color(state, type, ink)
