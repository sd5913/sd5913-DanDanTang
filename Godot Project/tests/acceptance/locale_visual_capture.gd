extends SceneTree

# 启动真实游戏并截图，用来肉眼确认**默认语言是中文**。
#
# 这一步是必要的：headless 测试只能断言"函数返回中文"，
# 但玩家真正看到的是 HUD 上的字。这里把游戏跑起来，截一张暂停菜单的图。
#
# 用法：
#   godot --path <project> --script res://tests/acceptance/locale_visual_capture.gd
# 需要真实渲染，headless 模式截不到图。

const ESTD_LOCALE_CAPTURE_DIR := "ESTD_LOCALE_CAPTURE_DIR"

var game: Node = null
var output_dir: String = ""


func _init() -> void:
	output_dir = OS.get_environment(ESTD_LOCALE_CAPTURE_DIR)
	if output_dir.is_empty():
		output_dir = ProjectSettings.globalize_path("user://locale_capture")
	DirAccess.make_dir_recursive_absolute(output_dir)
	print("LOCALE_CAPTURE dir=", output_dir)
	_run()


func _run() -> void:
	var scene: PackedScene = load("res://scenes/main.tscn")
	if scene == null:
		print("LOCALE_CAPTURE skipped: main scene not found")
		quit(0)
		return
	game = scene.instantiate()
	root.add_child(game)
	for step in 30:
		await process_frame

	# 记录当前语言和固定窗口标题。
	var locale := String(TranslationServer.get_locale())
	var title := String(game.get_window().title)
	print("LOCALE_CAPTURE locale=", locale)
	print("LOCALE_CAPTURE title=", title)

	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image: Image = root.get_texture().get_image()
	var path := output_dir.path_join("boot_zh.png")
	image.save_png(path)
	print("LOCALE_CAPTURE boot -> ", path)

	# 切到英文再截一张，确认两套文案都在。
	TranslationServer.set_locale("en")
	game.hud.refresh_locale()
	for step in 6:
		await process_frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var english: Image = root.get_texture().get_image()
	var english_path := output_dir.path_join("boot_en.png")
	english.save_png(english_path)
	print("LOCALE_CAPTURE boot_en -> ", english_path)

	print("LOCALE_CAPTURE done")
	quit(0)
