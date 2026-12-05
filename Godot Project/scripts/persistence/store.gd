extends RefCounted

const OfficeText := preload("res://scripts/ui/office_text.gd")

const Lock := preload("res://scripts/persistence/profile_lock.gd")
const WebImport := preload("res://scripts/persistence/web_import.gd")
const Pack := preload("res://scripts/inventory/pack_grid.gd")
const Content := preload("res://scripts/progression/progression_content.gd")
const World := preload("res://scripts/world/world.gd")
const Combat := preload("res://scripts/combat/combat.gd")
const Evacuation := preload("res://scripts/core/evacuation.gd")

const SCHEMA_VERSION := 1
const CONTENT_VERSION := "estd-native.1"
const RECORD_TYPE := "estd-native-profile"
const MAX_FILE_BYTES := 32 * 1024 * 1024
const SLOTS := ["profile-a.json", "profile-b.json"]
const PHASES := ["SHELTER", "FIELD", "RESULT", "ARRIVAL", "EXTRACT_COMMIT_PENDING", "TRANSIT_COMMIT_PENDING", "DEATH_COMMIT_PENDING"]
const TRANSITION_OUTCOMES := {"EXTRACT_COMMIT_PENDING": "SHELTER", "TRANSIT_COMMIT_PENDING": "ARRIVAL", "DEATH_COMMIT_PENDING": "RESULT"}
const LIVE_LOCATIONS := ["bag", "capacity", "equipped", "ground", "deployed", "container", "container_ground", "carried", "stolen"]

var _folder: String
var _lock := Lock.new()
var _profile_id := ""
var _validated_hashes: Array[String] = []
var _writer: Thread
var _active_write: Dictionary
var _queued_write: Dictionary
var _field_result: Dictionary
var _transition_result: Dictionary
var _transition: Dictionary
var _pending_revision := 0
var _closed_field_maps: Dictionary


func _init(folder: String = "user://profiles/v1") -> void:
	_folder = folder.trim_suffix("/")


func open_profile() -> Dictionary:
	if _transition_busy():
		return _transition_wait()
	poll_field_write(true)
	if DirAccess.make_dir_recursive_absolute(_folder) != OK:
		return _error(OfficeText.line("无法打开本机档案目录。"), "unavailable")
	if not _lock.acquire(_folder.path_join("writer.lock")):
		return _error(OfficeText.line("此档案正在另一个游戏窗口使用。"), "locked")
	var existing := _latest()
	if existing.ok:
		_profile_id = String(existing.data.profile.profile_id)
		if _transition.is_empty():
			_track_saved_phase(existing.data, int(existing.revision))
	elif _profile_id.is_empty():
		_profile_id = "profile." + _nonce()
	return {"ok": true, "writable": true, "profile_id": _profile_id}


func close_profile() -> void:
	_pump_writes(true)
	_lock.release()
	_field_result = {}
	_transition_result = {}
	_transition = {}
	_pending_revision = 0
	_closed_field_maps.clear()


func load_state() -> Dictionary:
	if _transition_busy():
		return _transition_wait()
	poll_field_write(true)
	var current := _latest()
	if not current.ok:
		return current
	var stored: Dictionary = current.data
	return {"ok": true, "data": stored, "revision": int(current.revision),
		"recovered": bool(current.get("recovered", false)), "message": String(current.get("message", ""))}


func save_state(data: Dictionary) -> Dictionary:
	if not _transition.is_empty() or _transition_busy():
		return _transition_wait()
	if data.get("phase") == "FIELD" and _map_is_closed(data):
		return _error(OfficeText.line("此前线地图已结算，无法写入旧检查点。"), "conflict")
	poll_field_write(true)
	return _commit(data, false)


func field_write_pending() -> bool:
	return _writer != null and not _active_write.terminal


# The caller hands off an independent copy from one simulation tick.
func enqueue_field(data: Dictionary) -> Dictionary:
	if not _transition.is_empty() or _transition_busy():
		return _transition_wait()
	if data.get("phase") != "FIELD" or _map_is_closed(data):
		return _error(OfficeText.line("此前线地图已结算或阶段无效。"), "conflict")
	return _queue_write({"data": data, "raw_combat": true, "terminal": false, "expected": {}})


# Both calls take independent snapshots. An outcome must follow a durable pending revision.
func enqueue_transition(data: Dictionary, raw_combat: bool = false) -> Dictionary:
	if _transition_busy():
		return _transition_wait()
	if not data.get("run") is Dictionary or not data.get("profile") is Dictionary:
		return _error(OfficeText.line("转场档案缺少远征或收藏数据。"), "corrupt")
	var phase := String(data.get("phase", ""))
	var identity := _snapshot_identity(data)
	var expected: Dictionary = {}
	if TRANSITION_OUTCOMES.has(phase):
		if (not _transition.is_empty() and (_transition.phase != phase or _transition.identity != identity)) \
				or (data.run.get("pending_from", "FIELD") == "FIELD" and _map_is_closed(data)):
			return _error(OfficeText.line("转场与当前远征或地图不匹配。"), "conflict")
		_transition = {"phase": phase, "identity": identity}
	else:
		if _pending_revision <= 0 or _transition.identity != identity or TRANSITION_OUTCOMES[_transition.phase] != phase:
			return _error(OfficeText.line("需要先提交此远征的转场记录。"), "conflict")
		expected = {"revision": _pending_revision, "phase": _transition.phase}
	# Let the current disk write finish, then write this transition before any newer request.
	_queued_write = {}
	_field_result = {}
	return _queue_write({"data": data, "raw_combat": raw_combat, "terminal": true, "expected": expected})


func poll_field_write(wait: bool = false) -> Dictionary:
	_pump_writes(wait, true)
	var completed := _field_result
	_field_result = {}
	return completed


func poll_transition_write(wait: bool = false) -> Dictionary:
	_pump_writes(wait)
	var completed := _transition_result
	_transition_result = {}
	return completed


func _queue_write(request: Dictionary) -> Dictionary:
	if _writer != null:
		_queued_write = request
		return {"ok": true}
	return _start_write(request)


func _start_write(request: Dictionary) -> Dictionary:
	var writer := Thread.new()
	if writer.start(_commit_snapshot.bind(request.data, request.raw_combat, request.expected)) != OK:
		return _error(OfficeText.line("无法启动存档写入，请重试。"), "unavailable")
	_active_write = request
	_writer = writer
	return {"ok": true}


func _commit_snapshot(data: Dictionary, raw_combat: bool, expected: Dictionary) -> Dictionary:
	if raw_combat:
		if not data.get("combat") is Dictionary:
			return _error(OfficeText.line("档案缺少战斗数据。"), "corrupt")
		data.combat = Combat.pack(data.combat)
	return _commit(data, false, expected)


func _pump_writes(wait: bool, field_only: bool = false) -> void:
	while _writer != null and (not _writer.is_alive() or (wait and (not field_only or not _active_write.terminal))):
		var outcome: Variant = _writer.wait_to_finish()
		_writer = null
		var completed: Dictionary = outcome if outcome is Dictionary else _error(OfficeText.line("存档写入中断。"), "write_failed")
		_finish_write(_active_write, completed)
		_active_write = {}
		if not _queued_write.is_empty():
			var next := _queued_write
			_queued_write = {}
			var started := _start_write(next)
			if not started.ok:
				_finish_write(next, started)


func _finish_write(request: Dictionary, completed: Dictionary) -> void:
	var data: Dictionary = request.data
	if completed.ok:
		completed.data = data
	if request.terminal:
		_transition_result = completed
		if completed.ok:
			_track_saved_phase(data, int(completed.revision))
	elif _transition.is_empty():
		_field_result = completed


func _transition_busy() -> bool:
	return (_writer != null and _active_write.terminal) or _queued_write.get("terminal", false) or not _transition_result.is_empty()


func _transition_wait() -> Dictionary:
	return _error(OfficeText.line("转场存档仍待完成，请稍后重试。"), "transition_pending")


func _snapshot_identity(data: Dictionary) -> Array[String]:
	return [String(data.profile.get("profile_id", "")), String(data.run.get("expedition_id", "")), String(data.run.get("map_instance_id", ""))]


func _map_is_closed(data: Dictionary) -> bool:
	var run: Variant = data.get("run")
	return run is Dictionary and _closed_field_maps.has(run.get("map_instance_id"))


func _track_saved_phase(data: Dictionary, revision: int) -> void:
	var phase: String = data.phase
	if TRANSITION_OUTCOMES.has(phase):
		_transition = {"phase": phase, "identity": _snapshot_identity(data)}
		_pending_revision = revision
	elif phase != "FIELD":
		var map_id := String(data.run.get("map_instance_id", ""))
		if not map_id.is_empty():
			_closed_field_maps[map_id] = true
		_transition = {}
		_pending_revision = 0


func export_state(path: String, data: Dictionary) -> Dictionary:
	if _transition_busy():
		return _transition_wait()
	poll_field_write(true)
	if not _valid_export_path(path):
		return _error(OfficeText.line("请选择档案目录以外的 JSON 文件。"), "invalid_path")
	if FileAccess.file_exists(path) or DirAccess.dir_exists_absolute(path):
		return _error(OfficeText.line("该文件已存在，请选择新文件名。"), "exists")
	var validation := _validate(data)
	if not validation.ok:
		return validation
	var raw := _encode(data, 1)
	if not _write_verified(path, raw):
		return _error(OfficeText.line("导出失败，原档案仍保留。"), "write_failed")
	return {"ok": true, "message": OfficeText.line("完整档案已导出。")}


func inspect_import(path: String) -> Dictionary:
	if _transition_busy():
		return _transition_wait()
	poll_field_write(true)
	var read := _read_raw(path)
	if not read.ok:
		return read
	var raw := String(read.raw)
	var inspection := _inspect_bytes(raw)
	if not inspection.ok:
		return inspection
	var data: Dictionary = inspection.data
	return {"ok": true, "kind": inspection.kind, "source_raw": raw, "digest": raw.sha256_text(),
		"profile_id": data.profile.profile_id, "phase": data.phase, "message": inspection.message,
		"warehouse_count": data.profile.get("warehouse", {}).values().filter(Content.item_available).size(),
		"staging_count": data.profile.get("staging", {}).values().filter(Content.item_available).size()}


func install_import(inspection: Dictionary) -> Dictionary:
	if not _transition.is_empty() or _transition_busy():
		return _transition_wait()
	poll_field_write(true)
	if not _lock.owned():
		return _error(OfficeText.line("档案只读，无法导入。"), "locked")
	if not inspection.get("ok", false) or not inspection.get("source_raw") is String:
		return _error(OfficeText.line("请先预览有效的档案文件。"), "corrupt")
	var raw := String(inspection.source_raw)
	var digest := raw.sha256_text()
	if digest != String(inspection.get("digest", "")):
		return _error(OfficeText.line("待导入档案与预览不一致。"), "conflict")
	var current := _latest()
	if not current.ok and current.code != "missing":
		return current
	if current.ok and current.data.profile.get("import_digests", {}).has(digest):
		return {"ok": true, "already_imported": true, "data": current.data, "message": OfficeText.line("此档案已导入，保留当前进度。")}
	var converted := _inspect_bytes(raw)
	if not converted.ok:
		return converted
	var target: Dictionary = converted.data
	if current.ok:
		var old_raw := String(current.raw)
		if not _store_recovery("native", old_raw):
			return _error(OfficeText.line("无法建立当前档案的恢复副本，导入已暂停。"), "write_failed")
	if not _store_recovery(String(converted.kind), raw):
		return _error(OfficeText.line("无法保留导入原件，导入已暂停。"), "write_failed")
	if not target.profile.has("import_digests"):
		target.profile.import_digests = {}
	target.profile.import_digests[digest] = true
	var committed := _commit(target, true)
	if not committed.ok:
		return committed
	_closed_field_maps.clear()
	_track_saved_phase(target, int(committed.revision))
	return {"ok": true, "already_imported": false, "data": target, "message": String(converted.message)}


func _commit(data: Dictionary, replace_profile: bool, expected: Dictionary = {}) -> Dictionary:
	if not _lock.owned():
		return _error(OfficeText.line("档案只读，未进行写入。"), "locked")
	var validation := _validate(data, replace_profile)
	if not validation.ok:
		return validation
	var id := String(data.profile.profile_id)
	if not replace_profile and id != _profile_id:
		return _error(OfficeText.line("当前档案编号已改变。"), "conflict")
	var current := _latest()
	if not current.ok and current.code != "missing":
		return current
	if not expected.is_empty() and (not current.ok or current.revision != expected.revision \
			or current.data.phase != expected.phase or _snapshot_identity(current.data) != _snapshot_identity(data)):
		return _error(OfficeText.line("转场存档已改变，未提交结算。"), "conflict")
	var slot := 0
	var revision := 1
	if current.ok:
		slot = 1 - int(current.slot)
		revision = int(current.revision) + 1
	var path := _folder.path_join(SLOTS[slot])
	var raw := _encode(data, revision)
	var written_header: Dictionary = _parse_json(raw)
	_remember_validated(written_header.sha256)
	var pending_path := _folder.path_join("write.%s.tmp" % _nonce())
	var wrote := _write_bytes(pending_path, raw)
	if not wrote:
		return _error(OfficeText.line("无法写入存档临时文件，已保留最近一次存档。"), "write_failed")
	var readback := _read_candidate(pending_path)
	if not readback.ok or readback.revision != revision or readback.raw != raw:
		return _error(OfficeText.line("存档临时校验失败，已保留最近一次存档。"), "write_failed")
	if not _lock.owned() or DirAccess.rename_absolute(pending_path, path) != OK:
		return _error(OfficeText.line("存档提交失败，已保留最近一次存档。"), "write_failed")
	# The unchanged alternate slot stays readable throughout the commit.
	_profile_id = id
	return {"ok": true, "revision": revision, "message": OfficeText.line("已保存。")}


func _latest() -> Dictionary:
	var latest := _error(OfficeText.line("暂无本机档案。"), "missing")
	var invalid := false
	for index: int in range(SLOTS.size()):
		var candidate := _read_candidate(_folder.path_join(SLOTS[index]))
		if not candidate.ok:
			if candidate.code == "unsupported_version":
				return candidate
			invalid = invalid or candidate.code != "missing"
			continue
		if latest.ok and candidate.revision == latest.revision and candidate.raw != latest.raw:
			return _error(OfficeText.line("两个存档副本的提交序号冲突，请保留原件用于恢复。"), "conflict")
		if not latest.ok or candidate.revision > latest.revision:
			latest = candidate
			latest.slot = index
	if invalid:
		if not latest.ok:
			return _error(OfficeText.line("两个存档副本均无法校验，原文件已保留。"), "corrupt")
		latest.recovered = true
		latest.message = OfficeText.line("已从最近有效的存档副本恢复。")
	return latest


func _read_candidate(path: String) -> Dictionary:
	var read := _read_raw(path)
	if not read.ok:
		return read
	return _parse_native(String(read.raw))


func _read_raw(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return _error(OfficeText.line("找不到指定的档案文件。"), "missing")
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return _error(OfficeText.line("无法读取档案文件。"), "unavailable")
	if file.get_length() > MAX_FILE_BYTES:
		file.close()
		return _error(OfficeText.line("档案文件超过大小上限，原件已保留。"), "too_large")
	var raw := file.get_as_text()
	file.close()
	return {"ok": true, "raw": raw}


func _inspect_bytes(raw: String) -> Dictionary:
	var parsed: Variant = _parse_json(raw)
	if not parsed is Dictionary:
		return _error(OfficeText.line("JSON 档案损坏，原文件已保留。"), "corrupt")
	var decoded: Dictionary
	if parsed.get("record_type") == RECORD_TYPE:
		decoded = _parse_native(raw)
		if decoded.ok:
			decoded.kind = "native"
			decoded.message = OfficeText.line("完整原生档案已就绪。导入将切换档案，当前档案会保留恢复副本。")
		return decoded
	return WebImport.new().convert(parsed)


func _parse_native(raw: String) -> Dictionary:
	var parsed: Variant = _parse_json(raw)
	if not parsed is Dictionary or parsed.get("record_type") != RECORD_TYPE:
		return _error(OfficeText.line("无法识别原生存档。"), "corrupt")
	if parsed.get("schema_version") != SCHEMA_VERSION or parsed.get("content_version") != CONTENT_VERSION:
		return _error(OfficeText.line("此版本无法打开该存档，原文件已保留。请使用保存它的版本恢复。"), "unsupported_version")
	var payload: Variant = parsed.get("payload")
	var digest: Variant = parsed.get("sha256")
	var revision: Variant = parsed.get("revision")
	if not payload is String or not digest is String or payload.sha256_text() != digest or not _integral(revision, 1):
		return _error(OfficeText.line("存档校验失败。"), "corrupt")
	var data: Variant = _restore_integers(_parse_json(payload))
	if not data is Dictionary:
		return _error(OfficeText.line("存档数据损坏。"), "corrupt")
	if not digest in _validated_hashes:
		var validation := _validate(data, true)
		if not validation.ok:
			return validation
		_remember_validated(digest)
	return {"ok": true, "data": data, "raw": raw, "revision": int(revision)}


func _encode(data: Dictionary, revision: int) -> String:
	var payload := JSON.stringify(data, "", true, true)
	return JSON.stringify({"record_type": RECORD_TYPE, "schema_version": SCHEMA_VERSION, "content_version": CONTENT_VERSION,
		"revision": revision, "sha256": payload.sha256_text(), "payload": payload}, "", true, true)


func _validate(data: Dictionary, verify_layout: bool = true) -> Dictionary:
	if not data.get("phase") in PHASES:
		return _error(OfficeText.line("档案阶段无效。"), "corrupt")
	for key: String in ["profile", "run", "combat", "world", "events"]:
		if not data.get(key) is Dictionary:
			return _error(OfficeText.line("档案缺少 %s 数据。") % key, "corrupt")
	var profile: Dictionary = data.profile
	var run: Dictionary = data.run
	if not profile.get("profile_id") is String or String(profile.profile_id).is_empty():
		return _error(OfficeText.line("档案编号无效。"), "corrupt")
	for key: String in ["warehouse", "staging", "knowledge", "legacy_forms", "unlimited", "receipts", "import_digests", "titles"]:
		if profile.has(key) and not profile[key] is Dictionary:
			return _error(OfficeText.line("收藏或库存记录损坏。"), "corrupt")
	if not _valid_knowledge(profile.get("knowledge", {})):
		return _error(OfficeText.line("收藏来源记录损坏。"), "corrupt")
	if not run.is_empty():
		if not _valid_run(run):
			return _error(OfficeText.line("远征状态记录损坏。"), "corrupt")
	elif data.phase != "SHELTER":
		return _error(OfficeText.line("档案缺少进行中的远征。"), "corrupt")
	if not _valid_inventory(profile, run):
		return _error(OfficeText.line("档案存在不一致的物品归属。"), "corrupt")
	if not _is_json(data):
		return _error(OfficeText.line("档案含无法保存的内容。"), "corrupt")
	return _validate_phase(data, verify_layout)


func _validate_phase(data: Dictionary, verify_layout: bool) -> Dictionary:
	var phase := String(data.phase)
	var run: Dictionary = data.run
	if phase in ["SHELTER", "RESULT", "ARRIVAL"] or (phase == "DEATH_COMMIT_PENDING" and run.get("pending_from") == "SHELTER"):
		if not data.world.is_empty() or not data.combat.is_empty() or not data.events.is_empty():
			return _error(OfficeText.line("存档阶段与前线数据不一致。"), "incompatible_snapshot")
		return {"ok": true}
	if phase != "FIELD" and not run.get("pending_from", "FIELD") in ["FIELD"]:
		return _error(OfficeText.line("存档缺少合法的转场来源。"), "incompatible_snapshot")
	var map_id := String(run.get("map_instance_id", ""))
	if map_id.is_empty() or not _valid_position(run.get("player")) or not _integral(run.get("map_seed"), -2147483648) \
		or run.map_seed != data.world.get("requested_seed") or run.tier != data.world.get("tier"):
		return _error(OfficeText.line("前线地图身份与存档不匹配。"), "incompatible_snapshot")
	if not World.validate_snapshot(data.world, verify_layout) or not Combat.validate_snapshot(data.combat) \
		or not Evacuation.validate_snapshot(data.events, map_id):
		return _error(OfficeText.line("前线地图、战斗或撤离记录不完整或版本不兼容，原件已保留。"), "incompatible_snapshot")
	if (phase == "EXTRACT_COMMIT_PENDING") != (data.events.flight == "COMMIT") \
		or (phase == "EXTRACT_COMMIT_PENDING" and float(run.get("hp", 0.0)) <= 0.0):
		return _error(OfficeText.line("撤离回执和登机状态不一致。"), "incompatible_snapshot")
	if phase == "TRANSIT_COMMIT_PENDING" and (not run.get("camp_destroyed", false) or int(run.tier) >= 3 or float(run.get("hp", 0.0)) <= 0.0):
		return _error(OfficeText.line("北站转场记录缺少有效的毁营和晋阶状态。"), "incompatible_snapshot")
	return {"ok": true}


func _valid_run(run: Dictionary) -> bool:
	if not run.get("expedition_id") is String or String(run.expedition_id).is_empty() \
		or not _integral(run.get("tier"), 1) or int(run.tier) > 3 or not _integral(run.get("gold"), 0) \
		or not _integral(run.get("tick"), 0):
		return false
	var production: Variant = run.get("production_progress", 0)
	if not _integral(production, 0) or int(production) >= 100:
		return false
	for key: String in ["items", "equipped", "stats", "research", "discovered", "trial_receipts", "drop_sources"]:
		if run.has(key) and not run[key] is Dictionary:
			return false
	if not _valid_knowledge(run.get("discovered", {})):
		return false
	var stats: Dictionary = run.get("stats", {})
	for stat: String in Content.STAT_NAMES:
		if stats.has(stat) and not _integral(stats[stat], 0):
			return false
	var research: Dictionary = run.get("research", {})
	if not research.is_empty():
		if research.get("algorithm") != Content.RESEARCH_ALGORITHM or not research.get("pools") is Dictionary \
			or not _integral(research.get("rng"), 0) or int(research.rng) > 0xffffffff:
			return false
		for pool: String in Content.POOLS:
			var state: Variant = research.pools.get(pool)
			if not state is Dictionary or not _integral(state.get("purchases"), 0) or not state.get("pending") is Array \
				or not state.get("recent") is Array or state.pending.size() > 3 or state.recent.size() > Content.RESEARCH_WINDOW:
				return false
			var choice_ids := {}
			for choice: Variant in state.pending:
				if not _valid_research_choice(choice) or choice_ids.has(choice.id):
					return false
				choice_ids[choice.id] = true
	return true


func _valid_research_choice(value: Variant) -> bool:
	if not value is Dictionary or not value.get("id") is String or not value.get("direction") is String:
		return false
	var id := String(value.id)
	if value.has("content_id"):
		var content_id: Variant = value.content_id
		var count: Variant = value.get("count", 1)
		if not content_id is String or not _integral(count, 1) or int(count) > Content.ELEMENT_PACK_COUNT:
			return false
		return (id == "research.player.capacity" and content_id == "item.capacity") \
			or (id == content_id and (Content.FORMS.has(id) or Content.kind_for(id) == "module"))
	return Content.RESEARCH.has(id) and not String(Content.RESEARCH[id].stat).is_empty()


func _valid_knowledge(knowledge: Dictionary) -> bool:
	for id: Variant in knowledge:
		if not id is String or not knowledge[id] is Dictionary \
			or not Content.kind_for(id) in ["blueprint", "element", "weapon_part"]:
			return false
		for source: Variant in knowledge[id]:
			if not source is String or source.is_empty() or knowledge[id][source] != true:
				return false
	return true


func _valid_inventory(profile: Dictionary, run: Dictionary) -> bool:
	var items: Dictionary = run.get("items", {})
	var warehouse: Dictionary = profile.get("warehouse", {})
	var staging: Dictionary = profile.get("staging", {})
	var seen := {}
	var sources := {}
	for area: Dictionary in [items, warehouse, staging]:
		for id: Variant in area:
			var item: Variant = area[id]
			if not id is String or id.is_empty() or seen.has(id) or not item is Dictionary or item.get("id") != id:
				return false
			if not item.get("content_id") is String or Content.kind_for(item.content_id).is_empty() \
				or not item.get("kind") is String or not item.get("state") is Dictionary or not item.get("source_id") is String:
				return false
			if item.kind != Content.kind_for(item.content_id) and not (item.kind == "form" and Content.FORMS.has(item.content_id)):
				return false
			if item.kind in ["blueprint", "element", "weapon_part"]:
				if item.source_id.is_empty() or sources.has(item.source_id):
					return false
				sources[item.source_id] = true
			seen[id] = true
	for item: Dictionary in warehouse.values():
		if item.get("location") != "warehouse" or not _valid_cell(item.get("grid")):
			return false
	for item: Dictionary in staging.values():
		if item.get("location") != "staging":
			return false
	var equipped: Dictionary = run.get("equipped", {})
	for slot: Variant in equipped:
		if not slot in ["1", "2"] or not items.has(equipped[slot]) or items[equipped[slot]].get("location") != "equipped":
			return false
	if equipped.has("1") and equipped.has("2") and equipped["1"] == equipped["2"]:
		return false
	var capacity_count := 0
	var capacity_cells := {}
	var closed_containers := {}
	for item: Dictionary in items.values():
		var location: Variant = item.get("location")
		if not location in LIVE_LOCATIONS:
			return false
		if location in ["capacity", "bag"] and not _valid_cell(item.get("grid")):
			return false
		if location == "capacity":
			var cell := Pack.cell_of(item)
			if item.kind != "capacity" or not Rect2i(Vector2i.ZERO, Pack.PACK_SIZE).has_point(cell) or capacity_cells.has(cell):
				return false
			capacity_count += 1
			capacity_cells[cell] = true
		elif location == "equipped":
			if item.kind != "weapon" or not item.id in equipped.values():
				return false
		elif location in ["ground", "container_ground"]:
			if not _valid_position(item.get("position")):
				return false
		elif location == "container":
			var owner: Variant = item.get("container_id")
			if not owner is String or not items.has(owner) or items[owner].location != "container_ground" or closed_containers.has(owner):
				return false
			closed_containers[owner] = true
	return 9 + capacity_count == Pack.pack_cells(items).size() and 9 + capacity_count <= Pack.PACK_LIMIT \
		and Pack.valid_layout(items, "bag") and Pack.valid_layout(warehouse, "warehouse")


func _valid_cell(value: Variant) -> bool:
	return value is Array and value.size() == 2 and _integral(value[0], 0) and _integral(value[1], 0)


func _valid_position(position: Variant) -> bool:
	if not position is Array or position.size() != 3:
		return false
	for coordinate: Variant in position:
		if not (coordinate is int or coordinate is float) or not is_finite(float(coordinate)):
			return false
	return true


func _integral(value: Variant, minimum: int) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and float(value) >= minimum \
		and float(value) <= 9007199254740991.0 and float(value) == floorf(float(value))


func _is_json(value: Variant) -> bool:
	if value is Dictionary:
		for key: Variant in value:
			if not (key is String or key is StringName) or not _is_json(value[key]):
				return false
		return true
	if value is Array:
		for child: Variant in value:
			if not _is_json(child):
				return false
		return true
	return value == null or value is String or value is StringName or value is bool \
		or (value is int and value >= -9007199254740991 and value <= 9007199254740991) \
		or (value is float and is_finite(value))


func _restore_integers(value: Variant) -> Variant:
	if value is Dictionary:
		for key: String in value.keys():
			value[key] = _restore_integers(value[key])
	elif value is Array:
		for index: int in range(value.size()):
			value[index] = _restore_integers(value[index])
	elif value is float and absf(value) <= 9007199254740991.0 and value == floorf(value):
		return int(value)
	return value


func _parse_json(raw: String) -> Variant:
	var parser := JSON.new()
	return parser.data if parser.parse(raw) == OK else null


func _remember_validated(digest: String) -> void:
	_validated_hashes.erase(digest)
	_validated_hashes.append(digest)
	if _validated_hashes.size() > 8:
		_validated_hashes.pop_front()


func _store_recovery(kind: String, raw: String) -> bool:
	var path := _folder.path_join("recovery-%s-%s.json" % [kind, raw.sha256_text()])
	if FileAccess.file_exists(path):
		return FileAccess.get_file_as_string(path) == raw
	return _write_verified(path, raw)


func _write_verified(path: String, raw: String) -> bool:
	var temporary := path + "." + _nonce() + ".tmp"
	if not _write_bytes(temporary, raw):
		return false
	if FileAccess.get_file_as_string(temporary) != raw:
		return false
	if FileAccess.file_exists(path):
		return false
	return DirAccess.rename_absolute(temporary, path) == OK


func _write_bytes(path: String, raw: String) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	var good := file.store_string(raw)
	file.flush()
	good = good and file.get_error() == OK
	file.close()
	return good


func _valid_export_path(path: String) -> bool:
	var destination := ProjectSettings.globalize_path(path).simplify_path().replace("\\", "/").to_lower()
	var internal := ProjectSettings.globalize_path(_folder).simplify_path().replace("\\", "/").to_lower()
	return path.is_absolute_path() and path.get_extension().to_lower() == "json" and not destination.begins_with(internal + "/")


func _nonce() -> String:
	return Crypto.new().generate_random_bytes(12).hex_encode()


func _error(message: String, code: String) -> Dictionary:
	return {"ok": false, "code": code, "message": message}
