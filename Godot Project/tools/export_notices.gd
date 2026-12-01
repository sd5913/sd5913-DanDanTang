extends SceneTree

func _initialize() -> void:
	var args:=OS.get_cmdline_user_args()
	if args.size()!=1 or not args[0].is_absolute_path():
		push_error("Supply the absolute path for the release engine notices.")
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
	output.close()
	quit(0)
