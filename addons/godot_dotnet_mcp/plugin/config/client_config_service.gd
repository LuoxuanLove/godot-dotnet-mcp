@tool
extends RefCounted
class_name ClientConfigService

const ConfigPathsScript = preload("res://addons/godot_dotnet_mcp/plugin/config/config_paths.gd")
const AsyncProcessRunner = preload("res://addons/godot_dotnet_mcp/plugin/runtime/async_process_runner.gd")
const MCP_SERVER_KEY := "godot-mcp"
const CLI_COMMAND_TIMEOUT_MSEC := 30000
const CLI_COMMAND_OUTPUT_LIMIT_BYTES := 64 * 1024

var _process_runner := AsyncProcessRunner.new()


func dispose() -> void:
	_process_runner.cancel_all()


func get_claude_config_path() -> String:
	return ConfigPathsScript.get_claude_config_path()


func get_cursor_config_path() -> String:
	return ConfigPathsScript.get_cursor_config_path()


func get_trae_config_path() -> String:
	return ConfigPathsScript.get_trae_config_path()


func get_antigravity_config_hint_path() -> String:
	return ConfigPathsScript.get_antigravity_config_hint_path()


func get_antigravity_mcp_config_path() -> String:
	return ConfigPathsScript.get_antigravity_mcp_config_path()


func get_gemini_config_path(scope: String = "user") -> String:
	if scope == "project":
		return ConfigPathsScript.get_gemini_project_config_path(ProjectSettings.globalize_path("res://").replace("\\", "/").trim_suffix("/"))
	return ConfigPathsScript.get_gemini_config_path()


func get_codex_config_path() -> String:
	return ConfigPathsScript.get_codex_config_path()


func get_opencode_config_path() -> String:
	return ConfigPathsScript.get_opencode_config_path()


func get_windsurf_config_path() -> String:
	return ConfigPathsScript.get_windsurf_config_path()


func get_cline_config_path() -> String:
	return ConfigPathsScript.get_cline_config_path()


func get_roo_config_path() -> String:
	return ConfigPathsScript.get_roo_config_path()


func get_qwen_config_path(scope: String = "user") -> String:
	if scope == "project":
		return ConfigPathsScript.get_qwen_project_config_path(ProjectSettings.globalize_path("res://").replace("\\", "/").trim_suffix("/"))
	return ConfigPathsScript.get_qwen_config_path()


func get_cherry_studio_config_hint_path() -> String:
	return ConfigPathsScript.get_cherry_studio_config_hint_path()


func get_url_config(host: String, port: int) -> String:
	return ConfigPathsScript.get_url_config(host, port)


func get_http_url_config(host: String, port: int) -> String:
	return ConfigPathsScript.get_http_url_config(host, port)




func get_opencode_remote_config(host: String, port: int) -> String:
	return ConfigPathsScript.get_opencode_remote_config(host, port)


func get_claude_code_command(scope: String, host: String, port: int) -> String:
	return ConfigPathsScript.get_claude_code_command(scope, host, port)


func get_codex_command(host: String, port: int) -> String:
	return ConfigPathsScript.get_codex_command(host, port)


func get_gemini_command(scope: String, host: String, port: int) -> String:
	return ConfigPathsScript.get_gemini_command(scope, host, port)


func get_qwen_command(scope: String, host: String, port: int) -> String:
	return ConfigPathsScript.get_qwen_command(scope, host, port)




func preflight_write_config(config_type: String, filepath: String, new_config: String) -> Dictionary:
	var prepared = _prepare_new_config(new_config, config_type)
	if not bool(prepared.get("success", false)):
		prepared["config_type"] = config_type
		prepared["path"] = filepath
		return prepared

	var result := {
		"success": true,
		"config_type": config_type,
		"path": filepath,
		"status": "missing",
		"requires_confirmation": false,
		"has_existing_file": FileAccess.file_exists(filepath),
		"target_digest": new_config.sha256_text(),
		"backup_path": _get_backup_path(filepath),
		"server_names": prepared.get("server_names", PackedStringArray())
	}

	if not bool(result.get("has_existing_file", false)):
		return result

	var existing_read = _read_text_file(filepath)
	if not bool(existing_read.get("success", false)):
		return {
			"success": false,
			"config_type": config_type,
			"path": filepath,
			"error": "precheck_read_error"
		}

	var existing_text = str(existing_read.get("text", ""))
	result["source_digest"] = existing_text.sha256_text()
	if existing_text.strip_edges().is_empty():
		result["status"] = "empty"
		return result

	var json = JSON.new()
	if json.parse(existing_text) != OK:
		result["status"] = "invalid_json"
		result["requires_confirmation"] = true
		return result

	var existing_root = json.get_data()
	if not (existing_root is Dictionary):
		result["status"] = "incompatible_root"
		result["requires_confirmation"] = true
		return result

	var container_key = _get_server_container_key(config_type)
	if existing_root.has(container_key) and not (existing_root.get(container_key) is Dictionary):
		result["status"] = "incompatible_mcp" if config_type == "opencode" else "incompatible_mcp_servers"
		result["requires_confirmation"] = true
		return result

	var mcp_servers: Dictionary = existing_root.get(container_key, {})
	var conflicting_servers := PackedStringArray()
	for server_name in result.get("server_names", PackedStringArray()):
		var server_key := str(server_name)
		if not mcp_servers.has(server_key):
			continue
		var existing_entry = mcp_servers.get(server_key)
		if not _is_managed_server_entry(config_type, existing_entry):
			conflicting_servers.append(server_key)
	if not conflicting_servers.is_empty():
		result["status"] = "conflicting_server_entry"
		result["requires_confirmation"] = true
		result["conflicting_servers"] = conflicting_servers
		return result

	result["status"] = "mergeable"
	return result


func write_config_file(config_type: String, filepath: String, new_config: String, options: Dictionary = {}) -> Dictionary:
	var prepared = _prepare_new_config(new_config, config_type)
	if not bool(prepared.get("success", false)):
		prepared["config_type"] = config_type
		prepared["path"] = filepath
		return prepared

	var preflight = options.get("preflight", {})
	var current := preflight_write_config(config_type, filepath, new_config)
	if not current.get("success", false):
		return current
	if preflight is Dictionary and not preflight.is_empty():
		for field in ["path", "config_type", "status", "source_digest", "target_digest", "server_names"]:
			if preflight.get(field) != current.get(field):
				return {"success": false, "error": "precheck_confirmation_required", "path": filepath, "status": current.status}
	preflight = current

	var preflight_status = str(preflight.get("status", "missing"))
	var allow_incompatible_overwrite = bool(options.get("allow_incompatible_overwrite", false))
	if _preflight_requires_confirmation(preflight_status) and not allow_incompatible_overwrite:
		return {
			"success": false,
			"error": "precheck_confirmation_required",
			"path": filepath,
			"status": preflight_status,
			"backup_path": str(preflight.get("backup_path", _get_backup_path(filepath)))
		}

	var new_servers: Dictionary = prepared.get("new_servers", {})
	var final_config: Dictionary = {}
	var had_existing_file = bool(preflight.get("has_existing_file", FileAccess.file_exists(filepath)))
	var backup_path := ""

	if had_existing_file:
		var backup_result = _backup_existing_file(filepath)
		if not bool(backup_result.get("success", false)):
			return {
				"success": false,
				"error": "backup_error",
				"path": filepath,
				"backup_path": str(backup_result.get("backup_path", _get_backup_path(filepath)))
			}
		backup_path = str(backup_result.get("backup_path", ""))

	var container_key = _get_server_container_key(config_type)
	if preflight_status in ["mergeable", "conflicting_server_entry"]:
		var existing_read = _read_text_file(filepath)
		if not bool(existing_read.get("success", false)):
			return {
				"success": false,
				"error": "precheck_read_error",
				"path": filepath
			}
		var existing_text = str(existing_read.get("text", ""))
		if existing_text.sha256_text() != preflight.source_digest:
			return {"success": false, "error": "precheck_confirmation_required", "path": filepath, "backup_path": backup_path}
		var json := JSON.new()
		if json.parse(existing_text) != OK or not json.data is Dictionary or not json.data.get(container_key, {}) is Dictionary:
			return {"success": false, "error": "precheck_confirmation_required", "path": filepath, "backup_path": backup_path}
		final_config = json.data
	var merged_servers = final_config.get(container_key, {})
	if not (merged_servers is Dictionary):
		merged_servers = {}

	for server_name in new_servers.keys():
		merged_servers[server_name] = new_servers[server_name]

	final_config[container_key] = merged_servers

	var dir_path = filepath.get_base_dir()
	if not DirAccess.dir_exists_absolute(dir_path):
		var err = DirAccess.make_dir_recursive_absolute(dir_path)
		if err != OK:
			return {"success": false, "error": "dir_error", "path": dir_path}

	# Backup and directory creation can yield time to another client.
	if FileAccess.file_exists(filepath) != had_existing_file:
		return {"success": false, "error": "precheck_confirmation_required", "path": filepath}
	if had_existing_file:
		var latest := _read_text_file(filepath)
		if not latest.success or str(latest.text).sha256_text() != preflight.source_digest:
			return {"success": false, "error": "precheck_confirmation_required", "path": filepath, "backup_path": backup_path}
	var file = FileAccess.open(filepath, FileAccess.WRITE)
	if file == null:
		var rollback_result = _rollback_config_write(filepath, backup_path, had_existing_file)
		return _merge_rollback_result({
			"success": false,
			"error": "write_error",
			"path": filepath,
			"backup_path": backup_path
		}, rollback_result)

	file.store_string(JSON.stringify(final_config, "  "))
	file.close()

	var verify_result = _verify_written_config(config_type, filepath, new_servers)
	if not bool(verify_result.get("success", false)):
		var rollback_result = _rollback_config_write(filepath, backup_path, had_existing_file)
		verify_result["config_type"] = config_type
		verify_result["path"] = filepath
		verify_result["backup_path"] = backup_path
		return _merge_rollback_result(verify_result, rollback_result)

	return {
		"success": true,
		"config_type": config_type,
		"path": filepath,
		"preflight_status": preflight_status,
		"backup_path": backup_path,
		"verified": true,
		"verified_servers": verify_result.get("verified_servers", [])
	}


func inspect_config_entry(config_type: String, filepath: String, server_name: String = MCP_SERVER_KEY) -> Dictionary:
	if not FileAccess.file_exists(filepath):
		return {
			"success": true,
			"config_type": config_type,
			"path": filepath,
			"status": "missing_file",
			"has_server_entry": false,
			"backup_path": _get_backup_path(filepath),
			"server_name": server_name
		}

	var read_result = _read_text_file(filepath)
	if not bool(read_result.get("success", false)):
		return {
			"success": false,
			"config_type": config_type,
			"path": filepath,
			"error": "precheck_read_error",
			"server_name": server_name
		}

	var text = str(read_result.get("text", ""))
	if text.strip_edges().is_empty():
		return {
			"success": true,
			"config_type": config_type,
			"path": filepath,
			"status": "empty",
			"has_server_entry": false,
			"backup_path": _get_backup_path(filepath),
			"server_name": server_name
		}

	var json = JSON.new()
	if json.parse(text) != OK:
		return {
			"success": true,
			"config_type": config_type,
			"path": filepath,
			"status": "invalid_json",
			"has_server_entry": false,
			"backup_path": _get_backup_path(filepath),
			"server_name": server_name
		}

	var root = json.get_data()
	if not (root is Dictionary):
		return {
			"success": true,
			"config_type": config_type,
			"path": filepath,
			"status": "incompatible_root",
			"has_server_entry": false,
			"backup_path": _get_backup_path(filepath),
			"server_name": server_name
		}

	var container_key = _get_server_container_key(config_type)
	var incompatible_status = "incompatible_mcp" if config_type == "opencode" else "incompatible_mcp_servers"
	var mcp_servers = root.get(container_key, {})
	if not (mcp_servers is Dictionary):
		return {
			"success": true,
			"config_type": config_type,
			"path": filepath,
			"status": incompatible_status,
			"has_server_entry": false,
			"backup_path": _get_backup_path(filepath),
			"server_name": server_name
		}

	if not mcp_servers.has(server_name):
		return {
			"success": true,
			"config_type": config_type,
			"path": filepath,
			"status": "missing_server",
			"has_server_entry": false,
			"backup_path": _get_backup_path(filepath),
			"server_name": server_name
		}

	return {
		"success": true,
		"config_type": config_type,
		"path": filepath,
		"status": "present",
		"has_server_entry": true,
		"backup_path": _get_backup_path(filepath),
		"server_name": server_name
	}


func remove_config_entry(
	config_type: String,
	filepath: String,
	options: Dictionary = {},
	server_name: String = MCP_SERVER_KEY
) -> Dictionary:
	var inspection = options.get("inspection", {})
	if not (inspection is Dictionary) or inspection.is_empty():
		inspection = inspect_config_entry(config_type, filepath, server_name)
	if not bool(inspection.get("success", false)):
		return inspection

	var status = str(inspection.get("status", "missing_file"))
	if status == "missing_file" or status == "empty" or status == "missing_server":
		return {
			"success": true,
			"config_type": config_type,
			"path": filepath,
			"removed": false,
			"noop_reason": status,
			"server_name": server_name
		}

	if status == "invalid_json" or status == "incompatible_root" or status == "incompatible_mcp_servers" or status == "incompatible_mcp":
		return {
			"success": false,
			"config_type": config_type,
			"path": filepath,
			"error": "remove_blocked_%s" % status,
			"backup_path": str(inspection.get("backup_path", _get_backup_path(filepath))),
			"server_name": server_name
		}

	var read_result = _read_text_file(filepath)
	if not bool(read_result.get("success", false)):
		return {
			"success": false,
			"config_type": config_type,
			"path": filepath,
			"error": "precheck_read_error",
			"server_name": server_name
		}

	var json = JSON.new()
	if json.parse(str(read_result.get("text", ""))) != OK:
		return {
			"success": false,
			"config_type": config_type,
			"path": filepath,
			"error": "remove_blocked_invalid_json",
			"server_name": server_name
		}
	var root = json.get_data()
	if not (root is Dictionary):
		return {
			"success": false,
			"config_type": config_type,
			"path": filepath,
			"error": "remove_blocked_incompatible_root",
			"server_name": server_name
		}
	var container_key = _get_server_container_key(config_type)
	var incompatible_error = "remove_blocked_incompatible_mcp" if config_type == "opencode" else "remove_blocked_incompatible_mcp_servers"
	var mcp_servers = root.get(container_key, {})
	if not (mcp_servers is Dictionary):
		return {
			"success": false,
			"config_type": config_type,
			"path": filepath,
			"error": incompatible_error,
			"server_name": server_name
		}

	var backup_result = _backup_existing_file(filepath)
	if not bool(backup_result.get("success", false)):
		return {
			"success": false,
			"config_type": config_type,
			"path": filepath,
			"error": "backup_error",
			"backup_path": str(backup_result.get("backup_path", _get_backup_path(filepath))),
			"server_name": server_name
		}
	var backup_path = str(backup_result.get("backup_path", ""))

	mcp_servers.erase(server_name)
	if mcp_servers.is_empty():
		root.erase(container_key)
	else:
		root[container_key] = mcp_servers

	var file = FileAccess.open(filepath, FileAccess.WRITE)
	if file == null:
		var rollback_result = _rollback_config_write(filepath, backup_path, true)
		return _merge_rollback_result({
			"success": false,
			"config_type": config_type,
			"path": filepath,
			"error": "write_error",
			"backup_path": backup_path,
			"server_name": server_name
		}, rollback_result)
	file.store_string(JSON.stringify(root, "  "))
	file.close()

	var verify_result = _verify_removed_config(config_type, filepath, server_name)
	if not bool(verify_result.get("success", false)):
		var rollback_result = _rollback_config_write(filepath, backup_path, true)
		verify_result["config_type"] = config_type
		verify_result["path"] = filepath
		verify_result["backup_path"] = backup_path
		verify_result["server_name"] = server_name
		return _merge_rollback_result(verify_result, rollback_result)

	return {
		"success": true,
		"config_type": config_type,
		"path": filepath,
		"removed": true,
		"backup_path": backup_path,
		"server_name": server_name
	}


func execute_cli_command(_executable_path: String, _arguments: PackedStringArray) -> Dictionary:
	return {"success": false, "exit_code": -1, "output": [], "message": tr("CLI commands require execute_cli_command_async.")}


func execute_cli_command_async(executable_path: String, arguments: PackedStringArray) -> Dictionary:
	var command = executable_path.strip_edges()
	if command.is_empty():
		return {
			"success": false,
			"exit_code": -1,
			"output": [],
			"message": "CLI executable path is empty."
		}

	var invocation = _build_cli_invocation(command, arguments)
	if invocation.is_empty():
		return {"success": false, "exit_code": -1, "output": [], "message": tr("Unsupported batch command argument.")}
	var result: Dictionary = await _process_runner.run_async(str(invocation.get("command", "")), invocation.get("arguments", PackedStringArray()), CLI_COMMAND_TIMEOUT_MSEC)
	return _cli_process_result(result)


func launch_desktop_client(_executable_path: String, _arguments: PackedStringArray, _working_directory: String) -> Dictionary:
	return {"success": false, "error": "async_required", "message": tr("Desktop launch requires launch_desktop_client_async.")}


func launch_desktop_client_async(executable_path: String, arguments: PackedStringArray, working_directory: String) -> Dictionary:
	if executable_path.strip_edges().is_empty():
		return {
			"success": false,
			"error": "missing_executable",
			"message": "Client executable path is empty."
		}

	if not FileAccess.file_exists(executable_path):
		return {
			"success": false,
			"error": "missing_executable",
			"message": "Client executable does not exist: %s" % executable_path
		}

	if working_directory.strip_edges().is_empty() or not DirAccess.dir_exists_absolute(working_directory):
		return {
			"success": false,
			"error": "invalid_working_directory",
			"message": "The target project directory does not exist."
		}

	var arg_literals: PackedStringArray = PackedStringArray()
	for argument in arguments:
		arg_literals.append(_to_powershell_literal(str(argument)))

	var start_process_command := "Start-Process -FilePath %s -WorkingDirectory %s -PassThru" % [
		_to_powershell_literal(executable_path),
		_to_powershell_literal(working_directory)
	]
	if not arg_literals.is_empty():
		start_process_command = "Start-Process -FilePath %s -WorkingDirectory %s -ArgumentList @(%s) -PassThru" % [
			_to_powershell_literal(executable_path),
			_to_powershell_literal(working_directory),
			", ".join(arg_literals)
		]
	var script := "$ErrorActionPreference = 'Stop'; try { $process = %s; if ($null -eq $process) { throw 'Start-Process did not return a process.' }; Start-Sleep -Milliseconds 800; if ($process.HasExited) { throw ('Client process exited immediately with code ' + $process.ExitCode) }; exit 0 } catch { Write-Error $_; exit 1 }" % start_process_command
	return await _launch_powershell_background_async(script)


func launch_cli_client_in_terminal(executable_path: String, arguments: PackedStringArray, working_directory: String) -> Dictionary:
	if executable_path.strip_edges().is_empty():
		return {
			"success": false,
			"error": "missing_executable",
			"message": "CLI executable path is empty."
		}

	if working_directory.strip_edges().is_empty() or not DirAccess.dir_exists_absolute(working_directory):
		return {
			"success": false,
			"error": "invalid_working_directory",
			"message": "The target project directory does not exist."
		}

	if OS.get_name() == "Windows":
		return _launch_windows_cli_terminal(executable_path, arguments, working_directory)

	var invocation = _build_cli_invocation(executable_path, arguments)
	var command_line := "& %s" % _to_powershell_literal(str(invocation.get("command", "")))
	for argument in invocation.get("arguments", PackedStringArray()):
		command_line += " %s" % _to_powershell_literal(str(argument))

	var script := "Set-Location -LiteralPath %s; %s" % [
		_to_powershell_literal(working_directory),
		command_line
	]
	return _launch_powershell_terminal(script)


func _safe_cmd_tokens(executable_path: String, arguments: PackedStringArray) -> bool:
	var tokens := PackedStringArray([executable_path])
	tokens.append_array(arguments)
	for token in tokens:
		for special in ["\r", "\n", "\"", "%", "!", "^", "&", "|", "<", ">"]:
			if token.contains(special):
				return false
	return true


func _build_cli_invocation(executable_path: String, arguments: PackedStringArray) -> Dictionary:
	var lower_path = executable_path.to_lower()
	if lower_path.ends_with(".cmd") or lower_path.ends_with(".bat"):
		# Batch shims cross a command interpreter even when the parent uses an argv array.
		if not _safe_cmd_tokens(executable_path, arguments):
			return {}
		var wrapped_args := PackedStringArray(["/d", "/v:off", "/c", executable_path])
		wrapped_args.append_array(arguments)
		return {
			"command": "cmd.exe",
			"arguments": wrapped_args
		}

	return {
		"command": executable_path,
		"arguments": arguments
	}


func _cli_process_result(result: Dictionary) -> Dictionary:
	var data: Dictionary = result.get("data", {})
	var output_text := _limit_cli_output(str(data.get("output_text", ""))).strip_edges()
	var timed_out := bool(data.get("timed_out", false))
	if timed_out:
		output_text += "\nCLI command timed out after %d ms." % CLI_COMMAND_TIMEOUT_MSEC
	if not bool(result.get("success", false)):
		output_text += "\n" + str(result.get("error", "CLI process failed."))
	if output_text.is_empty() and int(data.get("exit_code", -1)) != 0:
		output_text = tr("CLI process exited with code %d.") % int(data.get("exit_code", -1))
	return {
		"success": bool(result.get("success", false)) and int(data.get("exit_code", -1)) == 0 and not timed_out and not bool(data.get("cancelled", false)),
		"exit_code": int(data.get("exit_code", -1)),
		"timed_out": timed_out,
		"output": [output_text] if not output_text.is_empty() else [],
		"message": output_text
	}


func _limit_cli_output(output_text: String) -> String:
	var output_bytes := output_text.to_utf8_buffer()
	if output_bytes.size() <= CLI_COMMAND_OUTPUT_LIMIT_BYTES:
		return output_text
	var end := CLI_COMMAND_OUTPUT_LIMIT_BYTES
	while end > 0 and (output_bytes[end] & 0xc0) == 0x80:
		end -= 1
	var limited := output_bytes.slice(0, end).get_string_from_utf8()
	return "%s\n... output truncated after %d bytes ..." % [limited, CLI_COMMAND_OUTPUT_LIMIT_BYTES]


func _launch_powershell_background_async(script: String) -> Dictionary:
	var result: Dictionary = await _process_runner.run_async("powershell.exe", PackedStringArray(["-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", script]), CLI_COMMAND_TIMEOUT_MSEC)
	var cli_result := _cli_process_result(result)
	if bool(cli_result.get("success", false)):
		cli_result["message"] = "Client process launched."
	return cli_result


func _launch_powershell_terminal(script: String) -> Dictionary:
	var pid = OS.create_process(
		"powershell.exe",
		PackedStringArray([
			"-NoExit",
			"-NoProfile",
			"-ExecutionPolicy",
			"Bypass",
			"-Command",
			script
		]),
		true
	)
	return {
		"success": pid > 0,
		"pid": pid,
		"message": "CLI client terminal launched." if pid > 0 else "Failed to launch CLI client terminal."
	}


func _launch_windows_cli_terminal(executable_path: String, arguments: PackedStringArray, working_directory: String) -> Dictionary:
	var command_line = _build_windows_cli_command_line(executable_path, arguments)
	if not _safe_cmd_tokens(working_directory, PackedStringArray()) or command_line.is_empty():
		return {"success": false, "message": tr("Unsupported terminal argument.")}
	var cmd_script = "cd /d %s && %s" % [
		_to_cmd_literal(working_directory),
		command_line
	]
	var pid = OS.create_process(
		"cmd.exe",
		PackedStringArray([
			"/d", "/v:off", "/k",
			cmd_script
		]),
		true
	)
	return {
		"success": pid > 0,
		"pid": pid,
		"message": "CLI client terminal launched." if pid > 0 else "Failed to launch CLI client terminal."
	}


func _build_windows_cli_command_line(executable_path: String, arguments: PackedStringArray) -> String:
	if not _safe_cmd_tokens(executable_path, arguments):
		return ""
	var lower_path = executable_path.to_lower()
	var command_parts := PackedStringArray()
	if lower_path.ends_with(".cmd") or lower_path.ends_with(".bat"):
		command_parts.append("call")
	command_parts.append(_to_cmd_literal(executable_path))
	for argument in arguments:
		command_parts.append(_to_cmd_literal(str(argument)))
	return " ".join(command_parts)


func open_target_path(target_path: String) -> Dictionary:
	var normalized_path = str(target_path).strip_edges()
	if normalized_path.is_empty():
		return {
			"success": false,
			"message": "Target path is empty."
		}
	var windows_result = _open_target_path_windows(normalized_path)
	if bool(windows_result.get("handled", false)):
		return windows_result

	var open_error = OS.shell_open(normalized_path)
	if open_error != OK:
		return {
			"success": false,
			"message": "Failed to open the requested path.",
			"path": normalized_path
		}
	return {
		"success": true,
		"message": "Opened the requested path.",
		"path": normalized_path
	}


func open_text_file(target_path: String) -> Dictionary:
	var normalized_path = str(target_path).strip_edges()
	if normalized_path.is_empty():
		return {
			"success": false,
			"message": "Target path is empty."
		}

	var absolute_path = ProjectSettings.globalize_path(normalized_path)
	if not FileAccess.file_exists(absolute_path):
		return {
			"success": false,
			"message": "The requested path does not exist.",
			"path": absolute_path
		}

	if OS.get_name() == "Windows":
		var notepad_pid = OS.create_process("notepad.exe", PackedStringArray([absolute_path]), false)
		return {
			"success": notepad_pid > 0,
			"message": "Opened the requested file." if notepad_pid > 0 else "Failed to open the requested file.",
			"path": absolute_path
		}

	var open_error = OS.shell_open(absolute_path)
	if open_error != OK:
		return {
			"success": false,
			"message": "Failed to open the requested file.",
			"path": absolute_path
		}
	return {
		"success": true,
		"message": "Opened the requested file.",
		"path": absolute_path
	}


func _open_target_path_windows(normalized_path: String) -> Dictionary:
	if OS.get_name() != "Windows":
		return {"handled": false}

	var absolute_path = ProjectSettings.globalize_path(normalized_path)
	if FileAccess.file_exists(absolute_path):
		var file_pid = OS.create_process(
			"explorer.exe",
			PackedStringArray(["/select,%s" % absolute_path]),
			false
		)
		return {
			"handled": true,
			"success": file_pid > 0,
			"message": "Opened the requested path." if file_pid > 0 else "Failed to open the requested path.",
			"path": absolute_path
		}

	if DirAccess.dir_exists_absolute(absolute_path):
		var dir_pid = OS.create_process(
			"explorer.exe",
			PackedStringArray([absolute_path]),
			false
		)
		return {
			"handled": true,
			"success": dir_pid > 0,
			"message": "Opened the requested path." if dir_pid > 0 else "Failed to open the requested path.",
			"path": absolute_path
		}

	return {
		"handled": true,
		"success": false,
		"message": "The requested path does not exist.",
		"path": absolute_path
	}


func _to_powershell_literal(value: String) -> String:
	return "'%s'" % value.replace("'", "''")


func _to_cmd_literal(value: String) -> String:
	return "\"%s\"" % value.replace("\"", "\"\"")


func _prepare_new_config(new_config: String, config_type: String = "") -> Dictionary:
	var json = JSON.new()
	if json.parse(new_config) != OK:
		return {"success": false, "error": "parse_error"}

	var new_config_data = json.get_data()
	if not (new_config_data is Dictionary):
		return {"success": false, "error": "parse_error"}

	var new_servers = new_config_data.get(_get_server_container_key(config_type), {})
	if not (new_servers is Dictionary):
		return {"success": false, "error": "parse_error"}

	var server_names := PackedStringArray()
	for server_name in new_servers.keys():
		server_names.append(str(server_name))

	return {
		"success": true,
		"config_data": new_config_data,
		"new_servers": new_servers,
		"server_names": server_names
	}


func _preflight_requires_confirmation(status: String) -> bool:
	return status == "invalid_json" or status == "incompatible_root" or status == "incompatible_mcp_servers" or status == "incompatible_mcp" or status == "conflicting_server_entry"


func _is_managed_server_entry(config_type: String, value) -> bool:
	if not (value is Dictionary):
		return false
	var entry: Dictionary = value
	var url := str(entry.get("url", "")).strip_edges().to_lower()
	return _is_local_mcp_url(url)


func _is_local_mcp_url(url: String) -> bool:
	return url.begins_with("http://127.0.0.1:") or url.begins_with("http://localhost:")


func _get_backup_path(filepath: String) -> String:
	return "%s.bak" % filepath


func _backup_existing_file(filepath: String) -> Dictionary:
	var backup_path = _get_backup_path(filepath)
	var copy_result = _copy_text_file(filepath, backup_path)
	if not bool(copy_result.get("success", false)):
		return {
			"success": false,
			"backup_path": backup_path
		}
	return {
		"success": true,
		"backup_path": backup_path
	}


func _rollback_config_write(filepath: String, backup_path: String, had_existing_file: bool) -> Dictionary:
	if had_existing_file and not backup_path.is_empty() and FileAccess.file_exists(backup_path):
		var restore_result = _copy_text_file(backup_path, filepath)
		if not bool(restore_result.get("success", false)):
			return {
				"rollback_restored": false,
				"rollback_error": "restore_failed",
				"rollback_path": filepath,
				"backup_path": backup_path
			}
		return {
			"rollback_restored": true,
			"backup_path": backup_path
		}

	if FileAccess.file_exists(filepath):
		DirAccess.remove_absolute(filepath)
	return {
		"rollback_restored": false,
		"backup_path": backup_path
	}


func _merge_rollback_result(result: Dictionary, rollback_result: Dictionary) -> Dictionary:
	for key in rollback_result.keys():
		result[key] = rollback_result[key]
	return result


func _copy_text_file(from_path: String, to_path: String) -> Dictionary:
	var read_result = _read_text_file(from_path)
	if not bool(read_result.get("success", false)):
		return {"success": false}

	var dir_path = to_path.get_base_dir()
	if not dir_path.is_empty() and not DirAccess.dir_exists_absolute(dir_path):
		var dir_error = DirAccess.make_dir_recursive_absolute(dir_path)
		if dir_error != OK:
			return {"success": false}

	var file = FileAccess.open(to_path, FileAccess.WRITE)
	if file == null:
		return {"success": false}
	file.store_string(str(read_result.get("text", "")))
	file.close()
	return {"success": true}


func _read_text_file(filepath: String) -> Dictionary:
	var file = FileAccess.open(filepath, FileAccess.READ)
	if file == null:
		return {"success": false}
	var text = file.get_as_text()
	file.close()
	return {
		"success": true,
		"text": text
	}


func _verify_removed_config(config_type: String, filepath: String, server_name: String) -> Dictionary:
	if not FileAccess.file_exists(filepath):
		return {
			"success": false,
			"error": "readback_missing_file"
		}

	var file = FileAccess.open(filepath, FileAccess.READ)
	if file == null:
		return {
			"success": false,
			"error": "readback_open_error"
		}
	var text = file.get_as_text()
	file.close()

	var json = JSON.new()
	if json.parse(text) != OK:
		return {
			"success": false,
			"error": "readback_parse_error"
		}
	var root = json.get_data()
	if not (root is Dictionary):
		return {
			"success": false,
			"error": "readback_parse_error"
		}

	var container_key = _get_server_container_key(config_type)
	if not root.has(container_key):
		return {
			"success": true
		}

	var actual_servers = root.get(container_key, {})
	if not (actual_servers is Dictionary):
		return {
			"success": false,
			"error": "readback_missing_servers"
		}
	if actual_servers.has(server_name):
		return {
			"success": false,
			"error": "readback_remove_mismatch",
			"server_name": server_name
		}
	return {
		"success": true
	}


func _verify_written_config(config_type: String, filepath: String, expected_servers: Dictionary) -> Dictionary:
	if not FileAccess.file_exists(filepath):
		return {
			"success": false,
			"error": "readback_missing_file"
		}

	var file = FileAccess.open(filepath, FileAccess.READ)
	if file == null:
		return {
			"success": false,
			"error": "readback_open_error"
		}

	var text = file.get_as_text()
	file.close()

	var json = JSON.new()
	if json.parse(text) != OK:
		return {
			"success": false,
			"error": "readback_parse_error"
		}

	var root = json.get_data()
	if not (root is Dictionary):
		return {
			"success": false,
			"error": "readback_parse_error"
		}

	var actual_servers = root.get(_get_server_container_key(config_type), {})
	if not (actual_servers is Dictionary):
		return {
			"success": false,
			"error": "readback_missing_servers"
		}

	var verified_servers: Array[String] = []
	for server_name in expected_servers.keys():
		if not actual_servers.has(server_name):
			return {
				"success": false,
				"error": "readback_missing_server",
				"server_name": str(server_name)
			}
		if not _variants_equal_deep(actual_servers[server_name], expected_servers[server_name]):
			return {
				"success": false,
				"error": "readback_mismatch",
				"server_name": str(server_name)
			}
		verified_servers.append(str(server_name))

	return {
		"success": true,
		"verified_servers": verified_servers
	}


func _get_server_container_key(config_type: String) -> String:
	return "mcp" if config_type == "opencode" else "mcpServers"


func _variants_equal_deep(left: Variant, right: Variant) -> bool:
	if typeof(left) != typeof(right):
		return false

	match typeof(left):
		TYPE_DICTIONARY:
			var left_dict: Dictionary = left
			var right_dict: Dictionary = right
			if left_dict.size() != right_dict.size():
				return false
			for key in left_dict.keys():
				if not right_dict.has(key):
					return false
				if not _variants_equal_deep(left_dict[key], right_dict[key]):
					return false
			return true
		TYPE_ARRAY:
			var left_array: Array = left
			var right_array: Array = right
			if left_array.size() != right_array.size():
				return false
			for index in range(left_array.size()):
				if not _variants_equal_deep(left_array[index], right_array[index]):
					return false
			return true
		_:
			return left == right
