extends RefCounted

var _directory := ""
var _marker := ""


func acquire(directory: String) -> bool:
	if owned():
		return true
	_directory = directory
	var token := Crypto.new().generate_random_bytes(12).hex_encode()
	var marker := "owner.%s.json" % token
	var claim := directory + "." + token
	if DirAccess.make_dir_absolute(claim) != OK:
		return false
	var file := FileAccess.open(claim.path_join(marker), FileAccess.WRITE)
	if file == null:
		DirAccess.remove_absolute(claim)
		return false
	var recorded := file.store_string(JSON.stringify({"pid": OS.get_process_id()}))
	file.flush()
	file.close()
	if recorded:
		_reclaim_retired()
		# An atomic directory rename publishes a nonempty lock. In particular,
		# removing an empty retired directory cannot remove a new owner's lock.
		if DirAccess.rename_absolute(claim, directory) == OK:
			_marker = marker
			return true
	DirAccess.remove_absolute(claim.path_join(marker))
	DirAccess.remove_absolute(claim)
	return false


func owned() -> bool:
	return not _marker.is_empty() and FileAccess.file_exists(_directory.path_join(_marker))


func release() -> void:
	if owned() and DirAccess.remove_absolute(_directory.path_join(_marker)) == OK:
		DirAccess.remove_absolute(_directory)
	_marker = ""


func _reclaim_retired() -> void:
	if not DirAccess.dir_exists_absolute(_directory):
		return
	var files := DirAccess.get_files_at(_directory)
	if files.is_empty():
		DirAccess.remove_absolute(_directory)
		return
	if files.size() != 1 or not files[0].begins_with("owner.") or not files[0].ends_with(".json"):
		return
	var marker := _directory.path_join(files[0])
	var parser := JSON.new()
	if parser.parse(FileAccess.get_file_as_string(marker)) != OK:
		return
	var owner: Variant = parser.data
	if not owner is Dictionary:
		return
	var pid: Variant = owner.get("pid")
	if not (pid is float or pid is int) or float(pid) != floorf(float(pid)) or float(pid) < 1.0 or float(pid) > 4294967295.0:
		return
	if not _verified_dead(int(pid)):
		return
	if DirAccess.remove_absolute(marker) == OK:
		DirAccess.remove_absolute(_directory)


func _verified_dead(pid: int) -> bool:
	if pid == OS.get_process_id():
		return false
	if OS.get_name() == "Linux":
		return not DirAccess.dir_exists_absolute("/proc/%d" % pid)
	if OS.get_name() != "Windows":
		return false
	# Godot's OS.is_process_running only tracks processes spawned by this
	# process. Inspect the actual Windows process list for another game process.
	var output := []
	var tool := OS.get_environment("SystemRoot").path_join("System32/tasklist.exe")
	if not FileAccess.file_exists(tool):
		return false
	var args := PackedStringArray(["/NH", "/FO", "CSV", "/FI", "PID eq %d" % pid])
	if OS.execute(tool, args, output, false) != OK or output.is_empty():
		return false
	var response := String(output[0]).strip_edges()
	if response.is_empty():
		return false
	for line: String in response.split("\n", false):
		if line.strip_edges().begins_with("\""):
			return false
	# tasklist reports the absence of a matching PID as a localized information
	# line, with a zero exit status and no CSV rows.
	return true
