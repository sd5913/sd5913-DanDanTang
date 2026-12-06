extends SceneTree

# 开火特效与建筑受击的**视觉快照**。
#
# 目的：程序化生成的模型最难验证的就是"看起来对不对"。
# 这个脚本在真实战斗场景里触发一次开火与一次建筑受击，
# 把画面抓成 PNG，存到 user:// 下供人工审阅。
#
# 运行: godot --headless --script res://tests/combat/fx_visual_capture.gd
# 需要真实渲染后端（headless + 渲染驱动）。纯 --headless 无法抓帧。

const CombatVisuals := preload("res://scripts/combat/combat_visuals.gd")

var output_dir := ""
var session: Node = null
var game: Node = null
var combat: Node = null
var visuals: CombatVisuals = null


func _init() -> void:
	output_dir = OS.get_environment("ESTD_FX_CAPTURE_DIR")
	if output_dir.is_empty():
		output_dir = ProjectSettings.globalize_path("user://fx_capture")
	DirAccess.make_dir_recursive_absolute(output_dir)
	print("FX_CAPTURE dir=", output_dir)
	_run()


func _run() -> void:
	# 载入主场景，让真实的战斗管线跑起来。
	var scene: PackedScene = load("res://scenes/main.tscn") if ResourceLoader.exists("res://scenes/main.tscn") else null
	if scene == null:
		print("FX_CAPTURE skipped: main scene not found")
		quit(0)
		return
	game = scene.instantiate()
	root.add_child(game)
	await process_frame
	await process_frame
	# 进入 FIELD 阶段，战斗管线才会建立。
	# fresh_run 先准备一次远征，enter_field 才会建立世界与战斗系统。
	if game.has_method("fresh_run"):
		game.fresh_run(20260905)
	if game.has_method("enter_field"):
		game.enter_field()
	for step in 40:
		await process_frame
	combat = game.get("combat")
	if combat == null:
		print("FX_CAPTURE skipped: combat not ready")
		quit(0)
		return
	visuals = combat.visuals
	await _capture_angles()
	await _capture_ring()
	await _capture_real_shot()
	await _capture_pipeline_shot()
	await _capture_smoke_sequence()
	await _capture_weapons()
	await _capture_gameplay_zoom()
	await _capture_structures()
	await _capture_structure_gameplay()
	print("FX_CAPTURE done")
	quit(0)


## 从四个方位抓同一发枪口焰 —— 验证特效**从任何角度看都成立**。
##
## 回归：星芒/紧凑点的尖角原本是单面片，配合默认 CULL_BACK 材质，
## 从背面看整个闪光直接消失 —— 玩家转个视角就没了开火特效。
func _capture_angles() -> void:
	var center: Vector3 = game.world.spawn_position()
	game.world.tick_visibility(center, 12.0, combat.tick)
	var camera: Camera3D = game.camera
	var saved_size := camera.size
	var saved_pos := camera.position
	var muzzle: Vector3 = center + Vector3.UP * 0.55
	for weapon: String in ["weapon.pistol", "weapon.shotgun", "weapon.sniper_rifle"]:
		for yaw: float in [0.0, 90.0, 180.0, 270.0]:
			visuals.muzzle_effects.clear()
			visuals.muzzle_burst(muzzle, muzzle + Vector3.RIGHT * 5.0, combat.tick, weapon)
			for advance in 3:
				visuals.advance_muzzle_effects(false)
			var height := 18.0
			var pitch := deg_to_rad(53.0)
			camera.projection = Camera3D.PROJECTION_ORTHOGONAL
			camera.size = 8.0
			camera.position = (muzzle) + Vector3(0.0, height, height / tan(pitch)).rotated(Vector3.UP, deg_to_rad(yaw))
			camera.look_at(muzzle)
			await RenderingServer.frame_post_draw
			await RenderingServer.frame_post_draw
			var image: Image = root.get_texture().get_image()
			var path := output_dir.path_join("angle_%s_y%03d.png" % [weapon.replace("weapon.", ""), int(yaw)])
			image.save_png(path)
			print("FX_CAPTURE angle ", weapon, " yaw ", yaw, " -> ", path)
	camera.size = saved_size
	camera.position = saved_pos


## 专门抓枪口冲击环 —— 它在旧版本里会涨成一个占满半屏的大圈。
## 这里在实战相机参数下，按帧推进抓下环的整个生命周期。
func _capture_ring() -> void:
	var center: Vector3 = game.world.spawn_position()
	game.world.tick_visibility(center, 12.0, combat.tick)
	var camera: Camera3D = game.camera
	var saved_size := camera.size
	var saved_pos := camera.position
	var muzzle: Vector3 = center + Vector3.UP * 0.55
	for step: int in [0, 2, 4, 6]:
		visuals.muzzle_effects.clear()
		visuals.muzzle_burst(muzzle, muzzle + Vector3.RIGHT * 5.0, combat.tick, "weapon.pistol")
		for advance in step:
			visuals.advance_muzzle_effects(false)
		var height := 18.0
		var pitch := deg_to_rad(53.0)
		var yaw := deg_to_rad(35.0)
		camera.projection = Camera3D.PROJECTION_ORTHOGONAL
		camera.size = 16.2
		camera.position = (muzzle) + Vector3(0.0, height, height / tan(pitch)).rotated(Vector3.UP, yaw)
		camera.look_at(muzzle)
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var image: Image = root.get_texture().get_image()
		var path := output_dir.path_join("ring_pistol_t%02d.png" % step)
		image.save_png(path)
		print("FX_CAPTURE ring ", step, " -> ", path)
	camera.size = saved_size
	camera.position = saved_pos


## 走**真实的开火管线**（visuals.shot）抓一张，
## 确认合成调用与真实调用看起来一致。
func _capture_real_shot() -> void:
	var center: Vector3 = game.world.spawn_position()
	game.world.tick_visibility(center, 12.0, combat.tick)
	var camera: Camera3D = game.camera
	var saved_size := camera.size
	var saved_pos := camera.position
	for weapon: String in ["weapon.pistol", "weapon.shotgun", "weapon.sniper_rifle"]:
		visuals.muzzle_effects.clear()
		visuals.effects.clear()
		visuals.muzzle_burst(center + Vector3.UP * 0.55, center + Vector3.RIGHT * 5.0, combat.tick, weapon)
		for advance in 5:
			visuals.advance_muzzle_effects(false)
		var height := 18.0
		var pitch := deg_to_rad(53.0)
		var yaw := deg_to_rad(35.0)
		camera.projection = Camera3D.PROJECTION_ORTHOGONAL
		camera.size = 16.2
		camera.position = (center + Vector3.UP * 0.55) + Vector3(0.0, height, height / tan(pitch)).rotated(Vector3.UP, yaw)
		camera.look_at(center + Vector3.UP * 0.55)
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var image: Image = root.get_texture().get_image()
		var path := output_dir.path_join("final_muzzle_%s.png" % weapon.replace("weapon.", ""))
		image.save_png(path)
		print("FX_CAPTURE final muzzle ", weapon, " -> ", path)
	camera.size = saved_size
	camera.position = saved_pos


## 抓烟的**展开过程** —— 药烟是膨胀 + 上飘 + 淡出的，
## 抓第一帧只会看到刚冒头的一小团。
func _capture_smoke_sequence() -> void:
	var center: Vector3 = game.world.spawn_position()
	game.world.tick_visibility(center, 8.0, combat.tick)
	var camera: Camera3D = game.camera
	var saved_size := camera.size
	var saved_pos := camera.position
	var muzzle: Vector3 = center + Vector3.UP * 0.55
	for weapon: String in ["weapon.shotgun", "weapon.sniper_rifle"]:
		for step: int in [0, 4, 8, 14]:
			visuals.muzzle_effects.clear()
			visuals.muzzle_burst(muzzle, muzzle + Vector3.RIGHT * 4.0, combat.tick, weapon)
			# 把特效推进到指定的 tick。
			for advance in step:
				visuals.advance_muzzle_effects(false)
			camera.size = 3.2
			camera.position = muzzle + Vector3(0.6, 0.25, 0.6)
			camera.look_at(muzzle)
			await RenderingServer.frame_post_draw
			await RenderingServer.frame_post_draw
			var image: Image = root.get_texture().get_image()
			var path := output_dir.path_join("smoke_%s_t%02d.png" % [weapon.replace("weapon.", ""), step])
			image.save_png(path)
			print("FX_CAPTURE smoke ", weapon, " step ", step, " -> ", path)
	camera.size = saved_size
	camera.position = saved_pos


## 逐把武器开一枪并抓帧。
##
## 相机被推到枪口旁边并大幅缩小视野 —— 这样抓到的图能看清特效细节，
## 而不是把特效淹没在整个战场上。
func _capture_weapons() -> void:
	var weapons := ["weapon.pistol", "weapon.smg", "weapon.shotgun", "weapon.sniper_rifle", "weapon.machine_gun"]
	var center: Vector3 = game.world.spawn_position()
	game.world.tick_visibility(center, 8.0, combat.tick)
	var camera: Camera3D = game.camera
	var saved_size := camera.size
	var saved_pos := camera.position
	for weapon: String in weapons:
		var muzzle: Vector3 = center + Vector3.UP * 0.55
		visuals.muzzle_effects.clear()
		visuals.muzzle_burst(muzzle, muzzle + Vector3.RIGHT * 4.0, combat.tick, weapon)
		camera.size = 1.1
		camera.position = muzzle + Vector3(0.35, 0.15, 0.35)
		camera.look_at(muzzle + Vector3.RIGHT * 0.30)
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var image: Image = root.get_texture().get_image()
		var path := output_dir.path_join("muzzle_%s.png" % weapon.replace("weapon.", ""))
		image.save_png(path)
		print("FX_CAPTURE muzzle ", weapon, " -> ", path)
	camera.size = saved_size
	camera.position = saved_pos


## 按**实战视野**再抓一组 —— 这是玩家真正看到的尺寸。
func _capture_gameplay_zoom() -> void:
	var weapons := ["weapon.pistol", "weapon.shotgun", "weapon.sniper_rifle"]
	var center: Vector3 = game.world.spawn_position()
	game.world.tick_visibility(center, 8.0, combat.tick)
	var camera: Camera3D = game.camera
	var saved_size := camera.size
	var saved_pos := camera.position
	for weapon: String in weapons:
		var muzzle: Vector3 = center + Vector3.UP * 0.55
		visuals.muzzle_effects.clear()
		visuals.muzzle_burst(muzzle, muzzle + Vector3.RIGHT * 4.0, combat.tick, weapon)
		# 用**真实的实战相机参数**：视野宽 16.2m，俯角 53°，偏航 35°。
		# 这样抓到的图就是玩家在屏幕上看到的大小。
		var height := 18.0
		var pitch := deg_to_rad(53.0)
		var yaw := deg_to_rad(35.0)
		camera.projection = Camera3D.PROJECTION_ORTHOGONAL
		camera.size = 16.2
		camera.position = muzzle + Vector3(0.0, height, height / tan(pitch)).rotated(Vector3.UP, yaw)
		camera.look_at(muzzle)
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var image: Image = root.get_texture().get_image()
		var path := output_dir.path_join("gameplay_muzzle_%s.png" % weapon.replace("weapon.", ""))
		image.save_png(path)
		print("FX_CAPTURE gameplay muzzle ", weapon, " -> ", path)
	camera.size = saved_size
	camera.position = saved_pos


## 按实战视野抓建筑受击 —— 这是玩家真正看到的尺寸。
func _capture_structure_gameplay() -> void:
	var keys := ["wall", "tower", "form.gatling", "form.lookout"]
	var center: Vector3 = game.world.spawn_position()
	game.world.tick_visibility(center, 8.0, combat.tick)
	var camera: Camera3D = game.camera
	var saved_size := camera.size
	var saved_pos := camera.position
	var cell: Vector2i = game.world.cell_at(center)
	for key: String in keys:
		visuals.effects.clear()
		var hit_point: Vector3 = center + Vector3.UP * 0.45
		visuals.structure_impact("tower" if key.begins_with("form.") else key, key,
			hit_point, hit_point + Vector3.RIGHT * 2.0, cell,
			"capture." + key, 14.0, false, combat.tick, 0.7)
		var height := 18.0
		var pitch := deg_to_rad(53.0)
		var yaw := deg_to_rad(35.0)
		camera.projection = Camera3D.PROJECTION_ORTHOGONAL
		camera.size = 16.2
		camera.position = hit_point + Vector3(0.0, height, height / tan(pitch)).rotated(Vector3.UP, yaw)
		camera.look_at(hit_point)
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var image: Image = root.get_texture().get_image()
		var path := output_dir.path_join("gameplay_structure_%s.png" % key.replace(".", "_"))
		image.save_png(path)
		print("FX_CAPTURE gameplay structure ", key, " -> ", path)
	camera.size = saved_size
	camera.position = saved_pos


## 逐种材质打一次建筑，抓帧。
func _capture_structures() -> void:
	var keys := ["wall", "base", "tower", "form.basic", "form.shotgun", "form.extractor",
		"form.lookout", "form.gatling", "form.sniper"]
	var center: Vector3 = game.world.spawn_position()
	game.world.tick_visibility(center, 8.0, combat.tick)
	var camera: Camera3D = game.camera
	var saved_size := camera.size
	var saved_pos := camera.position
	var cell: Vector2i = game.world.cell_at(center)
	for key: String in keys:
		visuals.effects.clear()
		# 把受击点抬到墙/塔的高度上，这样能看清贴在表面上的效果。
		var hit_point: Vector3 = center + Vector3.UP * 0.45
		visuals.structure_impact("tower" if key.begins_with("form.") else key, key,
			hit_point, hit_point + Vector3.RIGHT * 2.0, cell,
			"capture." + key, 14.0, false, combat.tick, 0.7)
		camera.size = 0.55
		camera.position = hit_point + Vector3(0.28, 0.10, 0.28)
		camera.look_at(hit_point)
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var image: Image = root.get_texture().get_image()
		var path := output_dir.path_join("structure_%s.png" % key.replace(".", "_"))
		image.save_png(path)
		print("FX_CAPTURE structure ", key, " -> ", path)
	camera.size = saved_size
	camera.position = saved_pos

## 抓**完整开火管线**的一帧。
##
## 这一步走 visuals.shot() —— 也就是玩家真正按扳机时走的路径。
## 回归：队友把枪口焰整段删掉后，muzzle_burst() 还在、模型还在、
## 参数还在，但没人调用它 —— 直接调 muzzle_burst() 的截图全都正常，
## 只有走管线的截图才会暴露游戏里开火没有火光。
func _capture_pipeline_shot() -> void:
	var center: Vector3 = game.world.spawn_position()
	game.world.tick_visibility(center, 12.0, combat.tick)
	var camera: Camera3D = game.camera
	var saved_size := camera.size
	var saved_pos := camera.position
	for weapon: String in ["weapon.pistol", "weapon.shotgun", "weapon.sniper_rifle"]:
		visuals.muzzle_effects.clear()
		visuals.effects.clear()
		visuals.speech.active.clear()
		var muzzle: Vector3 = center + Vector3.UP * 0.46
		var target: Vector3 = center + Vector3.RIGHT * 5.0
		visuals.shot({
			"impact": target, "tick": combat.tick, "weapon": weapon, "pellet_index": 0,
			"terrain": {}, "hit_id": "", "direction": Vector3.RIGHT,
			"origin": muzzle, "pivot": muzzle, "muzzle_origin": muzzle,
			"end": target, "impact_cue": "",
		})
		for advance in 5:
			visuals.advance_muzzle_effects(false)
		var height := 18.0
		var pitch := deg_to_rad(53.0)
		var yaw := deg_to_rad(35.0)
		camera.projection = Camera3D.PROJECTION_ORTHOGONAL
		camera.size = 16.2
		camera.position = (muzzle) + Vector3(0.0, height, height / tan(pitch)).rotated(Vector3.UP, yaw)
		camera.look_at(muzzle)
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var image: Image = root.get_texture().get_image()
		var path := output_dir.path_join("pipeline_muzzle_%s.png" % weapon.replace("weapon.", ""))
		image.save_png(path)
		print("FX_CAPTURE pipeline muzzle ", weapon, " -> ", path)
	camera.size = saved_size
	camera.position = saved_pos

