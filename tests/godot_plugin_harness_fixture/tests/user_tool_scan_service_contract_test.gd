extends RefCounted

const UserToolScanService = preload("res://addons/godot_dotnet_mcp/plugin/runtime/user_tool_scan_service.gd")

const SCAN_ROOT := "res://addons/godot_dotnet_mcp/custom_tools/scan_service_contract"


class InventoryProbe:
	extends "res://addons/godot_dotnet_mcp/tools/user/executor.gd"

	var reconciled := 0

	func _is_runtime_loading_enabled() -> bool:
		return true

	func _reconcile_script_inventory(_reason: String, snapshot: Dictionary) -> void:
		reconciled = snapshot.size()


func run_case(_tree: SceneTree) -> Dictionary:
	var source := FileAccess.get_file_as_string("res://addons/godot_dotnet_mcp/plugin/runtime/user_tool_scan_service.gd")
	if source.find("get_file_as_bytes") != -1 or source.find("get_file_as_string") != -1:
		return _failure("UserToolScanService should scan metadata without reading full script contents.")
	if source.find("DEFAULT_ENTRY_BUDGET_PER_TICK := 16") == -1:
		return _failure("UserToolScanService should keep the conservative default scan budget.")
	if source.find("func begin_scan() -> Dictionary:") == -1 or source.find("func continue_scan() -> Dictionary:") == -1:
		return _failure("UserToolScanService should expose explicit incremental scan steps.")
	if source.find("func get_status() -> Dictionary:") == -1:
		return _failure("UserToolScanService should expose lightweight status snapshots for diagnostics.")
	var last_error_reset_index := source.find("reset()", source.find("func begin_scan()"))
	var root_job_index := source.find("_scan_stack = [_make_scan_directory_job(_root_dir)]")
	if last_error_reset_index == -1 or root_job_index == -1 or last_error_reset_index > root_job_index:
		return _failure("UserToolScanService should clear stale errors before creating the root scan job so open failures remain visible.")

	_cleanup_root()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SCAN_ROOT))
	var created_paths: Array[String] = []
	for index in range(80):
		var path := "%s/scan_%02d.gd" % [SCAN_ROOT, index]
		created_paths.append(path)
		var file := FileAccess.open(path, FileAccess.WRITE)
		if file == null:
			_cleanup_root()
			return _failure("Failed to create scan fixture: %s" % path)
		file.store_string("extends RefCounted\n")
		file.close()

	var service = UserToolScanService.new()
	service.configure(SCAN_ROOT, 1)
	service._last_error = "stale"
	var one: Dictionary = service.begin_scan()
	if one.complete or not one.last_error.is_empty() or one.entries_processed > 1 or service._scan_stack.is_empty() or not service._scan_stack[0].get("dir") is DirAccess:
		service.reset()
		return _failure("A single step must leave a live cursor instead of enumerating all siblings.")
	service.reset()
	if service.is_scan_in_progress() or not service._scan_stack.is_empty():
		return _failure("Cancelling a scan must release all directory cursors.")
	service.configure(SCAN_ROOT, 16)
	var inventory := InventoryProbe.new()
	inventory._scan_service.configure(SCAN_ROOT, 80)
	var runtimes := {}
	var definitions := {}
	var runtime_service := preload("res://addons/godot_dotnet_mcp/tools/core/tool_loader_runtime_state_service.gd").new()
	var context := {
		"runtime_by_category": runtimes,
		"tool_definitions_by_category": definitions,
		"entries_by_category": {"user": {"allow_empty_definitions": true}},
		"instantiate_executor": func(_category, _reload, _reason): return {"success": true, "executor": inventory},
		"extract_tool_definitions": func(_category, executor): return executor.get_tools()
	}
	runtime_service.ensure_tool_definitions("user", context)
	if runtimes.get("user", {}).get("instance") != inventory:
		inventory._scan_service.reset()
		return _failure("Pending discovery must retain its executor during initialization.")
	inventory.get_tools()
	inventory.handles("missing")
	if inventory.reconciled != 0 or not inventory._scan_service.is_scan_in_progress():
		inventory._scan_service.reset()
		return _failure("An incomplete scan must not reconcile a partial inventory.")
	inventory.tick(0.0)
	if inventory.reconciled != 80:
		return _failure("The next tick must resume the scan and reconcile all scripts.")
	definitions["user"] = [{"name": "existing"}]
	var replacement := InventoryProbe.new()
	replacement._scan_service.configure(SCAN_ROOT, 80)
	context["instantiate_executor"] = func(_category, _reload, _reason): return {"success": true, "executor": replacement}
	var reloader := preload("res://addons/godot_dotnet_mcp/tools/core/tool_loader_reload_service.gd").new()
	var queued := reloader.reload_domain("user", context)
	if not queued.get("pending_domains", []).has("user") or definitions.user.size() != 1 or runtimes.user.instance != inventory:
		return _failure("Explicit reload must preserve existing tools while enumeration is pending.")
	if not reloader.advance_staged_user(0.0, context, queued) or runtimes.user.instance != replacement or runtimes.user.version != 2:
		return _failure("The completed scan must publish a fresh executor and version.")
	if not queued.pending_domains.is_empty() or not queued.reloaded_domains.has("user"):
		return _failure("Completed reloads must settle the pending status.")
	var final_executor := InventoryProbe.new()
	final_executor._scan_service.configure(SCAN_ROOT, 80)
	context["ordered_categories"] = ["user"]
	context["instantiate_executor"] = func(_category, _reload, _reason): return {"success": true, "executor": final_executor}
	var aggregate := reloader.reload_all_domains(context)
	if not aggregate.pending_domains.has("user") or aggregate.skipped_domains.has("user"):
		return _failure("Full reload must report pending discovery separately from skipped domains.")
	if not reloader.advance_staged_user(0.0, context, aggregate) or runtimes.user.instance != final_executor or runtimes.user.version != 3:
		return _failure("Full reload must swap the staged executor once discovery succeeds.")
	if not aggregate.pending_domains.is_empty() or not aggregate.reloaded_domains.has("user"):
		return _failure("Full reload must settle the pending user domain.")
	var interleaved := InventoryProbe.new()
	interleaved._scan_service.configure(SCAN_ROOT, 80)
	context["instantiate_executor"] = func(_category, _reload, _reason): return {"success": true, "executor": interleaved}
	var original := reloader.reload_domain("user", context)
	var newer := reloader.reload_domain("debug", context)
	var snapshot_before := newer.duplicate(true)
	if not reloader.advance_staged_user(0.0, context, newer) or newer != snapshot_before or not original.pending_domains.has("user"):
		return _failure("A staged result must not overwrite a newer reload request.")
	var first_result: Dictionary = service.begin_scan()
	var first_status: Dictionary = service.get_status()
	if bool(first_result.get("complete", false)):
		_cleanup_root()
		return _failure("Large user-tool scans should not complete in a single budgeted slice.")
	if not bool(first_status.get("scan_in_progress", false)):
		_cleanup_root()
		return _failure("Large user-tool scans should remain in progress after the first budgeted slice.")
	if int(first_status.get("scan_entries_processed", 0)) > 16:
		_cleanup_root()
		return _failure("UserToolScanService should not process more entries than the configured slice budget.")

	var final_result: Dictionary = first_result
	for _attempt in range(20):
		final_result = service.continue_scan()
		if bool(final_result.get("complete", false)):
			break
	if not bool(final_result.get("complete", false)):
		_cleanup_root()
		return _failure("UserToolScanService should complete a large scan after several slices.")
	if int(final_result.get("slices", 0)) <= 1:
		_cleanup_root()
		return _failure("UserToolScanService should report multi-slice completion for large scans.")
	var snapshot: Dictionary = final_result.get("snapshot", {})
	if snapshot.size() != created_paths.size():
		_cleanup_root()
		return _failure("UserToolScanService should include all discovered .gd files in the completed snapshot.")
	var sample_entry: Dictionary = snapshot.get(created_paths[0], {})
	if int(sample_entry.get("modified_unix", 0)) <= 0 or int(sample_entry.get("size_bytes", 0)) <= 0:
		_cleanup_root()
		return _failure("UserToolScanService should record file timestamp and size metadata.")
	var completed_status: Dictionary = service.get_status()
	if bool(completed_status.get("scan_in_progress", true)):
		_cleanup_root()
		return _failure("UserToolScanService status should clear scan_in_progress after completion.")
	if int(completed_status.get("last_scan_slices", 0)) <= 1:
		_cleanup_root()
		return _failure("UserToolScanService status should retain the last completed slice count.")

	var missing_service = UserToolScanService.new()
	missing_service.configure("%s/missing" % SCAN_ROOT, 16)
	var missing_result: Dictionary = missing_service.begin_scan()
	if not bool(missing_result.get("complete", false)) or not bool(missing_result.get("success", false)):
		_cleanup_root()
		return _failure("UserToolScanService should complete missing roots as empty snapshots.")
	if not (missing_result.get("snapshot", {}) as Dictionary).is_empty():
		_cleanup_root()
		return _failure("UserToolScanService should return an empty snapshot for missing roots.")

	_cleanup_root()
	return {
		"name": "user_tool_scan_service_contracts",
		"success": true,
		"error": "",
		"details": {
			"file_count": created_paths.size(),
			"slices": int(final_result.get("slices", 0))
		}
	}


func cleanup_case(_tree: SceneTree) -> void:
	_cleanup_root()


func _cleanup_root() -> void:
	var absolute_root := ProjectSettings.globalize_path(SCAN_ROOT)
	if DirAccess.dir_exists_absolute(absolute_root):
		_remove_directory_recursive(absolute_root)


func _remove_directory_recursive(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir != null:
		dir.list_dir_begin()
		var entry := dir.get_next()
		while not entry.is_empty():
			if entry != "." and entry != "..":
				var child_path := path.path_join(entry)
				if dir.current_is_dir():
					_remove_directory_recursive(child_path)
				else:
					DirAccess.remove_absolute(child_path)
			entry = dir.get_next()
		dir.list_dir_end()
	DirAccess.remove_absolute(path)


func _failure(message: String) -> Dictionary:
	return {
		"name": "user_tool_scan_service_contracts",
		"success": false,
		"error": message
	}
