extends RefCounted

const OfficeText := preload("res://scripts/ui/office_text.gd")

const Content := preload("res://scripts/progression/progression_content.gd")
const Growth := preload("res://scripts/progression/progression.gd")
const Pack := preload("res://scripts/inventory/pack_grid.gd")


func convert(source: Dictionary) -> Dictionary:
	if not _v1(source):
		return _error(OfficeText.line("网页档案版本不兼容。"), "unsupported_version")
	var legacy: Variant = source
	var pending: Variant = []
	match String(source.get("recordType", "")):
		"estd-web-profile-export":
			legacy = source.get("profile")
			pending = source.get("pending", [])
		"r2-profile":
			pass
		"r2-pending":
			legacy = source.get("history")
			pending = [source]
		_:
			return _error(OfficeText.line("无法识别此网页档案。"))
	if not legacy is Dictionary or not pending is Array:
		return _error(OfficeText.line("网页档案或待归档回执损坏。"))
	var converted := _convert_profile(legacy, pending)
	if not converted.ok:
		return converted
	var profile: Dictionary = converted.profile
	var run := {
		"expedition_id": "expedition." + Crypto.new().generate_random_bytes(12).hex_encode(),
		"seed": randi(), "tier": 1, "map_serial": 0, "tick": 0, "gold": 0,
		"weapon": "weapon.pistol", "player": [0, 0, 0], "aim": [0, 0, 0], "hit_tick": -1,
		"phase": "SHELTER", "summary": OfficeText.line("网页收藏已迁移 · 本次原生远征从第一阶开始"),
	}
	var growth := Growth.new()
	growth.setup(run, profile)
	if not _restore_items(source.get("portableItems", []), profile):
		return _error(OfficeText.line("网页实体物品记录损坏。"))
	if not _restore_research(source.get("paidResearch", {}), run):
		return _error(OfficeText.line("已付费研究记录损坏。"))
	var message := OfficeText.line("导入网页收藏和已确认回执，进入安全屋准备新远征。")
	if source.get("activeRun") != null:
		message += OfficeText.line("旧战局仍保存在导入原件，请用原网页版本继续。")
		run.summary += OfficeText.line(" · 旧战局请在网页端恢复")
	return {"ok": true, "kind": "web", "data": {"profile": profile, "run": run, "phase": "SHELTER",
		"world": {}, "combat": {}, "events": {}}, "message": message}


func _convert_profile(old: Dictionary, pending: Array) -> Dictionary:
	if not _v1(old):
		return _error(OfficeText.line("网页档案版本不兼容。"), "unsupported_version")
	var id := String(old.get("profileId", ""))
	var archive: Variant = old.get("archive")
	var receipts: Variant = old.get("receipts")
	if old.get("recordType") != "r2-profile" or not id.begins_with("profile.") or not archive is Dictionary or not receipts is Array:
		return _error(OfficeText.line("网页档案结构损坏。"))
	var permanent: Variant = archive.get("profile")
	if not permanent is Dictionary or not _v1(archive) or not _v1(permanent):
		return _error(OfficeText.line("网页收藏版本不兼容。"), "unsupported_version")
	var progress: Variant = permanent.get("progress")
	var settlements: Variant = archive.get("settlements")
	if archive.get("recordType") != "archive" or permanent.get("recordType") != "permanent-profile" \
		or not _valid_discovery(progress) or not settlements is Array:
		return _error(OfficeText.line("网页收藏结构损坏。"))
	var profile := {"profile_id": id, "legacy_forms": {}, "unlimited": {}, "knowledge": {}, "receipts": {},
		"warehouse": {}, "staging": {}}
	var settlement_ids := {}
	for record: Variant in settlements:
		if not record is Dictionary or not _v1(record) or record.get("recordType") != "settlement" \
			or record.get("outcome") != "success" or record.get("archiveCommitted") != true:
			return _error(OfficeText.line("网页归档回执损坏。"))
		var run_id := String(record.get("runId", ""))
		if not run_id.begins_with("run.") or settlement_ids.has(run_id):
			return _error(OfficeText.line("网页归档回执编号发生冲突。"))
		settlement_ids[run_id] = true
	for receipt: Variant in receipts:
		if not _valid_increment(receipt):
			return _error(OfficeText.line("网页收获记录损坏。"))
		var run_id := String(receipt.runId)
		if not settlement_ids.erase(run_id):
			return _error(OfficeText.line("网页收获记录与归档回执不一致。"))
		_store_receipt(profile, receipt)
	if not settlement_ids.is_empty():
		return _error(OfficeText.line("网页档案缺少已确认的收获记录。"))
	_merge_discovery(profile, progress, id)
	if "weapon.smg" in progress.unlockedContentIds:
		profile.unlimited["weapon.smg"] = true
		profile.legacy_smg_claim = true
	for packet: Variant in pending:
		var recovered := _recover_pending(profile, packet)
		if not recovered.ok:
			return recovered
	if _has_all_parts(profile):
		# A complete qualifying legacy collection granted this permanently.
		profile.unlimited["weapon.smg"] = true
		profile.legacy_smg_claim = true
	return {"ok": true, "profile": profile}


func _recover_pending(profile: Dictionary, packet: Variant) -> Dictionary:
	if not packet is Dictionary or not _v1(packet) or packet.get("recordType") != "r2-pending" \
		or packet.get("outcome") != "success" or packet.get("profileId") != profile.profile_id:
		return _error(OfficeText.line("待归档回执与此网页档案不一致。"))
	var increment: Variant = packet.get("increment")
	var history: Variant = packet.get("history")
	if not history is Dictionary or not _v1(history) or history.get("recordType") != "r2-profile" \
		or history.get("profileId") != profile.profile_id or not _valid_increment(increment):
		return _error(OfficeText.line("待归档回执缺少有效的收获记录。"))
	var run_id := String(increment.runId)
	var previous: Dictionary = profile.receipts.get(run_id, {})
	if not previous.is_empty():
		if JSON.stringify(previous.discovered) != JSON.stringify(increment.discovered):
			return _error(OfficeText.line("同一网页回执出现不同的收获记录，原件已保留。"))
		return {"ok": true}
	_merge_discovery(profile, increment.discovered, run_id)
	_store_receipt(profile, increment)
	return {"ok": true}


func _store_receipt(profile: Dictionary, receipt: Dictionary) -> void:
	var id := String(receipt.runId)
	profile.receipts[id] = {"id": id, "expedition_id": id, "origin": "web", "discovered": receipt.discovered.duplicate(true)}


func _merge_discovery(profile: Dictionary, discovered: Dictionary, source_id: String) -> void:
	for component: String in discovered.blueprintIds:
		_add_source(profile, component, "web.%s.%s" % [source_id, component])
	for card: String in discovered.cardPoolEligibilityIds:
		if Content.FORMS.has(card):
			profile.legacy_forms[card] = true
	for fragment: Dictionary in discovered.elementFragments:
		for index: int in range(int(fragment.count)):
			_add_source(profile, fragment.elementId, "web.%s.%s.%d" % [source_id, fragment.elementId, index])


func _add_source(profile: Dictionary, id: String, source: String) -> void:
	if not profile.knowledge.has(id):
		profile.knowledge[id] = {}
	profile.knowledge[id][source] = true


func _has_all_parts(profile: Dictionary) -> bool:
	for component: String in Content.WEAPON_PARTS:
		if not profile.knowledge.has(component):
			return false
	return true


func _valid_discovery(data: Variant) -> bool:
	if not data is Dictionary:
		return false
	var blueprints: Variant = data.get("blueprintIds")
	var cards: Variant = data.get("cardPoolEligibilityIds")
	var fragments: Variant = data.get("elementFragments")
	var unlocked: Variant = data.get("unlockedContentIds")
	if not blueprints is Array or not cards is Array or not fragments is Array or not unlocked is Array:
		return false
	for component: Variant in blueprints:
		if not component is String or not component in Content.WEAPON_PARTS:
			return false
	for card: Variant in cards:
		if not card is String or (not Content.FORMS.has(card) and not card in Content.ELEMENTS):
			return false
	var seen := {}
	for fragment: Variant in fragments:
		if not fragment is Dictionary or not fragment.get("elementId") in Content.ELEMENTS:
			return false
		var count: Variant = fragment.get("count")
		if not (count is int or count is float) or float(count) != floorf(float(count)) or not float(count) in [0.0, 1.0, 2.0, 3.0, 4.0] \
			or seen.has(fragment.elementId):
			return false
		seen[fragment.elementId] = true
	for id: Variant in unlocked:
		if not id is String or (id != "weapon.smg" and not Content.FORMS.has(id)):
			return false
	return true


func _valid_increment(data: Variant) -> bool:
	return data is Dictionary and _v1(data) and data.get("recordType") == "run-increment" \
		and String(data.get("runId", "")).begins_with("run.") and _valid_discovery(data.get("discovered"))


func _v1(record: Dictionary) -> bool:
	return record.get("schemaVersion") == 1


func _restore_items(rows: Variant, profile: Dictionary) -> bool:
	if not rows is Array:
		return false
	for item: Variant in rows:
		if not item is Dictionary or not item.get("id") is String or not item.get("content_id") is String \
			or not item.get("state") is Dictionary or not item.get("kind") is String:
			return false
		if item.id.is_empty() or Content.kind_for(item.content_id).is_empty() or item.content_id == "weapon.pistol" \
			or profile.warehouse.has(item.id) or profile.staging.has(item.id):
			return false
		var copy: Dictionary = item.duplicate(true)
		copy.source_id = String(copy.get("source_id", copy.id))
		if copy.content_id == "weapon.smg" and bool(profile.unlimited.get("weapon.smg", false)):
			copy.state.reserve = -1
			profile.legacy_smg_claim = false
		var placement := Pack.first_fit(profile.warehouse, "warehouse", copy)
		if placement.is_empty():
			Pack.move_to(copy, "staging")
			profile.staging[copy.id] = copy
		else:
			Pack.place(copy, "warehouse", placement)
			profile.warehouse[copy.id] = copy
	return true


func _restore_research(paid: Variant, run: Dictionary) -> bool:
	if not paid is Dictionary:
		return false
	for pool: Variant in paid:
		if not Content.POOLS.has(pool) or not paid[pool] is Dictionary:
			return false
		var record: Dictionary = paid[pool]
		var choices: Variant = record.get("candidates")
		if not choices is Array or choices.is_empty() or choices.size() > 3 or int(record.get("paid", 0)) <= 0:
			return false
		var state: Dictionary = run.research.pools[pool]
		for candidate: Variant in choices:
			var id := String(candidate.get("id", "") if candidate is Dictionary else candidate)
			if Content.RESEARCH.has(id) and not String(Content.RESEARCH[id].stat).is_empty():
				state.pending.append({"id": id, "direction": Content.RESEARCH[id].direction})
			elif Content.FORMS.has(id) or Content.kind_for(id) == "module":
				state.pending.append({"id": id, "direction": "legacy", "content_id": id, "count": 1})
			else:
				return false
		state.paid = int(record.paid)
		state.purchases = maxi(1, int(record.get("purchases", 1)))
	return true


func _error(message: String, code: String = "corrupt") -> Dictionary:
	return {"ok": false, "code": code, "message": message}
