extends RefCounted

# {"name": "plugin_update_sync_mirror_service_contracts"}

const PluginUpdateSyncMirrorServiceScript = preload("res://addons/godot_dotnet_mcp/plugin/runtime/plugin_update_sync_mirror_service.gd")


class MirrorProbe:
	extends PluginUpdateSyncMirrorServiceScript

	var truncate := true
	var lock_temp := false
	var fail_publish := false
	var fail_restore := false
	var capacity := -1

	func _replace_verified(path: String, content: PackedByteArray, snapshot: Dictionary) -> Dictionary:
		if capacity >= 0 and content.size() > capacity:
			return {"success": false, "error": "Simulated full disk"}
		var prior_size: int = snapshot.content.size()
		var result := super._replace_verified(path, content, snapshot)
		if capacity >= 0 and result.success:
			capacity += prior_size - content.size()
		return result

	func _move_to_empty(source: String, destination: String) -> Error:
		if fail_restore and source.ends_with(".bak"):
			return ERR_CANT_OPEN
		if fail_publish and source.ends_with(".tmp"):
			return ERR_CANT_OPEN
		return super._move_to_empty(source, destination)

	func _remove_sidecar(path: String) -> Error:
		if lock_temp and path.ends_with(".tmp"):
			return ERR_CANT_OPEN
		return super._remove_sidecar(path)

	var linked := ""
	var backups := 0
	var fail_listing := false
	var recreate := ""
	var change_after_backup := false

	func _store_candidate(file: FileAccess, content: PackedByteArray) -> void:
		file.store_buffer(content.slice(0, 1) if truncate else content)

	func _begin_listing(dir: DirAccess) -> Error:
		if fail_listing and dir.get_current_dir().ends_with("/child"):
			if not recreate.is_empty():
				var file := FileAccess.open(recreate, FileAccess.WRITE)
				file.store_string("replacement")
				file.close()
			return ERR_CANT_OPEN
		return super._begin_listing(dir)

	func is_link_path(path: String) -> bool:
		return path == linked or super.is_link_path(path)

	func _remember_rollback_state(state: Dictionary, path: String) -> Dictionary:
		backups += 1
		if backups == 2:
			return {"success": false, "error": "Simulated backup failure"}
		var result := super._remember_rollback_state(state, path)
		if change_after_backup:
			var writer := FileAccess.open(path, FileAccess.WRITE)
			writer.store_string("edited after backup")
			writer.close()
		return result


func run_case(_tree: SceneTree) -> Dictionary:
	var service = PluginUpdateSyncMirrorServiceScript.new()
	var probe := MirrorProbe.new()
	var root := "res://tests_tmp/plugin_update_sync_mirror_service_contract"
	var short_file := root.path_join("short.txt")
	_write_text(short_file, "original")
	var snapshot := {}
	var saved: Dictionary = service._remember_rollback_state(snapshot, short_file)
	if not saved.success:
		return _failure("Failed to snapshot the short-write fixture.", saved)
	var short_write := probe._replace_verified(short_file, "replacement".to_utf8_buffer(), snapshot[short_file])
	if short_write.success or FileAccess.get_file_as_string(short_file) != "original":
		return _failure("A short staged write must leave the destination intact.")
	if DirAccess.get_files_at(root).size() != 1:
		return _failure("Short writes must clean up their sidecar.")
	probe.truncate = false
	probe.fail_publish = true
	var failed := probe._replace_verified(short_file, "new".to_utf8_buffer(), snapshot[short_file])
	if failed.success or FileAccess.get_file_as_string(short_file) != "original" or DirAccess.get_files_at(root).size() != 1:
		return _failure("Failed publication must restore the captured original.")
	probe.fail_publish = false
	probe.truncate = true
	probe.lock_temp = true
	snapshot[short_file]["cleanup_error"] = "preserved.bak"
	var blocked := probe._replace_verified(short_file, "new".to_utf8_buffer(), snapshot[short_file])
	var recovery := probe._sync_error_after_rollback("blocked cleanup", snapshot)
	if blocked.success or not recovery.dirty or recovery.recovered or not str(recovery.rollback_error).contains(".tmp") or not str(recovery.rollback_error).contains("preserved.bak"):
		return _failure("Failed temporary cleanup must report a dirty recovery.", recovery)
	probe.truncate = false
	probe.lock_temp = false
	_remove_tree(root)
	_write_text(short_file, "original")
	snapshot[short_file].erase("cleanup_error")
	probe.fail_publish = true
	probe.lock_temp = true
	probe.fail_restore = true
	var interrupted_move := probe._replace_verified(short_file, "new".to_utf8_buffer(), snapshot[short_file])
	var cleanup := probe._sync_error_after_rollback("publication failed", snapshot)
	var details := str(cleanup.get("rollback_error", ""))
	if interrupted_move.success or not cleanup.dirty or not details.contains(".tmp") or not details.contains(".bak"):
		return _failure("Both cleanup failures must include the stranded paths.", cleanup)
	probe.fail_publish = false
	probe.lock_temp = false
	probe.fail_restore = false
	var retained := ""
	for entry in DirAccess.get_files_at(root):
		if entry.ends_with(".bak"):
			retained = root.path_join(entry)
	var retry := service.delete_stale_paths(root, {})
	if retained.is_empty() or not service.should_skip_path(retained.get_file()) or not retry.success or FileAccess.get_file_as_string(retained) != "original":
		return _failure("A cleanup retry must preserve the original file retained for manual recovery.")
	_remove_tree(root)
	var journal := {}
	for name in ["a", "b"]:
		var path := root.path_join(name)
		var old := "a".repeat(10) if name == "a" else "b"
		var updated := "x" if name == "a" else "y".repeat(16)
		_write_text(path, updated)
		journal[path] = {"existed": true, "content": old.to_utf8_buffer(), "written": updated.to_utf8_buffer()}
	probe.capacity = 4
	var restored := probe._rollback_written_files(journal)
	if not restored.success or FileAccess.get_file_as_string(root.path_join("a")) != "a".repeat(10) or FileAccess.get_file_as_string(root.path_join("b")) != "b":
		return _failure("Rollback must reclaim replacement space before staging a larger original.", restored)
	probe.capacity = -1
	_remove_tree(root)
	_write_text(short_file, "original")
	probe.change_after_backup = true
	var changed := probe.delete_stale_paths(root, {})
	if changed.success or FileAccess.get_file_as_string(short_file) != "edited after backup":
		return _failure("An intervening edit must block stale removal.")
	probe.change_after_backup = false
	probe.backups = 0
	_remove_tree(root)
	probe.linked = root.path_join("addons")
	var nested := probe.linked.path_join("godot_dotnet_mcp")
	if not probe.is_path_or_ancestor_link(nested, "plugin.cfg") or probe.delete_stale_paths(nested, {}).success:
		return _failure("A linked parent above the addon must block sync and cleanup.")
	probe.linked = ""
	_write_text(root.path_join("a.txt"), "first")
	_write_text(root.path_join("b.txt"), "second")
	var interrupted := probe.delete_stale_paths(root, {})
	if interrupted.success or not interrupted.get("recovered", false) or interrupted.get("dirty", true):
		return _failure("A later cleanup failure should roll back earlier removals.")
	if FileAccess.get_file_as_string(root.path_join("a.txt")) != "first" or FileAccess.get_file_as_string(root.path_join("b.txt")) != "second":
		return _failure("Interrupted stale cleanup must preserve both original files.")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(root.path_join("child")))
	probe.fail_listing = true
	var listing := probe.delete_stale_paths(root, {"b.txt": true})
	if listing.success or not listing.recovered or FileAccess.get_file_as_string(root.path_join("a.txt")) != "first":
		return _failure("A failed nested listing must restore earlier deletions.")
	probe.recreate = root.path_join("a.txt")
	var conflict := probe.delete_stale_paths(root, {"b.txt": true})
	if conflict.success or not conflict.dirty or conflict.recovered or FileAccess.get_file_as_string(probe.recreate) != "replacement":
		return _failure("A file recreated during cleanup must be preserved and recovery reported as incomplete.")
	if service.normalize_relative_path(" tools//node\\executor.gd ") != "tools/node/executor.gd":
		return _failure("PluginUpdateSyncMirrorService should normalize archive-relative paths.")
	for skipped_path in [
		"",
		"/absolute.gd",
		"../escape.gd",
		"tools/../escape.gd",
		"C:/absolute.gd",
		".git/config",
		"custom_tools/user.gd",
		".import/cache",
		"dotnet_bridge/bin/bridge.dll",
		"dotnet_bridge/obj/cache.tmp",
		"ui/generated.png.import"
	]:
		if not service.should_skip_path(str(skipped_path)):
			return _failure("PluginUpdateSyncMirrorService should skip unsafe or preserved path: %s" % str(skipped_path))
	if service.should_skip_path("tools/node/executor.gd"):
		return _failure("PluginUpdateSyncMirrorService should keep safe plugin files.")
	var files := PackedStringArray([
		"godot-dotnet-mcp-ref/README.md",
		"godot-dotnet-mcp-ref/addons/godot_dotnet_mcp/plugin.gd"
	])
	if service.find_archive_addon_prefix(files) != "godot-dotnet-mcp-ref/addons/godot_dotnet_mcp/":
		return _failure("PluginUpdateSyncMirrorService should find addon prefix inside GitHub archives.")
	if not service.validate_archive_files({"plugin.cfg": true, "plugin.gd": true, "ui/mcp_dock.tscn": true}).is_empty():
		return _failure("PluginUpdateSyncMirrorService should accept complete plugin archives.")
	if service.validate_archive_files({"plugin.cfg": true, "plugin.gd": true}).find("ui/mcp_dock.tscn") == -1:
		return _failure("PluginUpdateSyncMirrorService should report missing required archive files.")
	if not service.is_path_inside_root("res://addons/godot_dotnet_mcp", "res://addons/godot_dotnet_mcp/tools/node/executor.gd"):
		return _failure("PluginUpdateSyncMirrorService should allow paths inside the addon root.")
	if service.is_path_inside_root("res://addons/godot_dotnet_mcp", "res://addons/other/plugin.gd"):
		return _failure("PluginUpdateSyncMirrorService should reject paths outside the addon root.")
	var source := FileAccess.get_file_as_string("res://addons/godot_dotnet_mcp/plugin/runtime/plugin_update_sync_mirror_service.gd")
	for required in [
		"_remember_rollback_state(",
		"_rollback_written_files(",
		"_sync_error_after_rollback(",
		"rollback_error",
		"ROLLBACK_CREATED_DIRS_KEY",
		"_remember_created_directories(",
		"errors.append(",
		"verify_error := FileAccess.get_open_error()",
		"recovered"
	]:
		if source.find(required) == -1:
			return _failure("PluginUpdateSyncMirrorService should expose rollback-backed mirror sync internals: %s" % required)
	var rollback_state := {}
	var archive_state := {}
	for name in ["existing.gd", "fresh.gd"]:
		var edit_path := root.path_join(name)
		if name == "existing.gd":
			_write_text(edit_path, "before")
		var remember: Dictionary = service._remember_rollback_state(archive_state, edit_path)
		if not remember.success:
			return _failure("Failed to snapshot the edit fixture.", remember)
		archive_state[edit_path]["written"] = "archive".to_utf8_buffer()
		_write_text(edit_path, "concurrent")
	var edit_result: Dictionary = service._sync_error_after_rollback("interrupted", archive_state)
	if not edit_result.dirty or edit_result.recovered:
		return _failure("Concurrent edits must cause a dirty recovery.")
	for name in ["existing.gd", "fresh.gd"]:
		if FileAccess.get_file_as_string(root.path_join(name)) != "concurrent":
			return _failure("Recovery must preserve concurrently edited new and existing files.")
	var target_path := "res://tests_tmp/plugin_update_sync_mirror_service_contract/restore_target.gd"
	var survivor_path := "res://tests_tmp/plugin_update_sync_mirror_service_contract/survivor.gd"
	_remove_tree("res://tests_tmp/plugin_update_sync_mirror_service_contract")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(target_path.get_base_dir()))
	_write_text(target_path, "old")
	_write_text(survivor_path, "old survivor")
	var remember_result: Dictionary = service._remember_rollback_state(rollback_state, target_path)
	if not bool(remember_result.get("success", false)):
		_remove_tree("res://tests_tmp/plugin_update_sync_mirror_service_contract")
		return _failure("PluginUpdateSyncMirrorService test could not prepare rollback state.", remember_result)
	var survivor_remember_result: Dictionary = service._remember_rollback_state(rollback_state, survivor_path)
	if not bool(survivor_remember_result.get("success", false)):
		_remove_tree("res://tests_tmp/plugin_update_sync_mirror_service_contract")
		return _failure("PluginUpdateSyncMirrorService test could not prepare survivor rollback state.", survivor_remember_result)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(target_path))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(target_path))
	_write_text(survivor_path, "changed survivor")
	var failure_result: Dictionary = service._sync_error_after_rollback("forced failure", rollback_state)
	if bool(failure_result.get("success", true)) or not bool(failure_result.get("dirty", false)) or bool(failure_result.get("recovered", true)):
		_remove_tree("res://tests_tmp/plugin_update_sync_mirror_service_contract")
		return _failure("PluginUpdateSyncMirrorService should mark failed rollback attempts dirty and unrecovered.", failure_result)
	if str(failure_result.get("rollback_error", "")).is_empty():
		_remove_tree("res://tests_tmp/plugin_update_sync_mirror_service_contract")
		return _failure("PluginUpdateSyncMirrorService should include rollback failure diagnostics.", failure_result)
	if str(FileAccess.get_file_as_string(survivor_path)) != "old survivor":
		_remove_tree("res://tests_tmp/plugin_update_sync_mirror_service_contract")
		return _failure("PluginUpdateSyncMirrorService should continue best-effort rollback after one restore fails.", failure_result)
	var directory_rollback_state := {}
	var created_dir := "res://tests_tmp/plugin_update_sync_mirror_service_contract/new/nested"
	service._remember_created_directories(directory_rollback_state, "res://tests_tmp/plugin_update_sync_mirror_service_contract", created_dir)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(created_dir))
	var sibling := root.path_join("new/sibling")
	service._remember_created_directories(directory_rollback_state, root, sibling)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(sibling))
	var directory_result: Dictionary = service._sync_error_after_rollback("forced directory rollback", directory_rollback_state)
	if bool(directory_result.get("dirty", true)) or not bool(directory_result.get("recovered", false)):
		_remove_tree("res://tests_tmp/plugin_update_sync_mirror_service_contract")
		return _failure("PluginUpdateSyncMirrorService should report clean recovery when only created directories are removed.", directory_result)
	if DirAccess.dir_exists_absolute(ProjectSettings.globalize_path("res://tests_tmp/plugin_update_sync_mirror_service_contract/new")):
		_remove_tree("res://tests_tmp/plugin_update_sync_mirror_service_contract")
		return _failure("PluginUpdateSyncMirrorService should remove empty directories created by a failed mirror write.")
	_remove_tree("res://tests_tmp/plugin_update_sync_mirror_service_contract")
	return {"name": "plugin_update_sync_mirror_service_contracts", "success": true, "error": ""}


func _write_text(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(text)
		file.close()


func _remove_tree(path: String) -> void:
	var absolute_path := ProjectSettings.globalize_path(path)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(absolute_path)
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		if entry != "." and entry != "..":
			_remove_tree(path.path_join(entry))
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(absolute_path)


func _failure(message: String, details: Dictionary = {}) -> Dictionary:
	_remove_tree("res://tests_tmp/plugin_update_sync_mirror_service_contract")
	return {"name": "plugin_update_sync_mirror_service_contracts", "success": false, "error": message, "details": details}
