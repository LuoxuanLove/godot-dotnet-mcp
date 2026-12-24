extends RefCounted

const FilesystemExecutorScript = preload("res://addons/godot_dotnet_mcp/tools/filesystem/executor.gd")

const TEMP_ROOT := "res://Tmp/godot_dotnet_mcp_filesystem_contracts"


class SwitchBeforeAppend:
	extends FilesystemExecutorScript

	func _create_text(path: String, content: String) -> Error:
		var competitor := FileAccess.open(path, FileAccess.WRITE)
		if competitor == null:
			return ERR_CANT_CREATE
		competitor.store_string("competing writer")
		competitor.close()
		return super._create_text(path, content)

	func _open_existing(path: String) -> FileAccess:
		var replacement := FileAccess.open(path, FileAccess.WRITE)
		if replacement == null:
			return null
		replacement.store_buffer(PackedByteArray([65, 0, 66]))
		replacement.close()
		return super._open_existing(path)


class ConcurrentEditProbe:
	extends FilesystemExecutorScript

	var first_path := ""
	var second_path := ""
	var edit_second := false

	func _store_text(_file: FileAccess, _content: String) -> bool:
		return false

	func _create_text(_path: String, _content: String) -> Error:
		return ERR_FILE_CANT_WRITE

	func _guard_protected_plugin_write(path: String) -> Dictionary:
		if first_path.is_empty():
			first_path = path
		elif first_path != path:
			second_path = path
			var writer := FileAccess.open(path if edit_second else first_path, FileAccess.WRITE)
			writer.store_buffer(PackedByteArray([65, 0, 66]))
			writer.close()
		return super._guard_protected_plugin_write(path)


func run_case(_tree: SceneTree) -> Dictionary:
	var executor = FilesystemExecutorScript.new()

	_remove_tree(TEMP_ROOT)
	if ResourceLoader.exists("res://addons/godot_dotnet_mcp/tools/filesystem_tools.gd"):
		return _failure("filesystem_tools.gd should be removed once the split executor becomes the only stable entry.")
	if FileAccess.file_exists("res://addons/godot_dotnet_mcp/tools/filesystem_tools.gd.uid"):
		return _failure("filesystem_tools.gd.uid should be removed with the legacy filesystem monolith.")

	var tool_defs: Array[Dictionary] = executor.get_tools()
	if tool_defs.size() != 6:
		return _failure("Filesystem executor should expose 6 canonical tool definitions after retiring the file compatibility alias.")

	var expected_names := ["directory", "file_read", "file_write", "file_manage", "json", "search"]
	var actual_names: Array[String] = []
	for tool_def in tool_defs:
		actual_names.append(str(tool_def.get("name", "")))
	for expected_name in expected_names:
		if not actual_names.has(expected_name):
			return _failure("Filesystem executor is missing tool definition '%s'." % expected_name)
	if actual_names.has("file"):
		return _failure("Filesystem executor should not expose the retired file compatibility alias.")
	var removed_alias_result: Dictionary = executor.execute("file", {"action": "read", "path": "res://project.godot"})
	if bool(removed_alias_result.get("success", false)):
		return _failure("Filesystem executor should not execute the retired file compatibility alias.")

	var directory_create_result: Dictionary = executor.execute("directory", {
		"action": "create",
		"path": TEMP_ROOT.path_join("data")
	})
	if not bool(directory_create_result.get("success", false)):
		return _failure("Directory create failed through the split directory service.")

	var file_write_path := TEMP_ROOT.path_join("data").path_join("notes.txt")
	var file_write_result: Dictionary = executor.execute("file_write", {
		"action": "write",
		"path": file_write_path,
		"content": "future architecture only"
	})
	if not bool(file_write_result.get("success", false)):
		return _failure("File write failed through the split file_write service.")

	var file_read_result: Dictionary = executor.execute("file_read", {
		"action": "read",
		"path": file_write_path
	})
	if not bool(file_read_result.get("success", false)):
		return _failure("File read failed through the split file_read service.")
	if str(file_read_result.get("data", {}).get("content", "")) != "future architecture only":
		return _failure("File read returned unexpected content after split.")

	var copied_path := TEMP_ROOT.path_join("data").path_join("notes_copy.txt")
	var file_copy_result: Dictionary = executor.execute("file_manage", {
		"action": "copy",
		"source": file_write_path,
		"dest": copied_path
	})
	if not bool(file_copy_result.get("success", false)):
		return _failure("File copy failed through the split file_manage service.")

	var json_path := TEMP_ROOT.path_join("data").path_join("config.json")
	var json_write_result: Dictionary = executor.execute("json", {
		"action": "write",
		"path": json_path,
		"data": {
			"project": {
				"mode": "future"
			}
		}
	})
	if not bool(json_write_result.get("success", false)):
		return _failure("JSON write failed through the split json service.")

	var json_get_result: Dictionary = executor.execute("json", {
		"action": "get_value",
		"path": json_path,
		"key": "project.mode"
	})
	if not bool(json_get_result.get("success", false)):
		return _failure("JSON get_value failed through the split json service.")
	if str(json_get_result.get("data", {}).get("value", "")) != "future":
		return _failure("JSON get_value returned unexpected data after split.")

	var search_find_result: Dictionary = executor.execute("search", {
		"action": "find_files",
		"pattern": "*.json",
		"path": TEMP_ROOT,
		"recursive": true
	})
	if not bool(search_find_result.get("success", false)):
		return _failure("Search find_files failed through the split search service.")

	var search_grep_result: Dictionary = executor.execute("search", {
		"action": "grep",
		"pattern": "future architecture",
		"path": TEMP_ROOT,
		"filter": "*.txt",
		"recursive": true
	})
	if not bool(search_grep_result.get("success", false)):
		return _failure("Search grep failed through the split search service.")

	var search_replace_result: Dictionary = executor.execute("search", {
		"action": "find_and_replace",
		"find": "future architecture",
		"replace": "current architecture",
		"path": TEMP_ROOT,
		"filter": "*.txt",
		"recursive": true
	})
	if not bool(search_replace_result.get("success", false)):
		return _failure("Search find_and_replace failed through the split search service.")
	if int(search_replace_result.get("data", {}).get("files_modified", -1)) != 2:
		return _failure("Search find_and_replace should update both text files in the temporary tree.")

	var replaced_read_result: Dictionary = executor.execute("file_read", {
		"action": "read",
		"path": file_write_path
	})
	if not bool(replaced_read_result.get("success", false)):
		return _failure("File read failed after search find_and_replace.")
	if str(replaced_read_result.get("data", {}).get("content", "")) != "current architecture only":
		return _failure("Search find_and_replace returned success without updating file content.")

	var binary_write_result: Dictionary = executor.execute("file_write", {
		"action": "write",
		"path": TEMP_ROOT.path_join("data").path_join("image.png"),
		"content": "not really a png"
	})
	if bool(binary_write_result.get("success", false)):
		return _failure("File write should reject binary/image extensions for text writes.")
	if str(binary_write_result.get("error_code", "")) != "project_text_file_required":
		return _failure("File write binary-extension rejection should include project_text_file_required.")

	var late_binary := TEMP_ROOT.path_join("data/late.dat")
	var original := "prefix".repeat(12000).to_utf8_buffer()
	original.append(0)
	var fixture := FileAccess.open(late_binary, FileAccess.WRITE)
	if fixture == null:
		return _failure("Unable to create the late binary fixture.")
	fixture.store_buffer(original)
	fixture.close()
	for operation in ["write", "append"]:
		var denied: Dictionary = executor.execute("file_write", {"action": operation, "path": late_binary, "content": "changed"})
		if denied.get("error_code") != "project_text_file_required" or FileAccess.get_file_as_bytes(late_binary) != original:
			return _failure("Writes must preserve binary data beyond the first chunk.")
	var skipped: Dictionary = executor.execute("search", {
		"action": "find_and_replace", "find": "prefix", "replace": "changed",
		"path": TEMP_ROOT.path_join("data"), "filter": "*.dat", "recursive": false
	})
	if not skipped.get("success", false) or skipped.get("data", {}).get("skipped_file_count") != 1 or FileAccess.get_file_as_bytes(late_binary) != original:
		return _failure("Search and replace must skip files with late binary data.")

	var binary_fixture_path := TEMP_ROOT.path_join("data").path_join("asset.png")
	var image := Image.create(2, 2, false, Image.FORMAT_RGBA8)
	image.fill(Color(1.0, 0.0, 0.0, 1.0))
	image.save_png(ProjectSettings.globalize_path(binary_fixture_path))
	var binary_replace_result: Dictionary = executor.execute("search", {
		"action": "find_and_replace",
		"find": "PNG",
		"replace": "TXT",
		"path": TEMP_ROOT.path_join("data"),
		"filter": "*.png",
		"recursive": false
	})
	if not bool(binary_replace_result.get("success", false)):
		return _failure("Search find_and_replace should succeed while skipping binary candidates.")
	if int(binary_replace_result.get("data", {}).get("files_modified", -1)) != 0:
		return _failure("Search find_and_replace should not modify binary candidates.")
	if int(binary_replace_result.get("data", {}).get("skipped_file_count", -1)) < 1:
		return _failure("Search find_and_replace should report skipped binary candidates.")

	var plugin_cfg_content := FileAccess.get_file_as_string("res://addons/godot_dotnet_mcp/plugin.cfg")
	var protected_replace_result: Dictionary = executor.execute("search", {
		"action": "find_and_replace",
		"find": "Godot .NET MCP",
		"replace": "Unsafe Plugin Rewrite",
		"path": "res://addons/godot_dotnet_mcp/plugin.cfg",
		"filter": "*.cfg",
		"recursive": false
	})
	if bool(protected_replace_result.get("success", false)):
		return _failure("Search find_and_replace should reject protected plugin writes.")
	if FileAccess.get_file_as_string("res://addons/godot_dotnet_mcp/plugin.cfg") != plugin_cfg_content:
		return _failure("Search find_and_replace should leave protected plugin files unchanged.")

	var directory_files_result: Dictionary = executor.execute("directory", {
		"action": "get_files",
		"path": TEMP_ROOT,
		"filter": "*.txt",
		"recursive": true
	})
	if not bool(directory_files_result.get("success", false)):
		return _failure("Directory get_files failed through the split directory service.")
	var directory_files_data: Dictionary = directory_files_result.get("data", {})
	var directory_count_only_result: Dictionary = executor.execute("directory", {
		"action": "get_files",
		"path": TEMP_ROOT,
		"filter": "*.txt",
		"recursive": true,
		"count_only": true
	})
	if not bool(directory_count_only_result.get("success", false)):
		return _failure("Directory get_files count_only failed through the split directory service.")
	var directory_count_only_data: Dictionary = directory_count_only_result.get("data", {})
	if int(directory_count_only_data.get("count", -1)) != int(directory_files_data.get("count", -2)):
		return _failure("Directory get_files count_only should match normal get_files count.")
	if directory_count_only_data.has("files"):
		return _failure("Directory get_files count_only should not return a files array.")
	if not bool(directory_count_only_data.get("count_only", false)):
		return _failure("Directory get_files count_only should mark the response as count_only.")
	var directory_bulk_count_only_result: Dictionary = executor.execute("directory", {
		"action": "get_files",
		"path": TEMP_ROOT,
		"filters": ["*.txt", "*.json"],
		"recursive": true,
		"count_only": true
	})
	if not bool(directory_bulk_count_only_result.get("success", false)):
		return _failure("Directory get_files bulk count_only failed through the split directory service.")
	var directory_bulk_count_only_data: Dictionary = directory_bulk_count_only_result.get("data", {})
	if directory_bulk_count_only_data.has("files"):
		return _failure("Directory get_files bulk count_only should not return a files array.")
	if not bool(directory_bulk_count_only_data.get("count_only", false)):
		return _failure("Directory get_files bulk count_only should mark the response as count_only.")
	var counts_by_filter = directory_bulk_count_only_data.get("counts_by_filter", {})
	if not (counts_by_filter is Dictionary):
		return _failure("Directory get_files bulk count_only should return counts_by_filter.")
	var bulk_counts: Dictionary = counts_by_filter
	if int(bulk_counts.get("*.txt", -1)) != int(directory_files_data.get("count", -2)):
		return _failure("Directory get_files bulk count_only should match the single-filter txt count.")
	if int(bulk_counts.get("*.json", -1)) != int(search_find_result.get("data", {}).get("count", -2)):
		return _failure("Directory get_files bulk count_only should count json files in the same traversal.")

	var guard_cases: Array[Dictionary] = [
		{
			"tool": "directory",
			"args": {"action": "list", "path": "user://outside"}
		},
		{
			"tool": "file_read",
			"args": {"action": "read", "path": "res://../project.godot"}
		},
		{
			"tool": "file_write",
			"args": {"action": "write", "path": "/tmp/godot_dotnet_mcp_outside.txt", "content": "outside"}
		},
		{
			"tool": "file_manage",
			"args": {"action": "copy", "source": file_write_path, "dest": "res://Tmp/../outside_copy.txt"}
		},
		{
			"tool": "json",
			"args": {"action": "read", "path": "file://outside.json"}
		},
		{
			"tool": "json",
			"args": {"action": "read", "path": "file:/outside.json"}
		},
		{
			"tool": "search",
			"args": {"action": "find_files", "pattern": "*.gd", "path": "res://Tmp/./bad"}
		}
	]
	for guard_case in guard_cases:
		var guard_result: Dictionary = executor.execute(str(guard_case.get("tool", "")), guard_case.get("args", {}))
		if bool(guard_result.get("success", false)):
			return _failure("Filesystem executor should reject unsafe project path case: %s" % str(guard_case))
		if str(guard_result.get("error_code", "")) != "project_path_outside_project":
			return _failure("Filesystem executor unsafe path rejection should include project_path_outside_project error_code.")

	var plugin_write_guard_result: Dictionary = executor.execute("file_write", {
		"action": "write",
		"path": "res://ADDONS/godot_dotnet_mcp/unsafe.txt",
		"content": "plugin"
	})
	if bool(plugin_write_guard_result.get("success", false)):
		return _failure("Filesystem executor should reject protected plugin writes case-insensitively.")

	var probe := ConcurrentEditProbe.new()
	var append_path := TEMP_ROOT.path_join("unicode.txt")
	var latin_path := TEMP_ROOT.path_join("legacy.txt")
	var legacy := PackedByteArray([99, 97, 102, 233])
	var legacy_file := FileAccess.open(latin_path, FileAccess.WRITE)
	if legacy_file == null:
		return _failure("Could not create the non-UTF-8 fixture.")
	legacy_file.store_buffer(legacy)
	legacy_file.close()
	var rejected: Dictionary = executor.execute("file_write", {"action": "append", "path": latin_path, "content": "!"})
	if rejected.get("success", true) or FileAccess.get_file_as_bytes(latin_path) != legacy:
		return _failure("An invalid UTF-8 append must preserve the source bytes.")
	for expected in [1, 2]:
		var appended: Dictionary = executor.execute("file_write", {"action": "append", "path": append_path, "content": "猫"})
		if appended.get("data", {}).get("size") != expected or FileAccess.get_file_as_string(append_path) != "猫".repeat(expected):
			return _failure("New and existing appends must report character counts.")
	for name in ["one.queue", "two.queue"]:
		var queued := FileAccess.open(TEMP_ROOT.path_join(name), FileAccess.WRITE)
		if queued == null:
			return _failure("Failed to create queue fixture.")
		queued.store_string("old")
		queued.close()
	var conflict: Dictionary = probe.execute("search", {
		"action": "find_and_replace", "find": "old", "replace": "new",
		"path": TEMP_ROOT, "filter": "*.queue", "recursive": false
	})
	if conflict.get("success", true) or probe.first_path.is_empty() or FileAccess.get_file_as_bytes(probe.first_path) != PackedByteArray([65, 0, 66]):
		return _failure("A queued replacement must preserve a same-length concurrent binary edit.")
	var reset := FileAccess.open(probe.first_path, FileAccess.WRITE)
	if reset == null:
		return _failure("Could not restore the queue fixture.")
	reset.store_string("old")
	reset.close()
	var second := ConcurrentEditProbe.new()
	second.edit_second = true
	var later: Dictionary = second.execute("search", {
		"action": "find_and_replace", "find": "old", "replace": "new",
		"path": TEMP_ROOT, "filter": "*.queue", "recursive": false
	})
	if later.get("success", true) or second.second_path.is_empty() or FileAccess.get_file_as_string(second.first_path) != "old" or FileAccess.get_file_as_bytes(second.second_path) != PackedByteArray([65, 0, 66]):
		return _failure("Batch preflight must catch a conflict in the second queued file.")
	if later.get("data", {}).get("partial_write", true) or later.get("data", {}).get("modified_files") != []:
		return _failure("Batch preflight must report that no writes were committed.")
	var failed_store: Dictionary = ConcurrentEditProbe.new().execute("file_write", {"action": "append", "path": append_path, "content": "!"})
	if failed_store.get("success", true) or FileAccess.get_file_as_string(append_path) != "猫猫":
		return _failure("A failed store must not report success after flushing.")
	var failed_create: Dictionary = ConcurrentEditProbe.new().execute("file_write", {"action": "append", "path": TEMP_ROOT.path_join("failed-create.txt"), "content": "!"})
	if failed_create.get("success", true):
		return _failure("A failed store during append creation must report failure.")
	for action in ["write", "append"]:
		var missing := TEMP_ROOT.path_join("race-" + action + ".txt")
		var raced: Dictionary = SwitchBeforeAppend.new().execute("file_write", {"action": action, "path": missing, "content": "!"})
		if raced.get("success", true) or raced.get("error_code") != "file_conflict" or raced.get("data", {}).get("code") != "file_conflict" or FileAccess.get_file_as_string(missing) != "competing writer":
			return _failure("Exclusive creation must preserve a competing " + action + " target.")
	var fault = load("res://HeadlessCSharpBootstrap.cs").new()
	var recovered: bool = fault.VerifyFailedPublication(TEMP_ROOT.path_join("failed-publication.txt"))
	var permissions: bool = fault.MatchesCreationMode(file_write_path) and fault.MatchesCreationMode(append_path)
	fault.free()
	if not permissions:
		return _failure("New files must follow the same creation mode as an ordinary project file.")
	if not recovered:
		return _failure("A failed staged write must leave the new path available for a clean retry.")
	var switched: Dictionary = SwitchBeforeAppend.new().execute("file_write", {"action": "append", "path": append_path, "content": "!"})
	if switched.get("success", true) or FileAccess.get_file_as_bytes(append_path) != PackedByteArray([65, 0, 66]):
		return _failure("An append must verify the file actually opened for writing.")
	var single := TEMP_ROOT.path_join("single.failed")
	var original_file := FileAccess.open(single, FileAccess.WRITE)
	if original_file == null:
		return _failure("Could not prepare a single replacement fixture.")
	original_file.store_string("old")
	original_file.close()
	var partial: Dictionary = ConcurrentEditProbe.new().execute("search", {
		"action": "find_and_replace", "find": "old", "replace": "new",
		"path": TEMP_ROOT, "filter": "*.failed", "recursive": false
	})
	var info: Dictionary = partial.get("data", {})
	if partial.get("success", true) or info.get("partial_write", true) or info.get("error_code", OK) == OK or info.get("modified_files") != []:
		return _failure("Failed replacement must report the actual disk state.")
	if FileAccess.get_file_as_string(single) != "old":
		return _failure("A failed store with no bytes written must preserve the existing file.")
	for tool in ["file_write", "search"]:
		var seed: Dictionary = executor.execute("file_write", {"action": "write", "path": single, "content": "old"})
		if not seed.get("success", false):
			return _failure("Could not prepare the switch-before-open fixture.")
		var args := {"action": "write", "path": single, "content": "x"}
		if tool == "search":
			args = {"action": "find_and_replace", "find": "old", "replace": "x", "path": TEMP_ROOT, "filter": "*.failed", "recursive": false}
		var result: Dictionary = SwitchBeforeAppend.new().execute(tool, args)
		if result.get("success", true) or FileAccess.get_file_as_bytes(single) != PackedByteArray([65, 0, 66]):
			return _failure("A changed target must survive " + tool)
		var clean := DirAccess.remove_absolute(ProjectSettings.globalize_path(single))
		if clean != OK:
			return _failure("Could not clean the switch-before-open fixture.")

	return {
		"name": "filesystem_tool_executor_contracts",
		"success": true,
		"error": "",
		"details": {
			"tool_count": tool_defs.size(),
			"txt_file_count": int(directory_files_result.get("data", {}).get("count", 0)),
			"json_match_count": int(search_find_result.get("data", {}).get("count", 0)),
			"grep_match_count": int(search_grep_result.get("data", {}).get("count", 0)),
			"copied_path": copied_path
		}
	}


func cleanup_case(_tree: SceneTree) -> void:
	_remove_tree(TEMP_ROOT)


func _remove_tree(path: String) -> void:
	var absolute_path := ProjectSettings.globalize_path(path)
	if not DirAccess.dir_exists_absolute(absolute_path):
		return
	_remove_tree_absolute(absolute_path)


func _remove_tree_absolute(absolute_path: String) -> void:
	var dir = DirAccess.open(absolute_path)
	if dir == null:
		DirAccess.remove_absolute(absolute_path)
		return

	dir.list_dir_begin()
	var entry = dir.get_next()
	while entry != "":
		if entry != "." and entry != "..":
			var child_path := absolute_path.path_join(entry)
			if dir.current_is_dir():
				_remove_tree_absolute(child_path)
			else:
				DirAccess.remove_absolute(child_path)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(absolute_path)


func _failure(message: String) -> Dictionary:
	return {
		"name": "filesystem_tool_executor_contracts",
		"success": false,
		"error": message
	}
