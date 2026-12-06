extends RefCounted
## The registered PO resources are the source for both languages.
## Display descriptors allow an already-visible message to be rendered again.

const History := preload("res://scripts/ui/office_history_en.gd")
const CHINESE := "zh_CN"
const ENGLISH := "en"
const PREFERENCE_SECTION := "interface"
const PREFERENCE_KEY := "locale"
const LIVE_FORMAT_LIMIT := 128
const MAX_NESTING := 5
const TOKEN_PATTERN := "%%|%[-+0# ]*[0-9]*(?:\\.[0-9]+)?[dsif]"
const LIST_PREFIXES := [
	"阵地损失   ", "实战塔型   ", "遗失的随身物资   ", "本次带回   ", "新归档知识   ", "留在前线   ",
]
const SUFFIXES := [" · 旧战局请在网页端恢复", " · 可重试或导出恢复档"]
const EXTRACTION := "安全撤离 · 第 %d 阶 · 种子 %d\n带回 %d 件：%s。遗留 %d 件。%s"
const KNOCKED_OUT := "被 %s 击倒"

static var _prepared := false
static var _aliases := {}
static var _start_templates := {}
static var _end_templates := {}
static var _prefixes: Array[Dictionary] = []
static var _suffixes: Array[Dictionary] = []
static var _live_formats := {}
static var _tokens := RegEx.create_from_string(TOKEN_PATTERN)


static func line(source: String) -> String:
	return String(TranslationServer.translate(source))


## 默认语言是中文。
##
## 之前这里跟随系统语言（系统是英文就进英文），导致默认体验和中文文案脱节。
## 现在固定以中文开场；玩家在暂停菜单里切到英文后，那份选择会被写进
## 偏好文件，下次启动仍然保留 —— 只有"从未选过"的情况才回到中文。
static func default_locale(_system_locale: String = "") -> String:
	return CHINESE


## 当前生效的语言。
##
## 必须读实际生效的翻译语言，而不是 default_locale() —— 后者固定返回中文，
## 会让暂停菜单的"语言"按钮在切到英文之后仍然显示简体中文。
static func locale() -> String:
	var current := TranslationServer.get_locale().to_lower().replace("-", "_")
	return ENGLISH if current.get_slice("_", 0) == "en" else CHINESE


static func supported_locale(requested: String) -> String:
	match requested:
		"zh", CHINESE: return CHINESE
		ENGLISH: return ENGLISH
		_: return ""


static func load_preference(path: String, system_locale: String) -> String:
	var settings := ConfigFile.new()
	if FileAccess.file_exists(path) and settings.load(path) == OK:
		var saved := supported_locale(str(settings.get_value(PREFERENCE_SECTION, PREFERENCE_KEY, "")))
		if not saved.is_empty():
			return saved
	return default_locale(system_locale)


static func save_preference(path: String, selected: String) -> Error:
	var settings := ConfigFile.new()
	settings.set_value(PREFERENCE_SECTION, PREFERENCE_KEY, selected)
	return settings.save(path)


static func format(source: String, arguments: Array) -> String:
	var text := line(source) % arguments
	_live_formats.erase(text)
	if _live_formats.size() >= LIVE_FORMAT_LIMIT:
		_live_formats.erase(_live_formats.keys()[0])
	_live_formats[text] = {"source": source, "args": arguments.duplicate()}
	return text


static func describe(text: String) -> Dictionary:
	if text.is_empty():
		return {"literal": ""}
	if _live_formats.has(text):
		return _live_formats[text]
	prepare_display()
	if _aliases.has(text):
		return {"source": _aliases[text]}
	var first := _start_templates.get(text.left(1), []) as Array
	var last := _end_templates.get(text.right(1), []) as Array
	var matched := _match_format(text, first)
	if matched.is_empty():
		matched = _match_format(text, last)
	if not matched.is_empty():
		return matched
	for prefix in _prefixes:
		if text.begins_with(prefix.text) and text.length() > prefix.text.length():
			return {"source": prefix.source, "tail": text.substr(prefix.text.length())}
	for suffix in _suffixes:
		if text.ends_with(suffix.text) and text.length() > suffix.text.length():
			return {"source": suffix.source, "lead": text.left(text.length() - suffix.text.length())}
	return {"literal": text}


static func render(message: Dictionary, depth: int = 0) -> String:
	if message.has("literal"):
		return String(message.literal)
	var source := String(message.get("source", ""))
	var text := line(source)
	if depth >= MAX_NESTING:
		return text
	if message.has("tail"):
		return text + _display_list(message.tail, depth + 1)
	if message.has("lead"):
		return _render_value(message.lead, depth + 1) + text
	var arguments: Array = []
	for value in message.get("args", []):
		var index := arguments.size()
		if value is String:
			if source == EXTRACTION and index == 3:
				value = _display_list(value, depth + 1)
			else:
				value = _render_value(value, depth + 1)
		arguments.append(value)
	return text % arguments if not arguments.is_empty() else text


static func in_locale(source: String, target_locale: String) -> String:
	var catalog := TranslationServer.get_translation_object(target_locale)
	if catalog != null:
		var translated := String(catalog.get_message(source))
		if not translated.is_empty():
			return translated
	return source

static func display(text: String) -> String:
	return render(describe(text))


static func history(text: String, hide_item: Callable = Callable()) -> String:
	if text.is_empty():
		return text
	var paragraphs := text.split("\n\n")
	for index in paragraphs.size():
		var paragraph := paragraphs[index]
		var message := describe(paragraph)
		if not message.has("literal"):
			paragraphs[index] = _render_history(message, hide_item)
			continue
		var rows := paragraph.split("\n")
		for row in rows.size():
			rows[row] = _render_history(describe(rows[row]), hide_item)
		paragraphs[index] = "\n".join(rows)
	return "\n\n".join(paragraphs)


static func _render_history(message: Dictionary, hide_item: Callable) -> String:
	if not hide_item.is_valid():
		return render(message)
	var source: String = message.get("source", "")
	if source == EXTRACTION and message.get("args", []).size() == 6:
		var args: Array = message.args.duplicate()
		var filtered := _filter_history_items(args[3], hide_item)
		if filtered != args[3]:
			args[2] = 0 if filtered.is_empty() else filtered.split("、").size()
			args[3] = line("无") if filtered.is_empty() else filtered
		return render({"source": source, "args": args})
	if source in LIST_PREFIXES and message.has("tail"):
		var tail := _filter_history_items(message.tail, hide_item)
		return render({"source": source, "tail": line("无") if tail.is_empty() else tail})
	return render(message)


static func _filter_history_items(text: String, hide_item: Callable) -> String:
	var separator := "、" if text.contains("、") else ", "
	var parts := text.split(separator)
	var visible: Array[String] = []
	for value: String in parts:
		var count_at := value.rfind(" ×")
		var label := value.left(count_at) if count_at >= 0 and value.substr(count_at + 2).is_valid_int() else value
		if not hide_item.call(label.strip_edges()):
			visible.append(value)
	return text if visible.size() == parts.size() else "、".join(visible)

static func prepare_display() -> void:
	if _prepared:
		return
	_prepared = true
	var english := load("res://localization/office_en.po") as Translation
	var chinese := load("res://localization/office_zh.po") as Translation
	var keys := chinese.get_message_list()
	# Recognize authored keys before translations that happen to equal a different key.
	for key in keys:
		if not key.is_empty():
			_aliases[key] = key
	for key in keys:
		if key.is_empty():
			continue
		var versions: Array[String] = [key]
		for text: String in [String(chinese.get_message(key)), String(english.get_message(key)), History.ALIASES.get(key, "")]:
			if not text.is_empty() and not versions.has(text):
				versions.append(text)
		for historical: Array in [History.LEGACY_FUNDS.get(key, []),
				History.LEGACY_OFFICE_WORDING.get(key, [])]:
			for legacy: String in historical:
				if not versions.has(legacy):
					versions.append(legacy)
		for text in versions:
			if not _aliases.has(text):
				_aliases[text] = key
			if key in LIST_PREFIXES:
				_prefixes.append({"source": key, "text": text})
			if key in SUFFIXES:
				_suffixes.append({"source": key, "text": text})
			_register_template(key, text)
	_register_defeat_fragments(chinese, english)


static func _register_defeat_fragments(chinese: Translation, english: Translation) -> void:
	for catalog in [chinese, english]:
		var prefix := String(catalog.get_message("遭"))
		var suffix := String(catalog.get_message("击倒"))
		if not prefix.is_empty() and not suffix.is_empty():
			_register_template(KNOCKED_OUT, prefix + "%s" + suffix)
	_register_template(KNOCKED_OUT, "遭%s击倒")
	_register_template(KNOCKED_OUT, String(History.ALIASES.get("遭", "")) + "%s" + String(History.ALIASES.get("击倒", "")))


static func _register_template(source: String, shown: String) -> void:
	var kinds: Array[String] = []
	var pattern := "\\A"
	var cursor := 0
	var leading := ""
	var trailing := ""
	for token in _tokens.search_all(shown):
		var mark := token.get_string()
		var segment := shown.substr(cursor, token.get_start() - cursor)
		if cursor == 0:
			leading = segment
		pattern += _escape_regex(segment)
		cursor = token.get_end()
		if mark == "%%":
			pattern += "%"
			continue
		var kind := mark.right(1)
		kinds.append(kind)
		match kind:
			"d", "i": pattern += "([+\\-]?[0-9]+)"
			"f": pattern += "([+\\-]?[0-9]+(?:\\.[0-9]+)?)"
			_: pattern += "(.*?)"
	if kinds.is_empty():
		return
	trailing = shown.substr(cursor)
	# A bare placeholder cannot identify a message or distinguish arbitrary old text.
	if leading.strip_edges().is_empty() and trailing.strip_edges().is_empty():
		return
	var entry := {"source": source, "kinds": kinds, "regex": RegEx.create_from_string(pattern + _escape_regex(trailing) + "\\z")}
	var table := _start_templates if not leading.is_empty() else _end_templates
	var bucket := shown.left(1) if not leading.is_empty() else shown.right(1)
	if not table.has(bucket):
		table[bucket] = []
	table[bucket].append(entry)


static func _match_format(text: String, entries: Array) -> Dictionary:
	for entry: Dictionary in entries:
		var matched: RegExMatch = entry.regex.search(text)
		if matched == null:
			continue
		var arguments: Array = []
		for index in entry.kinds.size():
			var value := matched.get_string(index + 1)
			match entry.kinds[index]:
				"d", "i": arguments.append(int(value))
				"f": arguments.append(float(value))
				_: arguments.append(value)
		return {"source": entry.source, "args": arguments}
	return {}


static func _display_list(text: String, depth: int) -> String:
	var separator := "、" if text.contains("、") else ", "
	var parts := text.split(separator)
	for index in parts.size():
		var value := parts[index]
		var count_at := value.rfind(" ×")
		if count_at >= 0 and value.substr(count_at + 2).is_valid_int():
			parts[index] = _render_value(value.left(count_at), depth) + value.substr(count_at)
		else:
			parts[index] = _render_value(value, depth)
	return line("、").join(parts)


static func _render_value(text: String, depth: int) -> String:
	if depth >= MAX_NESTING:
		return text
	return render(describe(text), depth)


static func _escape_regex(text: String) -> String:
	var escaped := ""
	for character in text:
		if character in "\\.^$|?*+()[]{}":
			escaped += "\\"
		escaped += character
	return escaped
