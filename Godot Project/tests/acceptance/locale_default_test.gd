extends SceneTree

const OfficeText := preload("res://scripts/ui/office_text.gd")

var failures: int = 0
var checks: int = 0


func _initialize() -> void:
	call_deferred("run")


func run() -> void:
	test_default_locale_is_english()
	test_locale_reports_the_active_language()
	test_switch_to_english_is_reported()
	test_saved_preference_wins()
	test_catalogs_cover_the_same_keys()
	test_legacy_wording_is_gone()
	print("LOCALE_DEFAULT ", {"checks": checks, "failures": failures})
	quit(0 if failures == 0 else 1)


func check(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		push_error(message)


## A new profile starts in English regardless of the OS language.
func test_default_locale_is_english() -> void:
	for system_locale: String in ["zh_CN", "zh_TW", "en_US", "en", "ja_JP", "de_DE", ""]:
		check(OfficeText.default_locale(system_locale) == OfficeText.ENGLISH,
			"The default locale is English for the system locale '%s'." % system_locale)


## locale() 必须报告**当前生效**的语言。
##
## 这条是 default_locale() 改成固定中文之后的直接后果：
## 如果 locale() 还去读 default_locale()，那么玩家切到英文之后
## 暂停菜单的"语言"按钮仍然会显示"语言：简体中文"，而且再点一次会切回中文 ——
## 玩家被锁死在中文里。
func test_locale_reports_the_active_language() -> void:
	TranslationServer.set_locale(OfficeText.CHINESE)
	check(OfficeText.locale() == OfficeText.CHINESE, "The active Chinese locale is reported as Chinese.")
	TranslationServer.set_locale(OfficeText.ENGLISH)
	check(OfficeText.locale() == OfficeText.ENGLISH, "The active English locale is reported as English.")
	TranslationServer.set_locale(OfficeText.CHINESE)


## 切到英文要真的被报告成英文，并且切回来也要work。
func test_switch_to_english_is_reported() -> void:
	TranslationServer.set_locale(OfficeText.ENGLISH)
	var english := OfficeText.locale()
	TranslationServer.set_locale(OfficeText.CHINESE)
	var chinese := OfficeText.locale()
	check(english == OfficeText.ENGLISH and chinese == OfficeText.CHINESE,
		"Toggling between the two languages reports each one correctly.")
	check(OfficeText.supported_locale("en") == OfficeText.ENGLISH
		and OfficeText.supported_locale("zh") == OfficeText.CHINESE
		and OfficeText.supported_locale("zh_CN") == OfficeText.CHINESE
		and OfficeText.supported_locale("fr").is_empty(),
		"Only the two supported locales resolve.")


## 玩家显式选过的语言要优先于默认值。
func test_saved_preference_wins() -> void:
	var path := "user://qa/locale_default_test/language.cfg"
	DirAccess.make_dir_recursive_absolute("user://qa/locale_default_test")
	# No preference: English default.
	var loaded := OfficeText.load_preference(path, "zh_CN")
	check(loaded == OfficeText.ENGLISH,
		"Without a saved preference the game starts in English on a Chinese system.")
	# Saved Chinese choice takes priority.
	OfficeText.save_preference(path, OfficeText.CHINESE)
	var saved := OfficeText.load_preference(path, "zh_CN")
	check(saved == OfficeText.CHINESE,
		"A saved Chinese preference survives on an English system.")
	# Invalid preference falls back to English.
	OfficeText.save_preference(path, "fr")
	var invalid := OfficeText.load_preference(path, "zh_CN")
	check(invalid == OfficeText.ENGLISH, "An unsupported saved language falls back to the English default.")


## 两个语言目录必须覆盖同一批 key。
##
## 只要有一边缺 key，那一边就会直接把 msgid（中文原文）当成译文显示 ——
## 玩家会看到一串没翻译的中文。
func test_catalogs_cover_the_same_keys() -> void:
	var chinese := load("res://localization/office_zh.po") as Translation
	var english := load("res://localization/office_en.po") as Translation
	var zh_keys: Dictionary = {}
	for key: String in chinese.get_message_list():
		if not key.is_empty():
			zh_keys[key] = true
	var en_keys: Dictionary = {}
	for key: String in english.get_message_list():
		if not key.is_empty():
			en_keys[key] = true
	var zh_only: Array[String] = []
	for key: String in zh_keys:
		if not en_keys.has(key):
			zh_only.append(key)
	var en_only: Array[String] = []
	for key: String in en_keys:
		if not zh_keys.has(key):
			en_only.append(key)
	check(zh_only.is_empty(),
		"English covers every Chinese key. Missing: %s" % str(zh_only))
	check(en_only.is_empty(),
		"Chinese covers every English key. Missing: %s" % str(en_only))


## 玩家看得见的文案里不能再有"远征/阵亡/金"这类通用生存题材字眼。
func test_legacy_wording_is_gone() -> void:
	var chinese := load("res://localization/office_zh.po") as Translation
	var english := load("res://localization/office_en.po") as Translation
	var legacy_zh: Array[String] = ["\u8fdc\u5f81", "\u9635\u4ea1", "\u91d1\u6a21\u5757", "\u91d1\u65b9\u9635", "\u91d1\u76f4\u7ebf"]
	var legacy_en: Array[String] = ["Expedition", "Casualt", "perish", "Gold Module", "Gold square", "Gold line"]
	var zh_hits: Array[String] = []
	for key: String in chinese.get_message_list():
		if key.is_empty():
			continue
		var shown := String(chinese.get_message(key))
		for term: String in legacy_zh:
			if shown.contains(term):
				zh_hits.append("%s -> %s" % [key, shown])
				break
	var en_hits: Array[String] = []
	for key: String in english.get_message_list():
		if key.is_empty():
			continue
		var shown := String(english.get_message(key))
		for term: String in legacy_en:
			if shown.contains(term):
				en_hits.append("%s -> %s" % [key, shown])
				break
	check(zh_hits.is_empty(),
		"No legacy Chinese wording reaches the player. Found: %s" % str(zh_hits))
	check(en_hits.is_empty(),
		"No legacy English wording reaches the player. Found: %s" % str(en_hits))