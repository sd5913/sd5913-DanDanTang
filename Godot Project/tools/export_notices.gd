extends SceneTree

func _initialize() -> void:
	var args:=OS.get_cmdline_user_args()
	if args.size() not in [1, 2] or not args[0].is_absolute_path():
		push_error("Supply the absolute notices path and optionally the exported executable path.")
		quit(2)
		return
	var output:=FileAccess.open(args[0],FileAccess.WRITE)
	if not output:
		push_error("Cannot write engine notices.")
		quit(1)
		return
	output.store_line("Godot Engine "+str(Engine.get_version_info().string))
	output.store_line(Engine.get_license_text())
	for component:Dictionary in Engine.get_copyright_info():
		output.store_line("\n"+str(component.name))
		for part:Dictionary in component.parts:
			for holder:String in part.copyright: output.store_line(holder)
			output.store_line(str(part.license))
	var notices:=Engine.get_license_info()
	for id:String in notices:
		output.store_line("\n"+id+"\n"+str(notices[id]))
	var font_license := FileAccess.get_file_as_string("res://assets/ui/fonts/OFL.txt")
	if font_license.is_empty():
		output.close()
		push_error("Cannot read the bundled Noto Sans SC font licence.")
		quit(1)
		return
	output.store_line("\nNoto Sans SC — SIL Open Font License 1.1\n" + font_license)
	var jet_license := FileAccess.get_file_as_string("res://assets/third_party/pixelfx_water_jet/LICENSE.txt")
	if jet_license.is_empty():
		output.close()
		push_error("Cannot read the PixelFX Water Jet license.")
		quit(1)
		return
	output.store_line("\nPixelFX Godot Water Jet — MIT (core shader includes adapted for a 3D surface)\n" + jet_license)
	output.store_line("\n" + "Office models and textures for the local playtest\n\nCandidate origin: Companion_Cube, Isometric office (CC BY 4.0 on the source page). Adapted desk, chair, printer and sofa scenes have been resized and restyled. Individual upstream props and textures still require source verification.\nhttps://sketchfab.com/3d-models/isometric-office-d31464eed8044190911b221648aca432\n\nCandidate origin: SeanNicolas, 60's Office Props (CC BY-NC 4.0 in the source metadata). The adapted filing cabinet's local import record still requires verification.\nhttps://sketchfab.com/3d-models/60s-office-props-dc00ea320cfa4aad90811080270672db\n")
	output.close()
	if args.size() == 2 and not _write_build_info(args[1]):
		quit(1)
		return
	quit(0)


func _write_build_info(executable: String) -> bool:
	if not executable.is_absolute_path() or not FileAccess.file_exists(executable):
		push_error("Cannot read the exported executable for build information.")
		return false
	var digest := FileAccess.get_sha256(executable).to_upper()
	if digest.is_empty():
		push_error("Cannot hash the exported executable.")
		return false
	var info := FileAccess.open(executable.get_base_dir().path_join("build-info.json"), FileAccess.WRITE)
	if not info:
		push_error("Cannot write build information.")
		return false
	info.store_line(JSON.stringify({
		"title": ProjectSettings.get_setting("application/config/name"),
		"description": ProjectSettings.get_setting("application/config/description"),
		"build_id": "slack-off-office-siege-" + digest.left(12),
		"sha256": digest,
		"target": "Windows x86_64",
		"engine": "Godot " + str(Engine.get_version_info().string),
		"files": [executable.get_file(), "THIRD-PARTY-NOTICES.txt", "build-info.json"],
	}, "\t"))
	info.close()
	return true
