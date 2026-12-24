@tool
extends RefCounted
class_name UserToolScanService

const DEFAULT_ENTRY_BUDGET_PER_TICK := 16

var _root_dir := ""
var _entry_budget_per_tick := DEFAULT_ENTRY_BUDGET_PER_TICK
var _scan_in_progress := false
var _scan_stack: Array = []
var _scan_snapshot_data: Dictionary = {}
var _entries_processed := 0
var _last_scan_duration_ms := 0.0
var _last_scan_slices := 0
var _last_error := ""


func configure(root_dir: String, entry_budget_per_tick: int = DEFAULT_ENTRY_BUDGET_PER_TICK) -> void:
	_root_dir = root_dir
	_entry_budget_per_tick = max(1, entry_budget_per_tick)
	reset()


func begin_scan() -> Dictionary:
	reset()
	_scan_in_progress = true
	_scan_stack = [_make_scan_directory_job(_root_dir)]
	return continue_scan()


func continue_scan() -> Dictionary:
	if not _scan_in_progress:
		return _complete_result(_scan_snapshot_data)
	var started_usec := Time.get_ticks_usec()
	var processed_this_slice := 0
	_last_scan_slices += 1
	while processed_this_slice < _entry_budget_per_tick and not _scan_stack.is_empty():
		var job: Dictionary = _scan_stack.back()
		var dir: DirAccess = job.get("dir")
		processed_this_slice += 1
		if dir == null:
			_scan_stack.pop_back()
			continue
		var entry := dir.get_next()
		if entry.is_empty():
			dir.list_dir_end()
			_scan_stack.pop_back()
			continue
		if entry.begins_with("."):
			continue
		_entries_processed += 1
		var child_path := str(job.path).path_join(entry)
		if dir.is_link(entry) and (dir.current_is_dir() or not _trusted_file_link(dir, entry, child_path)):
			continue
		if dir.current_is_dir():
			_scan_stack.append(_make_scan_directory_job(child_path))
		elif child_path.ends_with(".gd") and FileAccess.file_exists(child_path):
			_scan_snapshot_data[child_path.replace("\\", "/")] = {
				"modified_unix": int(FileAccess.get_modified_time(child_path)),
				"size_bytes": _get_file_size_bytes(child_path)
			}
	_last_scan_duration_ms = maxf(float(Time.get_ticks_usec() - started_usec) / 1000.0, 0.0)
	if _scan_stack.is_empty():
		var completed_snapshot := _scan_snapshot_data
		_scan_snapshot_data = {}
		return _complete_result(completed_snapshot)
	return _progress_result()


func reset(reset_last_metrics: bool = true) -> void:
	_scan_in_progress = false
	for job in _scan_stack:
		var dir: DirAccess = job.get("dir")
		if dir != null:
			dir.list_dir_end()
	_scan_stack.clear()
	_scan_snapshot_data.clear()
	_last_error = ""
	if reset_last_metrics:
		_entries_processed = 0
		_last_scan_duration_ms = 0.0
		_last_scan_slices = 0


func get_status() -> Dictionary:
	return {
		"scan_in_progress": _scan_in_progress,
		"scan_entries_processed": _entries_processed,
		"scan_pending_directories": _scan_stack.size(),
		"last_scan_duration_ms": _last_scan_duration_ms,
		"last_scan_slices": _last_scan_slices,
		"last_error": _last_error
	}


func is_scan_in_progress() -> bool:
	return _scan_in_progress


func _complete_result(snapshot: Dictionary) -> Dictionary:
	var result := {
		"success": _last_error.is_empty(),
		"error": _last_error,
		"complete": true,
		"snapshot": snapshot,
		"entries_processed": _entries_processed,
		"slices": _last_scan_slices,
		"last_scan_duration_ms": _last_scan_duration_ms,
		"last_error": _last_error
	}
	reset(false)
	return result


func _progress_result() -> Dictionary:
	return {
		"success": true,
		"complete": false,
		"snapshot": {},
		"entries_processed": _entries_processed,
		"slices": _last_scan_slices,
		"last_scan_duration_ms": _last_scan_duration_ms,
		"last_error": _last_error
	}


func _make_scan_directory_job(dir_path: String) -> Dictionary:
	if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(dir_path)):
		return {}
	var dir := DirAccess.open(dir_path)
	if dir == null or dir.list_dir_begin() != OK:
		_last_error = "watch_scan_open_failed"
		return {}
	# Retain the cursor so enumeration itself is charged to each slice.
	return {"path": dir_path, "dir": dir}


func _trusted_file_link(dir: DirAccess, entry: String, child_path: String) -> bool:
	var target := dir.read_link(entry)
	if target.is_empty():
		return false
	var root := ProjectSettings.globalize_path(_root_dir).replace("\\", "/").simplify_path().trim_suffix("/")
	if not target.is_absolute_path():
		target = ProjectSettings.globalize_path(child_path.get_base_dir()).path_join(target)
	target = ProjectSettings.globalize_path(target).replace("\\", "/").simplify_path()
	if OS.get_name() == "Windows":
		root = root.to_lower()
		target = target.to_lower()
	if not target.begins_with(root + "/"):
		return false
	var current := root
	for part in target.trim_prefix(root + "/").split("/", false):
		var parent := DirAccess.open(current)
		if parent == null or parent.is_link(part):
			return false
		current = current.path_join(part)
	return FileAccess.file_exists(target)


func _get_file_size_bytes(path: String) -> int:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return -1
	return int(file.get_length())
