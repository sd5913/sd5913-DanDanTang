extends SceneTree

const Storage=preload("res://scripts/persistence/store.gd")
const Growth=preload("res://scripts/progression/progression.gd")
var failures:=0

func check(ok:bool,description:String) -> void:
	print("PASS " if ok else "FAIL ",description)
	if not ok: failures+=1

func _initialize() -> void:
	var args:=OS.get_cmdline_user_args()
	if args.size()!=3 or args[0] not in ["import","reopen","verify"] or not args[1].is_valid_identifier():
		printerr("Expected: import|reopen|verify test_profile browser_export.json")
		quit(2)
		return
	var store:=Storage.new("user://qa/"+args[1])
	var growth:=Growth.new()
	var lock:=store.open_profile()
	check(lock.ok,"exclusive test profile opened")
	if not lock.ok:
		quit(2)
		return
	var preview:=store.inspect_import(args[2])
	check(preview.ok,"browser export verified by native reader")
	if not preview.ok:
		print(preview)
		quit(2)
		return
	match args[0]:
		"import":
			check(not store.load_state().ok,"first process has empty isolated profile")
			check(store.install_import(preview).ok,"browser JSON imported")
		"reopen":
			var read:=store.load_state()
			check(read.ok,"new process reopens imported profile")
			if read.ok:
				var state:Dictionary=read.data
				check(state.profile.profile_id==preview.profile_id,"browser profile identity preserved")
				check(state.profile.unlimited.get("weapon.smg",false),"archived permanent SMG entitlement")
				check(state.profile.legacy_forms.has("form.shotgun"),"legacy shotgun form entitlement")
				check(growth.knowledge_count("form.shotgun",state.run,state.profile)==4,"four effective blueprint sources")
				check(not growth.form_eligible("form.shotgun",state.run,state.profile),"fresh expedition still enforces current technology")
				check(growth.command("shelter_upgrade_weapon",{},state.run,state.profile).ok,"issued one migrated weapon at the safehouse")
				check(not growth.command("shelter_upgrade_weapon",{},state.run,state.profile).ok,"second issue blocked")
				check(store.save_state(state).ok,"equipped instance persisted")
		"verify":
			var read:=store.load_state()
			if read.ok:
				var run:Dictionary=read.data.run
				var item:Dictionary=run.items.get(run.equipped.get("2",""),{})
				check(item.get("content_id","")=="weapon.smg" and item.get("state",{}).get("reserve",0)==-1,"third process sees same equipped weapon with unlimited reserve")
				var dupe:=store.install_import(preview)
				check(dupe.get("already_imported",false),"reimport preserves live changes")
			else: check(false,"third process loads state")
	store.close_profile()
	quit(1 if failures else 0)
