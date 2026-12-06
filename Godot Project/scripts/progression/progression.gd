extends RefCounted

signal funds_changed(source: String, delta: int)

const OfficeText := preload("res://scripts/ui/office_text.gd")

const Content := preload("res://scripts/progression/progression_content.gd")
const Pack := preload("res://scripts/inventory/pack_grid.gd")
const CombatRules := preload("res://scripts/combat/combat_rules.gd")

const CARRIED_LOCATIONS := ["bag", "equipped", "capacity"]
const KNOWLEDGE_KINDS := ["blueprint", "element", "weapon_part"]
const COLLECT_DISTANCE := 1.8
const MAX_NEAR_HEIGHT := 0.8
# Workshop repair prices retain their pre-rebalance replacement references.
const REPAIR_PRICE_REFERENCE := {"wall": 5, "tower": 5, "base": 20}


func setup_profile(profile: Dictionary) -> void:
	for key: String in ["warehouse", "staging", "knowledge", "legacy_forms", "unlimited", "receipts", "titles"]:
		if not profile.has(key):
			profile[key] = {}


func setup(run: Dictionary, profile: Dictionary) -> void:
	setup_profile(profile)
	for key: String in ["items", "equipped", "stats", "discovered", "trial_receipts", "drop_sources", "research", "ledger"]:
		if not run.has(key):
			run[key] = {}
	for key: String in Content.STAT_NAMES:
		if not run.stats.has(key):
			run.stats[key] = 0
	if run.research.is_empty():
		var seed := int(run.get("world_seed", run.get("seed", 0)))
		run.research = {"algorithm": Content.RESEARCH_ALGORITHM, "rng": (seed ^ Content.RESEARCH_SALT) & 0xffffffff, "pools": {}}
	for pool: String in Content.POOLS:
		if not run.research.pools.has(pool):
			run.research.pools[pool] = {"purchases": 0, "pending": [], "recent": []}
	park_dormant_inventory(run, profile)
	refund_dormant_research(run)
	if not run.has("max_hp"):
		run.max_hp = Content.STARTING_HP + 2.0 * int(run.stats.health)
	if not run.has("hp"):
		run.hp = run.max_hp
	if not run.has("item_sequence"):
		run.item_sequence = 0
	if not run.has("weapon_slot"):
		run.weapon_slot = 1
	if not run.equipped.has("1"):
		var id := "%s.pistol" % String(run.get("expedition_id", "expedition.local"))
		var pistol := _make_item(id, "weapon.pistol", "", "equipped")
		pistol.state = _weapon_state(Content.PISTOL_MAGAZINE, -1)
		run.items[id] = pistol
		run.equipped["1"] = id
	for inventory: Dictionary in [run.items, profile.warehouse, profile.staging]:
		for item: Dictionary in inventory.values():
			_apply_device_entitlement(item, profile)


# Existing staging keeps these owned items out of both grids while preserving
# their original item IDs, sources and state. Unclaimed drops stay on their map.
func park_dormant_inventory(run: Dictionary, profile: Dictionary) -> void:
	if Content.ELEMENTS_ENABLED:
		return
	var warehouse: Dictionary = profile.get("warehouse", {})
	var items: Dictionary = run.get("items", {})
	for id: String in warehouse.keys():
		if not Content.item_available(warehouse[id]):
			park_dormant_item(warehouse, id, profile)
	for id: String in items.keys():
		if items[id].location in ["bag", "container"] and not Content.item_available(items[id]):
			park_dormant_item(items, id, profile)


func park_dormant_item(items: Dictionary, id: String, profile: Dictionary) -> void:
	var item: Dictionary = items[id]
	var previous := {"location": item.location}
	for key: String in ["grid", "position", "container_id"]:
		if item.has(key):
			previous[key] = item[key]
	item.state["dormant_custody"] = previous
	Pack.move_to(item, "staging")
	profile.staging[id] = item
	items.erase(id)


func park_dormant_deployments(run: Dictionary, profile: Dictionary, installed: Array = []) -> void:
	if Content.ELEMENTS_ENABLED:
		return
	for module: Dictionary in installed:
		var id: String = module["id"]
		var item: Dictionary = run.items.get(id, profile.staging.get(id, {}))
		if item.is_empty():
			item = _make_item(id, "module." + String(module["element"]), String(module["source_id"]), "deployed")
			run.items[id] = item
		var cell: Vector2i = module["cell"]
		item.state["dormant_attachment"] = {
			"host": module["host"], "cell": [cell.x, cell.y], "map_instance_id": run.get("map_instance_id", ""),
		}
	for id: String in run.items.keys():
		if run.items[id].location == "deployed" and not Content.item_available(run.items[id]):
			park_dormant_item(run.items, id, profile)


func visible_staging(profile: Dictionary) -> Array:
	return profile.get("staging", {}).values().filter(Content.item_available)

func visible_research_choices(pending: Array) -> Array:
	return pending.filter(func(choice: Dictionary) -> bool: return Content.content_available(choice.id))


func refund_dormant_research(run: Dictionary) -> void:
	if Content.ELEMENTS_ENABLED:
		return
	for pool: String in run.get("research", {}).get("pools", {}):
		var state: Dictionary = run.research.pools[pool]
		if state.pending.is_empty() or not visible_research_choices(state.pending).is_empty():
			continue
		var paid := int(state.get("paid", 0))
		if paid > 0:
			var category := "research." + pool
			run.gold = int(run.gold) + paid
			if run.ledger.has(category):
				run.ledger[category] = maxi(0, int(run.ledger[category]) - paid)
			state.purchases = maxi(0, int(state.purchases) - 1)
			funds_changed.emit("research_refund", paid)
		state.pending.clear()
		state.erase("paid")

func command(action: String, payload: Dictionary, run: Dictionary, profile: Dictionary) -> Dictionary:
	match action:
		"collect_nearby": return _collect_nearby(payload, run, profile)
		"research_buy": return _buy_research(payload, run, profile)
		"research_choose": return _choose_research(payload, run, profile)
		"craft": return _craft(payload, run, profile)
		"item_move": return _move_item(payload, run, profile)
		"item_equip": return _equip_item(String(payload.get("id", "")), run, profile)
		"item_unequip": return _unequip_item(str(payload.get("slot", 2)), run)
		"item_drop": return _drop_item(payload, run)
		"item_expand": return _expand_pack(payload, run)
		"container_place": return _place_container(payload, run)
		"container_store", "container_take": return _transfer_container(action, payload, run)
		"legacy_select":
			if not run.get("phase", "") in ["SHELTER", "RESULT"]:
				return _result(false, OfficeText.line("本次远征结束后可选择传承。"))
			return _select_legacy(profile, String(payload.get("stat", "")))
		"item_take", "item_store", "item_discard", "shelter_upgrade_weapon", "shelter_heal", "shelter_repair":
			if String(run.get("phase", "")) != "SHELTER":
				return _result(false, OfficeText.line("请在安全屋使用仓库终端。"))
			return _shelter_command(action, payload, run, profile)
	return _result(false, OfficeText.line("不可用的操作。"))


func get_item(run: Dictionary, id: String) -> Dictionary:
	var item: Dictionary = run.get("items", {}).get(id, {})
	return item if Content.item_available(item) else {}


func item_available(run: Dictionary, id: String) -> bool:
	return String(get_item(run, id).get("location", "")) == "bag"


func consume(run: Dictionary, id: String) -> bool:
	if not item_available(run, id):
		return false
	run.items.erase(id)
	return true


func mark_deployed(run: Dictionary, id: String) -> bool:
	if not item_available(run, id):
		return false
	Pack.move_to(run.items[id], "deployed")
	return true


static func weapon_rewards_for_site(site_id: String) -> Array[String]:
	var rewards: Array[String] = []
	if site_id.is_empty():
		return rewards
	for weapon_id: String in CombatRules.WEAPONS:
		if weapon_id in ["weapon.pistol", "weapon.smg"]:
			continue
		var definition := CombatRules.weapon_definition(weapon_id)
		if definition.get("acquisition") == site_id:
			rewards.append(weapon_id)
		if definition.get("ammo_site") == site_id:
			rewards.append(String(definition.ammo_item))
	return rewards


func add_drop(run: Dictionary, spec: Dictionary) -> Dictionary:
	var content_id := String(spec.get("content_id", ""))
	var source := String(spec.get("source_id", ""))
	var id := String(spec.get("id", ""))
	var kind := String(spec.get("kind", Content.kind_for(content_id)))
	var position: Array = spec.get("position", [])
	if content_id.is_empty() or kind.is_empty() or not Content.content_available(content_id) or not _valid_position(position):
		return {}
	if not id.is_empty() and run.items.has(id):
		var deployed: Dictionary = run.items[id]
		if deployed.location != "deployed":
			return {}
		deployed.state = spec.get("state", {}).duplicate(true)
		if deployed.kind in Content.BUILDING_COSTS:
			deployed.state.expedition_id = run.get("expedition_id", "")
		Pack.move_to(deployed, "ground", position)
		return deployed
	if not source.is_empty() and run.drop_sources.has(source):
		return {}
	if id.is_empty():
		id = _next_id(run)
	var item := _make_item(id, content_id, source, "ground", kind)
	item.position = position.duplicate()
	item.rarity = clampi(int(spec.get("rarity", 1)), 1, 3)
	item.state = spec.get("state", item.state).duplicate(true)
	if item.kind in Content.BUILDING_COSTS:
		item.state.expedition_id = run.get("expedition_id", "")
	run.items[id] = item
	if not source.is_empty():
		run.drop_sources[source] = true
	return item


func receive_drops(run: Dictionary, profile: Dictionary) -> Array:
	var drops: Array = run.get("combat_drops", [])
	var ids: Array = []
	for value: Variant in drops:
		var drop: Dictionary = value
		if drop.get("requires_unarchived_part", false) and Content.part_archived(profile, drop.content_id):
			continue
		var item := add_drop(run, drop)
		if not item.is_empty():
			ids.append(item.id)
	drops.clear()
	return ids


func form_eligible(content_id: String, run: Dictionary, profile: Dictionary) -> bool:
	if content_id == "form.basic" or content_id.is_empty():
		return true
	if not Content.FORMS.has(content_id) or knowledge_count(content_id, run, profile) < Content.KNOWLEDGE_REQUIRED:
		return false
	var requirements: Dictionary = Content.FORMS[content_id].requirements
	for stat: String in requirements:
		if int(run.stats.get(stat, 0)) < int(requirements[stat]):
			return false
	return true


func knowledge_count(content_id: String, run: Dictionary, profile: Dictionary, include_run: bool = true) -> int:
	if profile.get("legacy_forms", {}).has(content_id):
		return Content.KNOWLEDGE_REQUIRED
	var sources: Dictionary = profile.get("knowledge", {}).get(content_id, {}).duplicate()
	if include_run:
		sources.merge(run.get("discovered", {}).get(content_id, {}))
	return mini(Content.KNOWLEDGE_REQUIRED, sources.size())


func ground_item_info(item: Dictionary, run: Dictionary, profile: Dictionary, status_only := false) -> String:
	var id := String(item.content_id)
	var words := Content.label(id)
	var footprint := Pack.dimensions(item, bool(item.get("rotated", false)))
	var detail := ""
	match String(item.kind):
		"blueprint", "element":
			words += OfficeText.line("蓝图") if item.kind == "blueprint" else OfficeText.line("元素碎片")
			detail = OfficeText.line("永久 %d/4 · 本次 %d/4") % [knowledge_count(id, run, profile, false), knowledge_count(id, run, profile)]
			if item.kind == "blueprint" and knowledge_count(id, run, profile) >= Content.KNOWLEDGE_REQUIRED and not form_eligible(id, run, profile):
				detail += OfficeText.line(" · 研究等级未达标")
		"weapon_part":
			if not status_only:
				detail = _component_detail(item, run, profile)
			elif Content.part_archived(profile, id):
				detail = OfficeText.line("永久已收藏")
		"ammo":
			var ammo_detail := OfficeText.line("备弹补给 · %d 发" if status_only else "拾取补充 %d 发备弹")
			if id == "item.smg_ammo":
				var weapon := _owned_weapon(run, "weapon.smg")
				if weapon.is_empty():
					detail = OfficeText.line("背包或副武器栏中没有对应武器。" if status_only else "需携带冲锋枪")
				elif int(weapon.state.get("reserve", 0)) < 0:
					detail = OfficeText.line("当前备弹无限")
				else:
					detail = ammo_detail % Content.AMMO_PACK_ROUNDS
			else:
				var weapon_id := _weapon_for_ammo(id)
				var weapon := _owned_weapon(run, weapon_id)
				if weapon.is_empty():
					detail = OfficeText.line("背包或副武器栏中没有对应武器。")
				elif int(weapon.state.get("reserve", 0)) < 0:
					detail = OfficeText.line("当前备弹无限")
				else:
					detail = ammo_detail % int(CombatRules.weapon_definition(weapon_id).ammo_pack)
		"capacity":
			if item.location == "container_ground":
				words = OfficeText.line("地面箱")
			if not status_only:
				detail = OfficeText.line("打开背包可整理箱内物品" if item.location == "container_ground" else "扩容一格或放地面箱")
		"repair": detail = OfficeText.line("恢复围墙最大真实耐久的 50%")
		"explosive": detail = OfficeText.line("有限消耗" if status_only else "定点投掷 · 有限消耗")
		"wall", "tower", "base": detail = OfficeText.line("实体建筑卡 · 部署保留损伤")
		"signal", "form", "module", "title":
			if not status_only:
				var usage := {
					"signal": "在呼叫后的着陆核心使用",
					"form": "拖到可见合法塔上使用",
					"module": "与三个同元素模块拼接",
					"title": "带回安全屋永久收藏",
				}
				detail = OfficeText.line(usage[item.kind])
	return OfficeText.line("%s · %d×%d 格%s") % [words, footprint.x, footprint.y, "" if detail.is_empty() else " · " + detail]


func _component_detail(item: Dictionary, run: Dictionary, profile: Dictionary) -> String:
	var collection := OfficeText.line("永久已收藏") if Content.part_archived(profile, item.content_id) else OfficeText.line("带回安全屋研究")
	# Smartphone trials remain tied to the old sources. Other devices keep
	# their physical acquisition sites and use components for research only.
	if Content.weapon_for_part(item.content_id) != "weapon.smg":
		return collection
	if run.get("trial_receipts", {}).has(item.source_id):
		return collection + OfficeText.line(" · 此来源试用已领")
	var smg := _owned_weapon(run, "weapon.smg")
	if smg.is_empty() and run.get("equipped", {}).has("2"):
		return collection + OfficeText.line(" · 腾出副武器位可试用")
	if bool(profile.get("unlimited", {}).get("weapon.smg", false)) or int(smg.get("state", {}).get("reserve", 0)) < 0:
		return collection + OfficeText.line(" · 已研究无限备弹")
	return collection + (OfficeText.line(" · 拾取获得试用冲锋枪") if smg.is_empty() else OfficeText.line(" · 拾取补充 %d 发试用弹") % Content.TRIAL_AMMO)


func device_research_status(weapon_id: String, run: Dictionary, profile: Dictionary) -> Dictionary:
	var definition: Dictionary = Content.WEAPON_RESEARCH.get(weapon_id, {})
	var parts: Array[Dictionary] = []
	var indexed := {}
	var archived_count := 0
	for part_id: String in Content.weapon_parts(weapon_id):
		var record := {
			"id": part_id, "archived": Content.part_archived(profile, part_id),
			"discovered": not run.get("discovered", {}).get(part_id, {}).is_empty(),
			"carried": 0, "increment": 0,
		}
		indexed[part_id] = record
		parts.append(record)
		if record.archived:
			archived_count += 1
	if not indexed.is_empty():
		for item: Dictionary in run.get("items", {}).values():
			var part_id := String(item.get("content_id", ""))
			if item.get("location") not in CARRIED_LOCATIONS or not indexed.has(part_id):
				continue
			var record: Dictionary = indexed[part_id]
			record.carried += 1
			if not record.archived and not String(item.get("source_id", "")).is_empty():
				record.increment = 1
	var default_owned := weapon_id == "weapon.pistol"
	var unlimited := default_owned or bool(profile.get("unlimited", {}).get(weapon_id, false))
	var legacy_claim := weapon_id == "weapon.smg" and unlimited and bool(profile.get("legacy_smg_claim", false))
	var can_research: bool = run.get("phase", "") == "SHELTER" and (legacy_claim and not run.get("equipped", {}).has("2") \
		or (not definition.is_empty() and not unlimited and archived_count == parts.size()))
	return {"weapon_id": weapon_id, "research_id": definition.get("id", ""), "default_owned": default_owned,
		"unlimited": unlimited, "legacy_claim": legacy_claim, "can_research": can_research,
		"archived_count": archived_count, "parts": parts}


func settlement_preview(run: Dictionary, profile: Dictionary, field_buildings: Dictionary = {}) -> Dictionary:
	var carried: Array[Dictionary] = []
	var left: Array[Dictionary] = []
	var archived := {}
	for value: Variant in run.items.values():
		var item: Dictionary = value
		if item.content_id == "weapon.pistol" or not Content.item_available(item):
			continue
		if item.location in CARRIED_LOCATIONS:
			carried.append(item)
			if item.kind == "weapon_part":
				if not String(item.source_id).is_empty() and not Content.part_archived(profile, item.content_id):
					archived[item.content_id] = 1
			elif item.kind in KNOWLEDGE_KINDS and not profile.knowledge.get(item.content_id, {}).has(item.source_id):
				archived[item.content_id] = int(archived.get(item.content_id, 0)) + 1
		elif not field_buildings.has(item.id):
			left.append(item)
	for id: String in field_buildings:
		var building: Dictionary = field_buildings[id]
		var kind: String = building.kind
		left.append({"id": id, "content_id": "building." + kind, "kind": kind, "location": "deployed",
			"state": {"form": building.get("form", "form.basic")}})
	return {"carried": carried, "left": left, "new_knowledge": archived}


func archive(run: Dictionary, profile: Dictionary, receipt_id: String, field_buildings: Dictionary = {}) -> Dictionary:
	if receipt_id.is_empty():
		return _result(false, OfficeText.line("撤离回执缺少编号。"))
	if profile.receipts.has(receipt_id):
		if profile.receipts[receipt_id].expedition_id != run.get("expedition_id", ""):
			return _result(false, OfficeText.line("撤离回执与当前远征不一致。"))
		return {"ok": true, "already_archived": true, "receipt": profile.receipts[receipt_id], "message": OfficeText.line("此回执已归档。")}
	park_dormant_inventory(run, profile)
	park_dormant_deployments(run, profile)
	var preview := settlement_preview(run, profile, field_buildings)
	var returned: Array = preview.carried
	var names: Array[String] = []
	var stored: Array[String] = []
	var staged: Array[String] = []
	for item: Dictionary in returned:
		if profile.warehouse.has(item.id) or profile.staging.has(item.id):
			return _result(false, OfficeText.line("物品归属冲突。"))
	for item: Dictionary in returned:
		names.append(Content.label(item.content_id))
		if item.kind in KNOWLEDGE_KINDS and not String(item.source_id).is_empty():
			if item.kind != "weapon_part" or not Content.part_archived(profile, item.content_id):
				_register(profile.knowledge, item.content_id, item.source_id)
		elif item.kind == "title":
			profile.titles[item.content_id] = true
		elif item.location != "equipped":
			var placement := Pack.first_fit(profile.warehouse, "warehouse", item)
			if placement.is_empty():
				Pack.move_to(item, "staging")
				profile.staging[item.id] = item
				staged.append(item.id)
			else:
				Pack.place(item, "warehouse", placement)
				profile.warehouse[item.id] = item
				stored.append(item.id)
		if item.location != "equipped":
			run.items.erase(item.id)
	var receipt := {
		"id": receipt_id, "expedition_id": run.get("expedition_id", ""), "map_instance_id": run.get("map_instance_id", ""),
		"tier": int(run.tier), "tick": int(run.tick), "returned": names, "stored": stored, "staged": staged,
		"new_knowledge": preview.new_knowledge, "left_count": preview.left.size(),
	}
	profile.receipts[receipt_id] = receipt
	leave_map(run, profile)
	return {"ok": true, "already_archived": false, "receipt": receipt, "message": OfficeText.line("已带回 %d 件物品。") % names.size()}


func leave_map(run: Dictionary, profile: Dictionary) -> void:
	park_dormant_inventory(run, profile)
	park_dormant_deployments(run, profile)
	for id: String in run.items.keys():
		if not run.items[id].location in CARRIED_LOCATIONS:
			run.items.erase(id)
	run.drop_sources.clear()
	run.erase("combat_drops")


func end_expedition(run: Dictionary, profile: Dictionary, legacy_choice: String = "") -> Dictionary:
	var choices := legacy_choices(run)
	if not legacy_choice.is_empty():
		if not legacy_choice in choices:
			return _result(false, OfficeText.line("请选择本次远征实际获得的一项可传承属性。"))
		profile.legacy_stat = legacy_choice
	else:
		profile.pending_legacy_choices = choices
	park_dormant_inventory(run, profile)
	park_dormant_deployments(run, profile)
	run.items.clear()
	run.equipped.clear()
	run.drop_sources.clear()
	return _result(true, OfficeText.line("本次远征已结束。"))


func legacy_choices(run: Dictionary) -> Array[String]:
	var choices: Array[String] = []
	for stat: String in Content.LEGACY_STATS:
		if int(run.get("earned_stats", {}).get(stat, 0)) > 0:
			choices.append(stat)
	return choices


func apply_legacy(run: Dictionary, profile: Dictionary) -> void:
	profile.erase("pending_legacy_choices")
	var stat := String(profile.get("legacy_stat", ""))
	if stat in Content.LEGACY_STATS:
		run.stats[stat] = maxi(int(run.stats[stat]), 1)
		if stat == "health":
			run.max_hp = Content.STARTING_HP + 2.0 * int(run.stats.health)
			run.hp = run.max_hp


func _select_legacy(profile: Dictionary, stat: String) -> Dictionary:
	var choices: Array = profile.get("pending_legacy_choices", [])
	if choices.is_empty() or (not stat.is_empty() and not stat in choices):
		return _result(false, OfficeText.line("没有该传承可供选择。"))
	if not stat.is_empty():
		profile.legacy_stat = stat
	profile.erase("pending_legacy_choices")
	return _result(true, OfficeText.line("已保留原有传承。") if stat.is_empty() else OfficeText.line("已传承 %s I。") % OfficeText.line(Content.STAT_NAMES[stat]))


func research_price(run: Dictionary, pool: String) -> int:
	var purchased := int(run.research.pools[pool].purchases)
	return 20 + 15 * purchased if pool == "economy" else 10 * (1 + purchased)


func repair_price(item: Dictionary) -> int:
	var state: Dictionary = item.get("state", {})
	var max_hp := float(state.get("max_hp", 0.0))
	var high_max := float(state.get("high_max", 0.0))
	var missing := 0.0 if max_hp <= 0.0 else 1.0 - float(state.get("hp", max_hp)) / max_hp
	if high_max > 0.0:
		missing = maxf(missing, 1.0 - float(state.get("high_hp", high_max)) / high_max)
	return maxi(1, ceili(int(REPAIR_PRICE_REFERENCE.get(item.kind, 0)) * missing)) if missing > 0.0 else 0


func _buy_research(payload: Dictionary, run: Dictionary, profile: Dictionary) -> Dictionary:
	var pool := _pool(payload)
	var delivery := _valid_position(payload.get("base_position", []))
	if not Content.POOLS.has(pool) or not (delivery or bool(payload.get("base_available", false))):
		return _result(false, OfficeText.line("请靠近一座完好的基地使用研究。"))
	refund_dormant_research(run)
	var state: Dictionary = run.research.pools[pool]
	if not state.pending.is_empty():
		return _result(false, OfficeText.line("请先领取本池已付费的研究。"))
	var price := research_price(run, pool)
	if int(run.gold) < price:
		return _result(false, OfficeText.line("金币不足，需要 %d 金。") % price)
	var candidates: Array[Dictionary] = []
	var delivery_needed := false
	for id: String in Content.POOLS[pool]:
		var definition: Dictionary = Content.RESEARCH[id]
		if id == "research.player.capacity":
			if Pack.pack_cells(run.items).size() < Pack.PACK_LIMIT:
				if delivery:
					candidates.append({"id": id, "content_id": "item.capacity", "count": 1, "direction": definition.direction})
				else:
					delivery_needed = true
		elif int(run.stats[definition.stat]) < int(definition.cap):
			candidates.append({"id": id, "direction": definition.direction})
	if Content.ELEMENTS_ENABLED and pool == "tower" and Content.ELEMENT_PRICE * Content.ELEMENT_PACK_COUNT >= price:
		for element: String in Content.ELEMENTS:
			if knowledge_count(element, run, profile) >= Content.KNOWLEDGE_REQUIRED:
				if delivery:
					var module_id := "module." + element.get_slice(".", 1)
					candidates.append({"id": module_id, "content_id": module_id, "count": Content.ELEMENT_PACK_COUNT,
						"direction": element, "value": Content.ELEMENT_PRICE * Content.ELEMENT_PACK_COUNT})
				else:
					delivery_needed = true
	if candidates.is_empty():
		return _result(false, OfficeText.line("实体研究需要基地附近有可达交付点。") if delivery_needed else OfficeText.line("本池研究已完成。"))
	var rng := int(run.research.rng)
	var selected: Array = []
	var directions := {}
	while selected.size() < 3 and not candidates.is_empty():
		var legal := candidates
		if selected.size() == 2:
			var distinct: Array[Dictionary] = []
			for candidate: Dictionary in candidates:
				if not directions.has(candidate.direction):
					distinct.append(candidate)
			if not distinct.is_empty():
				legal = distinct
		var weights: Array[int] = []
		var total := 0
		for candidate: Dictionary in legal:
			var weight := mini(8, 4 + state.recent.count(candidate.direction))
			weights.append(weight)
			total += weight
		rng = Content.next_random(rng)
		var target := int((rng * total) >> 32)
		var index := 0
		while target >= weights[index]:
			target -= weights[index]
			index += 1
		var choice: Dictionary = legal[index]
		selected.append(choice)
		directions[choice.direction] = true
		candidates.erase(choice)
	state.pending = selected
	state.purchases += 1
	state.paid = price
	run.research.rng = rng
	_spend(run, "research." + pool, price)
	return _result(true, OfficeText.line("已支付 %d 金。请选择一项研究。") % price)


func _choose_research(payload: Dictionary, run: Dictionary, _profile: Dictionary) -> Dictionary:
	var pool := _pool(payload)
	var id := String(payload.get("id", ""))
	if not Content.POOLS.has(pool):
		return _result(false, OfficeText.line("研究类别无效。"))
	var state: Dictionary = run.research.pools[pool]
	var choice := {}
	for candidate: Dictionary in visible_research_choices(state.pending):
		if candidate.id == id:
			choice = candidate
			break
	if choice.is_empty():
		return _result(false, OfficeText.line("该选项已失效或尚未付费。"))
	var delivery_items: Array[String] = []
	if choice.has("content_id"):
		var position: Array = payload.get("base_position", [])
		if not _valid_position(position):
			return _result(false, OfficeText.line("请在有合法交付点的基地领取实体奖励。"))
		for index: int in range(int(choice.get("count", 1))):
			var content_id := String(choice.content_id)
			var forced_kind := "form" if Content.FORMS.has(content_id) else ""
			var item := _create_item(run, content_id, forced_kind, "ground", position)
			delivery_items.append(item.id)
	else:
		if not Content.RESEARCH.has(id):
			return _result(false, OfficeText.line("当前版本不支持这项历史研究。"))
		var stat := String(Content.RESEARCH[id].stat)
		run.stats[stat] = int(run.stats[stat]) + 1
		if not run.has("earned_stats"):
			run.earned_stats = {}
		run.earned_stats[stat] = int(run.earned_stats.get(stat, 0)) + 1
		if stat == "health":
			# Increase the expedition's saved maximum, including older expeditions.
			run.max_hp = float(run.max_hp) + 2.0
			run.hp = minf(float(run.hp) + 2.0, float(run.max_hp))
	state.recent.append(String(choice.get("direction", "legacy")))
	if state.recent.size() > Content.RESEARCH_WINDOW:
		state.recent.pop_front()
	state.pending = []
	state.erase("paid")
	var reply := _result(true, OfficeText.line("已领取 %s。") % Content.label(id))
	if not delivery_items.is_empty():
		reply.delivery_items = delivery_items
	return reply


func _craft(payload: Dictionary, run: Dictionary, profile: Dictionary) -> Dictionary:
	var id := String(payload.get("id", ""))
	var price := 0
	var kind := Content.kind_for(id)
	var position: Array = payload.get("drop_position", [])
	var base_only := Content.CONSUMABLES.has(id)
	if Content.FORMS.has(id):
		if not form_eligible(id, run, profile):
			return _result(false, OfficeText.line("需要 4 份蓝图及指定的当次研究等级。"))
		kind = "form"
		price = int(Content.FORMS[id].price)
	elif kind == "module" and Content.ELEMENTS_ENABLED:
		var element := "element." + id.get_slice(".", 1)
		if knowledge_count(element, run, profile) < Content.KNOWLEDGE_REQUIRED:
			return _result(false, OfficeText.line("需要识读 4 份对应元素碎片。"))
		price = Content.ELEMENT_PRICE
	elif base_only:
		price = int(Content.CONSUMABLES[id])
		position = payload.get("base_position", [])
		if not _valid_position(position):
			return _result(false, OfficeText.line("请在有合法交付点的基地制造。"))
	else:
		return _result(false, OfficeText.line("没有此制造项目。"))
	if int(run.gold) < price:
		return _result(false, OfficeText.line("金币不足，需要 %d 金。") % price)
	var item := _make_item("", id, "", "bag", kind)
	var placement := {} if base_only else Pack.first_fit(run.items, "bag", item)
	if placement.is_empty() and not _valid_position(position):
		return _result(false, OfficeText.line("没有可用的背包空间或合法落点。"))
	item = _create_item(run, id, kind, "ground", position)
	if not placement.is_empty():
		Pack.place(item, "bag", placement)
	_spend(run, "craft." + id, price)
	var reply := _result(true, OfficeText.line("已制造 %s%s。") % [Content.label(id), OfficeText.line("，取自基地交付点") if base_only else ""])
	if item.location == "ground":
		reply.delivery_items = [item.id]
	return reply


func _collect_nearby(payload: Dictionary, run: Dictionary, profile: Dictionary) -> Dictionary:
	var candidates: Array[Dictionary] = []
	var player: Array = run.get("player", [])
	if not _valid_position(player):
		return _result(false, OfficeText.line("当前没有可拾取位置。"))
	for value: Variant in run.items.values():
		var item: Dictionary = value
		if not item.location in ["ground", "container_ground"] or not Content.item_available(item):
			continue
		if payload.has("item_ids") and not item.id in payload.item_ids:
			continue
		if not _near(player, item.position):
			continue
		candidates.append({"id": item.id, "distance": _distance_squared(player, item.position)})
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return a.id < b.id if is_equal_approx(a.distance, b.distance) else a.distance < b.distance)
	if candidates.is_empty():
		return _result(false, OfficeText.line("附近没有可拾取物品。"))
	var failure := _result(false, OfficeText.line("背包没有足够的相邻格。"))
	for entry: Dictionary in candidates:
		var result := _pickup(get_item(run, entry.id), run, profile)
		if result.ok:
			return result
		failure = result
	return failure


func _pickup(item: Dictionary, run: Dictionary, profile: Dictionary) -> Dictionary:
	if item.location == "container_ground" and not _container_contents(run, item.id).is_empty():
		return _result(false, OfficeText.line("请先取空地面箱。"))
	if item.kind == "weapon" and not run.equipped.has("2") and item.content_id != "weapon.pistol":
		_equip(item, run, profile)
		return _result(true, OfficeText.line("已装备 %s。") % Content.label(item.content_id))
	var placement := Pack.first_fit(run.items, "bag", item)
	if placement.is_empty():
		return _result(false, OfficeText.line("背包装不下 %s。") % Content.label(item.content_id))
	if item.content_id == "item.smg_ammo":
		var smg := _owned_weapon(run, "weapon.smg")
		if smg.is_empty():
			return _result(false, OfficeText.line("需要携带冲锋枪才能领取备弹。"))
		if int(smg.state.get("reserve", 0)) < 0:
			return _result(false, OfficeText.line("当前冲锋枪已有无限备弹。"))
		smg.state.reserve = int(smg.state.reserve) + Content.AMMO_PACK_ROUNDS
		run.items.erase(item.id)
		return _result(true, OfficeText.line("冲锋枪备弹 +%d。") % Content.AMMO_PACK_ROUNDS)
	if item.kind == "ammo":
		return _pickup_weapon_ammo(item, run)
	var redundant: bool = item.kind in ["blueprint", "element"] and not String(item.source_id).is_empty() \
		and knowledge_count(item.content_id, run, profile, false) >= Content.KNOWLEDGE_REQUIRED \
		and not profile.knowledge.get(item.content_id, {}).has(item.source_id) \
		and not run.discovered.get(item.content_id, {}).has(item.source_id)
	if redundant:
		_register(run.discovered, item.content_id, item.source_id)
		run.gold = int(run.gold) + Content.REDUNDANT_BLUEPRINT_GOLD
		run.ledger["income.redundant_blueprint"] = int(run.ledger.get("income.redundant_blueprint", 0)) + Content.REDUNDANT_BLUEPRINT_GOLD
		funds_changed.emit("redundant_blueprint", Content.REDUNDANT_BLUEPRINT_GOLD)
		run.items.erase(item.id)
		return _result(true, OfficeText.line("永久收藏已完成，重复碎片兑换 %d 金。") % Content.REDUNDANT_BLUEPRINT_GOLD)
	Pack.place(item, "bag", placement)
	_apply_device_entitlement(item, profile)
	if item.kind in KNOWLEDGE_KINDS and not String(item.source_id).is_empty():
		_register(run.discovered, item.content_id, item.source_id)
	if item.kind == "weapon_part" and Content.weapon_for_part(item.content_id) == "weapon.smg":
		_grant_trial(item, run, profile)
	return {"ok": true, "id": item.id, "message": OfficeText.line("已拾取 %s。") % Content.label(item.content_id)}


func _grant_trial(component: Dictionary, run: Dictionary, profile: Dictionary) -> void:
	var source := String(component.source_id)
	if source.is_empty() or run.trial_receipts.has(source):
		return
	var weapon := _owned_weapon(run, "weapon.smg")
	if weapon.is_empty() and run.equipped.has("2"):
		# A conflicting equipped weapon is untouched. The trial can be claimed by
		# freeing the slot and picking up this unclaimed source again.
		return
	run.trial_receipts[source] = true
	var unlimited := bool(profile.unlimited.get("weapon.smg", false))
	if weapon.is_empty():
		weapon = _create_item(run, "weapon.smg", "weapon", "equipped")
		weapon.state = _weapon_state(Content.SMG_MAGAZINE, -1 if unlimited else Content.TRIAL_AMMO)
		_equip(weapon, run, profile)
	elif int(weapon.state.get("reserve", 0)) >= 0:
		weapon.state.reserve = -1 if unlimited else int(weapon.state.reserve) + Content.TRIAL_AMMO


static func _weapon_for_ammo(ammo_id: String) -> String:
	for weapon_id: String in CombatRules.WEAPONS:
		if CombatRules.weapon_definition(weapon_id).get("ammo_item") == ammo_id:
			return weapon_id
	return ""


func _pickup_weapon_ammo(item: Dictionary, run: Dictionary) -> Dictionary:
	var weapon_id := _weapon_for_ammo(String(item.content_id))
	var weapon := get_item(run, String(run.equipped.get("2", "")))
	if weapon.get("content_id") != weapon_id:
		weapon = _owned_weapon(run, weapon_id)
	if weapon.is_empty():
		return _result(false, OfficeText.line("背包或副武器栏中没有对应武器。"))
	var reserve := int(weapon.state.get("reserve", 0))
	if reserve < 0:
		return _result(false, OfficeText.line("当前备弹无限"))
	var rounds := int(CombatRules.weapon_definition(weapon_id).ammo_pack)
	weapon.state.reserve = reserve + rounds
	run.items.erase(item.id)
	return _result(true, OfficeText.line("已为%s补充 %d 发备弹。") % [Content.label(weapon_id), rounds])


func _owned_weapon(run: Dictionary, content_id: String) -> Dictionary:
	for item: Dictionary in run.items.values():
		if item.kind == "weapon" and item.content_id == content_id and item.location in ["equipped", "bag"]:
			return item
	return {}


func _move_item(payload: Dictionary, run: Dictionary, profile: Dictionary) -> Dictionary:
	var area := String(payload.get("area", "bag"))
	var inventory: Dictionary = run.items
	if area == "warehouse" and run.get("phase", "") == "SHELTER":
		inventory = profile.warehouse
	elif area != "bag":
		return _result(false, OfficeText.line("请在安全屋整理仓库。"))
	var item: Dictionary = inventory.get(String(payload.get("id", "")), {})
	if item.is_empty() or item.location != area:
		return _result(false, OfficeText.line("该区域没有此物品。"))
	var cell := _grid_from(payload)
	var rotated := bool(payload.get("rotated", item.get("rotated", false)))
	if not Pack.can_place(inventory, area, item, cell, rotated):
		return _result(false, OfficeText.line("这些位置不可用或已被占用。"))
	var members: Array[Dictionary] = [item]
	if area == "bag" and bool(payload.get("stack", false)):
		members = Pack.stack_members(inventory, item)
	for member: Dictionary in members:
		Pack.place(member, area, {"grid": [cell.x, cell.y], "rotated": rotated})
	return _result(true, OfficeText.line("已整理物品。"))


func _expand_pack(payload: Dictionary, run: Dictionary) -> Dictionary:
	var item := get_item(run, String(payload.get("id", "")))
	if item.is_empty() or item.kind != "capacity":
		return _result(false, OfficeText.line("需要一件实体扩容格。"))
	if item.location == "capacity" and bool(payload.get("remove", false)):
		if not Pack.can_remove_expansion(run.items, item.id):
			return _result(false, OfficeText.line("先移走依赖这格的物品或扩容格。"))
		var placement := Pack.first_fit(run.items, "bag", item, item.id)
		if placement.is_empty():
			return _result(false, OfficeText.line("背包没有可收回扩容格的位置。"))
		Pack.place(item, "bag", placement)
		return _result(true, OfficeText.line("已收回扩容格。"))
	var cell := _grid_from(payload)
	if item.location != "bag" or not Pack.can_expand(run.items, cell):
		return _result(false, OfficeText.line("请拖到带「＋」的格子，背包最多 18 格。"))
	Pack.place(item, "capacity", {"grid": [cell.x, cell.y], "rotated": false})
	return _result(true, OfficeText.line("新增 1 格背包空间。"))


func _drop_item(payload: Dictionary, run: Dictionary) -> Dictionary:
	if String(run.get("phase", "")) != "FIELD":
		return _result(false, OfficeText.line("安全屋物品可存入仓库。"))
	var item := get_item(run, String(payload.get("id", "")))
	if item.is_empty() or item.content_id == "weapon.pistol" or not item.location in CARRIED_LOCATIONS:
		return _result(false, OfficeText.line("没有可丢下的物品。"))
	if item.location == "capacity" and not Pack.can_remove_expansion(run.items, item.id):
		return _result(false, OfficeText.line("请先清空这格及相连扩容格。"))
	var position: Array = payload.get("position", run.get("player", []))
	if not _valid_position(position) or not _near(run.get("player", []), position):
		return _result(false, OfficeText.line("落点不在附近。"))
	if item.location == "equipped":
		_remove_equipment(item.id, run)
	var members: Array[Dictionary] = [item]
	if bool(payload.get("stack", false)):
		members = Pack.stack_members(run.items, item)
	for member: Dictionary in members:
		Pack.move_to(member, "ground", position)
	return _result(true, OfficeText.line("已放下 %s。") % Content.label(item.content_id))


func _place_container(payload: Dictionary, run: Dictionary) -> Dictionary:
	var item := get_item(run, String(payload.get("id", "")))
	if String(run.get("phase", "")) != "FIELD" or item.is_empty() or item.kind != "capacity" or item.location != "bag":
		return _result(false, OfficeText.line("请在野外选择一个未安装的扩容格。"))
	var position: Array = payload.get("position", run.get("player", []))
	if not _valid_position(position) or not _near(run.get("player", []), position):
		return _result(false, OfficeText.line("落点不在附近。"))
	for other: Dictionary in run.items.values():
		if other.location == "container_ground" and _distance_squared(other.position, position) < 1.0:
			return _result(false, OfficeText.line("这里已有一个地面箱。"))
	Pack.move_to(item, "container_ground", position)
	return _result(true, OfficeText.line("已放置地面箱，可存放一件单格实物。"))


func _transfer_container(action: String, payload: Dictionary, run: Dictionary) -> Dictionary:
	var container := get_item(run, String(payload.get("container_id", "")))
	var item := get_item(run, String(payload.get("id", "")))
	if container.is_empty() or container.location != "container_ground" or item.is_empty() \
		or not _near(run.get("player", []), container.position):
		return _result(false, OfficeText.line("请靠近该地面箱。"))
	if action == "container_store":
		if item.location != "bag" or item.kind == "capacity" or Pack.dimensions(item) != Vector2i.ONE \
			or not _container_contents(run, container.id).is_empty():
			return _result(false, OfficeText.line("地面箱只能存放一件单格非容器物品。"))
		Pack.move_to(item, "container")
		item.container_id = container.id
		return _result(true, OfficeText.line("已存进地面箱。"))
	if item.location != "container" or item.container_id != container.id:
		return _result(false, OfficeText.line("该物品不在地面箱里。"))
	var placement := Pack.first_fit(run.items, "bag", item)
	if placement.is_empty():
		return _result(false, OfficeText.line("背包已满。"))
	Pack.place(item, "bag", placement)
	return _result(true, OfficeText.line("已取回 %s。") % Content.label(item.content_id))


func _container_contents(run: Dictionary, id: String) -> Array[Dictionary]:
	var contents: Array[Dictionary] = []
	for item: Dictionary in run.items.values():
		if item.location == "container" and item.get("container_id", "") == id and Content.item_available(item):
			contents.append(item)
	return contents


func _shelter_command(action: String, payload: Dictionary, run: Dictionary, profile: Dictionary) -> Dictionary:
	var id := String(payload.get("id", ""))
	var item := _shelter_item(id, run, profile)
	if not Content.item_available(item):
		item = {}
	match action:
		"item_take":
			if item.is_empty() or item.location != "warehouse":
				return _result(false, OfficeText.line("请先将暂存实物整理入库。"))
			var placement := _shelter_placement(run.items, "bag", item, payload)
			if placement.is_empty():
				return _result(false, OfficeText.line("背包装不下这件物品。"))
			_rescale_building(item, run)
			profile.warehouse.erase(id)
			Pack.place(item, "bag", placement)
			run.items[id] = item
		"item_store":
			if item.is_empty() or item.content_id == "weapon.pistol" or not item.location in ["bag", "equipped", "capacity", "staging"]:
				return _result(false, OfficeText.line("这件物品不能入库。"))
			if item.location == "capacity" and not Pack.can_remove_expansion(run.items, id):
				return _result(false, OfficeText.line("请先清空扩容格。"))
			var members: Array[Dictionary] = [item]
			if payload.get("stack", false):
				members = Pack.stack_members(run.items, item)
			var reserved: Dictionary = profile.warehouse.duplicate()
			var placements: Array[Dictionary] = []
			for index: int in members.size():
				var member := members[index]
				var placement := _shelter_placement(reserved, "warehouse", member, payload if index == 0 else {})
				if placement.is_empty():
					return _result(false, OfficeText.line("仓库没有合适的空位。"))
				var reservation := member.duplicate()
				Pack.place(reservation, "warehouse", placement)
				reserved[member.id] = reservation
				placements.append(placement)
			for index: int in members.size():
				var member := members[index]
				if member.location == "equipped":
					_remove_equipment(member.id, run)
				run.items.erase(member.id)
				profile.staging.erase(member.id)
				Pack.place(member, "warehouse", placements[index])
				profile.warehouse[member.id] = member
		"item_discard":
			if not bool(payload.get("confirm", false)) or item.is_empty() or not item.location in ["warehouse", "staging"]:
				return _result(false, OfficeText.line("请确认处置仓库或暂存实物。"))
			profile.warehouse.erase(id)
			profile.staging.erase(id)
		"shelter_heal":
			if float(run.hp) >= float(run.max_hp) or int(run.gold) < Content.SHELTER_HEAL_COST:
				return _result(false, OfficeText.line("需要受伤且持有 5 金。"))
			run.hp = minf(float(run.max_hp), float(run.hp) + float(run.max_hp) * Content.SHELTER_HEAL_FRACTION)
			_spend(run, "shelter.heal", Content.SHELTER_HEAL_COST)
			return _result(true, OfficeText.line("已治疗。"))
		"shelter_repair":
			if item.is_empty() or not Content.BUILDING_COSTS.has(item.kind):
				return _result(false, OfficeText.line("请选择一张建筑卡。"))
			var cost := repair_price(item)
			if cost == 0 or int(run.gold) < cost:
				return _result(false, OfficeText.line("无需整修或金币不足。"))
			item.state.hp = item.state.max_hp
			item.state.high_hp = item.state.get("high_max", 0.0)
			_spend(run, "shelter.repair", cost)
			return _result(true, OfficeText.line("已整修 %s。") % Content.label(item.content_id))
		"shelter_upgrade_weapon":
			return _research_weapon(String(payload.get("weapon", "weapon.smg")), run, profile)
	return _result(true, OfficeText.line("已更新物品归属。"))


func _shelter_placement(inventory: Dictionary, area: String, item: Dictionary, payload: Dictionary) -> Dictionary:
	if not payload.has("x") or not payload.has("y"):
		return Pack.first_fit(inventory, area, item)
	var cell := _grid_from(payload)
	var rotated := bool(payload.get("rotated", item.get("rotated", false)))
	if not Pack.can_place(inventory, area, item, cell, rotated):
		return {}
	return {"grid": [cell.x, cell.y], "rotated": rotated}


func _research_weapon(weapon_id: String, run: Dictionary, profile: Dictionary) -> Dictionary:
	var parts := Content.weapon_parts(weapon_id)
	if parts.is_empty():
		return _result(false, OfficeText.line("该设备没有永久备弹研究。"))
	if bool(profile.unlimited.get(weapon_id, false)):
		# The former browser edition may issue its original smartphone once.
		if weapon_id != "weapon.smg" or not bool(profile.get("legacy_smg_claim", false)):
			return _result(false, OfficeText.line("%s已完成永久备弹研究。") % Content.label(weapon_id))
		if run.equipped.has("2"):
			return _result(false, OfficeText.line("请先腾出副武器位。"))
		var legacy := _create_item(run, "weapon.smg", "weapon", "equipped")
		legacy.state = _weapon_state(Content.SMG_MAGAZINE, -1)
		_equip(legacy, run, profile)
		profile.legacy_smg_claim = false
		return _result(true, OfficeText.line("已领取旧版冲锋枪，备弹无限。"))
	for part: String in parts:
		if not Content.part_archived(profile, part):
			return _result(false, OfficeText.line("请先归档%s的三种组件。") % Content.label(weapon_id))
	profile.unlimited[weapon_id] = true
	for inventory: Dictionary in [run.items, profile.warehouse, profile.staging]:
		for item: Dictionary in inventory.values():
			if item.get("content_id") == weapon_id:
				_apply_device_entitlement(item, profile)
	return _result(true, OfficeText.line("%s已获得永久无限备弹，仍需正常装填。") % Content.label(weapon_id))


func _apply_device_entitlement(item: Dictionary, profile: Dictionary) -> void:
	var weapon_id := String(item.get("content_id", ""))
	if item.get("kind") == "weapon" and Content.WEAPON_RESEARCH.has(weapon_id) \
			and bool(profile.get("unlimited", {}).get(weapon_id, false)):
		item.state.reserve = -1


func _equip_item(id: String, run: Dictionary, profile: Dictionary) -> Dictionary:
	var item := get_item(run, id)
	if item.is_empty() or item.kind != "weapon" or item.location != "bag":
		return _result(false, OfficeText.line("请选择背包里的武器。"))
	if run.equipped.has("2"):
		return _result(false, OfficeText.line("请先卸下当前副武器。"))
	_equip(item, run, profile)
	return _result(true, OfficeText.line("已装备 %s。") % Content.label(item.content_id))


func _unequip_item(slot: String, run: Dictionary) -> Dictionary:
	if slot != "2" or not run.equipped.has(slot):
		return _result(false, OfficeText.line("主武器保持装备。"))
	var item := get_item(run, run.equipped[slot])
	var placement := Pack.first_fit(run.items, "bag", item)
	if placement.is_empty():
		return _result(false, OfficeText.line("背包装不下副武器。"))
	_remove_equipment(item.id, run)
	Pack.place(item, "bag", placement)
	return _result(true, OfficeText.line("副武器已放进背包。"))


func _equip(item: Dictionary, run: Dictionary, profile: Dictionary) -> void:
	_apply_device_entitlement(item, profile)
	Pack.move_to(item, "equipped")
	run.equipped["2"] = item.id


func _remove_equipment(id: String, run: Dictionary) -> void:
	if run.equipped.get("2", "") == id:
		run.equipped.erase("2")
		run.weapon_slot = 1
		run.weapon = "weapon.pistol"


func _rescale_building(item: Dictionary, run: Dictionary) -> void:
	if item.kind != "wall" or item.state.get("expedition_id", "") == run.get("expedition_id", ""):
		return
	var state: Dictionary = item.state
	var base_hp := float(state.get("wall_base_hp", CombatRules.LEGACY_WALL_HP))
	var old_max := maxf(1.0, float(state.get("max_hp", base_hp)))
	var new_max := base_hp + CombatRules.WALL_HP_PER_LEVEL * int(run.stats.wall)
	var old_high_max := float(state.get("high_max", old_max * CombatRules.HIGHLAND_MULTIPLIER))
	var new_high_max := new_max * CombatRules.HIGHLAND_MULTIPLIER
	state.hp = new_max * clampf(float(state.get("hp", old_max)) / old_max, 0.0, 1.0)
	state.max_hp = new_max
	state.high_hp = new_high_max * clampf(float(state.get("high_hp", old_high_max)) / maxf(old_high_max, 0.01), 0.0, 1.0)
	state.high_max = new_high_max
	state.expedition_id = run.get("expedition_id", "")


func _shelter_item(id: String, run: Dictionary, profile: Dictionary) -> Dictionary:
	return profile.warehouse.get(id, profile.staging.get(id, get_item(run, id)))


func _create_item(run: Dictionary, content_id: String, kind: String, location: String, position: Array = []) -> Dictionary:
	var id := _next_id(run)
	var item := _make_item(id, content_id, id, location, kind)
	item.position = position.duplicate()
	run.items[id] = item
	return item


func _make_item(id: String, content_id: String, source: String, location: String, kind: String = "") -> Dictionary:
	var item_kind := Content.kind_for(content_id) if kind.is_empty() else kind
	var state := {}
	if item_kind == "weapon" and content_id not in ["weapon.pistol", "weapon.smg"]:
		var definition := CombatRules.weapon_definition(content_id)
		if not definition.is_empty():
			state = _weapon_state(int(definition.magazine), int(definition.reserve))
	return {"id": id, "content_id": content_id, "kind": item_kind,
		"source_id": source, "location": location, "position": [], "state": state, "rarity": 1, "rotated": false}


func _next_id(run: Dictionary) -> String:
	run.item_sequence = int(run.item_sequence) + 1
	return "%s.item.%d" % [String(run.get("expedition_id", "expedition.local")), int(run.item_sequence)]


func _weapon_state(ammo: int, reserve: int) -> Dictionary:
	return {"ammo": ammo, "reserve": reserve, "reload_until": 0, "shot_until": 0, "heat": 0.0}


func _register(knowledge: Dictionary, content_id: String, source: String) -> void:
	if not knowledge.has(content_id):
		knowledge[content_id] = {}
	knowledge[content_id][source] = true


func _pool(payload: Dictionary) -> String:
	var pool := String(payload.get("pool", ""))
	if pool == "defense":
		return "tower"
	if pool == "personal":
		return "player"
	return pool


func _spend(run: Dictionary, category: String, amount: int) -> void:
	run.gold = int(run.gold) - amount
	run.ledger[category] = int(run.ledger.get(category, 0)) + amount
	var source := category
	if category.begins_with("research.") or category.begins_with("craft."):
		source = category.get_slice(".", 0)
	funds_changed.emit(source, -amount)


func _grid_from(payload: Dictionary) -> Vector2i:
	return Vector2i(int(payload.get("x", -1)), int(payload.get("y", -1)))


func _near(from: Array, to: Array) -> bool:
	return _valid_position(from) and _valid_position(to) and absf(float(from[1]) - float(to[1])) <= MAX_NEAR_HEIGHT \
		and _distance_squared(from, to) <= COLLECT_DISTANCE * COLLECT_DISTANCE


func _distance_squared(from: Array, to: Array) -> float:
	var dx := float(from[0]) - float(to[0])
	var dz := float(from[2]) - float(to[2])
	return dx * dx + dz * dz


func _valid_position(position: Variant) -> bool:
	if not position is Array or position.size() != 3:
		return false
	for coordinate: Variant in position:
		if not (coordinate is int or coordinate is float) or not is_finite(float(coordinate)):
			return false
	return true


func _result(ok: bool, message: String) -> Dictionary:
	return {"ok": ok, "message": message}
