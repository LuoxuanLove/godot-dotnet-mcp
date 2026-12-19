@tool
extends RefCounted
class_name MCPToolRpcRouter

const MCPDebugBuffer = preload("res://addons/godot_dotnet_mcp/tools/mcp_debug_buffer.gd")
const MCPToolActivityRegistry = preload("res://addons/godot_dotnet_mcp/plugin/runtime/mcp_tool_activity_registry.gd")
const ToolCatalogManifest = preload("res://addons/godot_dotnet_mcp/tools/tool_catalog_manifest.gd")
const ToolPresentationService = preload("res://addons/godot_dotnet_mcp/plugin/runtime/tool_presentation_service.gd")

const SERIAL_EDITOR_AUTOMATION_TOOLS := [
	"system_editor_state",
	"system_editor_control",
	"system_editor_evidence",
	"system_inspector",
	"system_settings_dialog"
]
const DEFAULT_EDITOR_AUTOMATION_STALE_TIMEOUT_MS := 10000
const DEFAULT_TOOL_CALL_TIMEOUT_MS := 60000
const MIN_TOOL_CALL_TIMEOUT_MS := 100
const MAX_RETIRED_TOOL_CALL_TASKS := 32
const ProcessRunner = preload("res://addons/godot_dotnet_mcp/plugin/runtime/async_process_runner.gd")
const RETIRED_TOOL_CALL_TASK_TTL_MS := 300000
const ENV_TOOL_CALL_TIMEOUT_MS := "GODOT_DOTNET_MCP_TOOL_CALL_TIMEOUT_MS"
const ENV_EDITOR_AUTOMATION_STALE_TIMEOUT_MS := "GODOT_DOTNET_MCP_EDITOR_AUTOMATION_STALE_TIMEOUT_MS"
const EDITOR_GUARD := &"_godot_dotnet_mcp_editor_automation"


class ToolCallTask:
	extends RefCounted

	var _loader = null
	var _category := ""
	var _tool_name := ""
	var _arguments: Dictionary = {}
	var _owner_id := 0
	var _task_id := 0
	var completed := false
	var finished_msec := 0
	var deadline := 0
	var editor_guard: Dictionary = {}
	var result = null

	func start(owner, task_id: int, loader, category: String, tool_name: String, arguments: Dictionary) -> void:
		_owner_id = owner.get_instance_id() if owner != null and is_instance_valid(owner) else 0
		_task_id = task_id
		_loader = loader
		_category = category
		_tool_name = tool_name
		_arguments = arguments.duplicate(true)
		call_deferred("_run")

	func _run() -> void:
		var loader = _loader
		var category := _category
		var tool_name := _tool_name
		var arguments := _arguments.duplicate(true)
		if deadline > 0 and Time.get_ticks_msec() >= deadline:
			completed = true
			_notify_owner()
			return
		if loader == null:
			result = {"success": false, "error": "Tool loader is unavailable"}
			completed = true
			_notify_owner()
			return
		result = await loader.execute_tool_async(category, tool_name, arguments)
		completed = true
		_notify_owner()

	func _notify_owner() -> void:
		finished_msec = Time.get_ticks_msec()
		if not editor_guard.is_empty():
			var shared = editor_guard.loader.get_ref()
			if shared != null and shared.has_meta(EDITOR_GUARD) and is_same(shared.get_meta(EDITOR_GUARD), editor_guard):
				shared.remove_meta(EDITOR_GUARD)
		var owner = instance_from_id(_owner_id) if _owner_id != 0 else null
		_owner_id = 0
		release_payload()
		if owner != null and owner.has_method("_complete_tool_call_task"):
			owner._complete_tool_call_task(_task_id)

	func release_payload() -> void:
		var scope = _arguments.get("_process_scope")
		if not completed and scope is ProcessRunner.Request:
			scope.retired = true
		_loader = null
		_category = ""
		_tool_name = ""
		_arguments.clear()

	func release_owner() -> void:
		_owner_id = 0
		release_payload()


var _get_tool_loader := Callable()
var _is_tool_enabled := Callable()
var _is_tool_exposed := Callable()
var _log := Callable()
var _sanitize_for_json := Callable()
var _ensure_initialized := Callable()
var _active_editor_automation_tool := ""
var _active_editor_automation_started_msec := 0
var _active_editor_automation_token := 0
var _editor_task_id := 0
var _shared_automation_owner = null
var _editor_automation_generation := 0
var _tool_call_timeout_ms := DEFAULT_TOOL_CALL_TIMEOUT_MS
var _editor_automation_stale_timeout_ms := DEFAULT_EDITOR_AUTOMATION_STALE_TIMEOUT_MS
var _active_tool_call_tasks: Dictionary = {}
var _retired_tool_call_tasks: Dictionary = {}
var _retired_tool_call_task_ticks: Dictionary = {}
var _tool_call_task_sequence := 0


func configure(context = null) -> void:
	if context == null:
		dispose()
		return
	_get_tool_loader = context.get_tool_loader
	_shared_automation_owner = context.tool_activity_registry
	_is_tool_enabled = context.is_tool_enabled
	_is_tool_exposed = context.is_tool_exposed
	_log = context.log
	_sanitize_for_json = context.sanitize_for_json
	_ensure_initialized = context.ensure_initialized
	_tool_call_timeout_ms = _resolve_timeout_ms(context.tool_call_timeout_ms, ENV_TOOL_CALL_TIMEOUT_MS, DEFAULT_TOOL_CALL_TIMEOUT_MS, MIN_TOOL_CALL_TIMEOUT_MS)
	_editor_automation_stale_timeout_ms = _resolve_timeout_ms(-1, ENV_EDITOR_AUTOMATION_STALE_TIMEOUT_MS, DEFAULT_EDITOR_AUTOMATION_STALE_TIMEOUT_MS, MIN_TOOL_CALL_TIMEOUT_MS)


func dispose() -> void:
	_shared_automation_owner = null
	_get_tool_loader = Callable()
	_is_tool_enabled = Callable()
	_is_tool_exposed = Callable()
	_log = Callable()
	_sanitize_for_json = Callable()
	_ensure_initialized = Callable()
	_active_editor_automation_tool = ""
	_active_editor_automation_started_msec = 0
	_active_editor_automation_token = 0
	_editor_task_id = 0
	_tool_call_timeout_ms = DEFAULT_TOOL_CALL_TIMEOUT_MS
	_editor_automation_stale_timeout_ms = DEFAULT_EDITOR_AUTOMATION_STALE_TIMEOUT_MS
	_release_tool_call_tasks()


func build_tools_list_result() -> Dictionary:
	_ensure_tool_runtime_initialized()
	var loader = _get_loader()
	if loader == null:
		return {"tools": []}

	var exposed_tools = loader.get_exposed_tool_definitions()
	return {
		"tools": ToolPresentationService.build_mcp_tool_list(exposed_tools)
	}


func build_tool_call_result(params: Dictionary) -> Dictionary:
	return await build_tool_call_result_async(params)


func build_tool_call_result_async(params: Dictionary) -> Dictionary:
	var raw_tool_name = params.get("name", "")
	var tool_name_type := typeof(raw_tool_name)
	if tool_name_type != TYPE_STRING and tool_name_type != TYPE_STRING_NAME:
		return _create_tool_result_payload({"success": false, "error": "Tool name must be a string"})
	var tool_name := str(raw_tool_name)
	var arguments = params.get("arguments", {})
	if params.has("arguments") and not (arguments is Dictionary):
		return _create_tool_result_payload({"success": false, "error": "Tool arguments must be an object"})
	arguments = (arguments as Dictionary).duplicate(true)
	_merge_agent_context(params, arguments)

	_log_message("Tool call: %s" % tool_name, "debug")

	if tool_name.is_empty():
		return _create_tool_result_payload({"success": false, "error": "Missing tool name"})
	if not ToolCatalogManifest.is_valid_mcp_tool_name(tool_name):
		return _create_tool_result_payload({
			"success": false,
			"error": "Invalid tool name format: %s" % tool_name,
			"data": {
				"error_type": "invalid_tool_name",
				"tool_name": tool_name
			}
		})

	_ensure_tool_runtime_initialized()
	var loader = _get_loader()
	if loader == null:
		return _create_tool_result_payload({"success": false, "error": "Tool loader is unavailable"})
	var include_structured_content := _tool_has_advertised_output_schema(loader, tool_name)
	if loader.has_method("is_public_removed_tool") and bool(loader.is_public_removed_tool(tool_name)):
		if loader.has_method("build_removed_public_tool_result"):
			var removed_tool_result = loader.build_removed_public_tool_result(tool_name, arguments)
			if removed_tool_result is Dictionary and not (removed_tool_result as Dictionary).is_empty():
				return _create_tool_result_payload(removed_tool_result, include_structured_content)

	if not _call_bool(_is_tool_enabled, [tool_name], false):
		return _create_tool_result_payload({"success": false, "error": "Tool '%s' is disabled" % tool_name}, include_structured_content)
	if not _call_bool(_is_tool_exposed, [tool_name], false):
		return _create_tool_result_payload({"success": false, "error": "Tool '%s' is not exposed" % tool_name}, include_structured_content)

	var resolved = _resolve_tool_call_name(tool_name)
	if not bool(resolved.get("success", false)):
		return _create_tool_result_payload({"success": false, "error": "Invalid tool name format: %s" % tool_name}, include_structured_content)

	var category = str(resolved.get("category", ""))
	var actual_tool_name = str(resolved.get("tool", ""))
	_log_message("Category: %s, Tool: %s" % [category, actual_tool_name], "debug")

	var automation_guard := _begin_editor_automation_call(tool_name, _shared_automation_owner if _shared_automation_owner != null else loader)
	if not bool(automation_guard.get("success", false)):
		return _create_tool_result_payload(automation_guard, include_structured_content)

	var process_tool := tool_name in ["system_runtime_diagnose", "debug_dotnet"]
	if process_tool:
		var scope = params.get("_process_scope")
		if not (scope is ProcessRunner.Request):
			scope = ProcessRunner.Request.new()
		if _tool_call_timeout_ms > 0:
			scope.deadline = Time.get_ticks_msec() + _tool_call_timeout_ms
		arguments["_process_scope"] = scope
	var raw_result = await _execute_tool_with_timeout_async(loader, category, actual_tool_name, arguments, tool_name, automation_guard)
	if process_tool:
		arguments.erase("_process_scope")
	if _editor_task_id == 0:
		_end_editor_automation_call(automation_guard)
	var result: Dictionary = _normalize_tool_result(raw_result)
	if not result.get("success", false):
		var logged_arguments: Dictionary = arguments.duplicate(true)
		logged_arguments.erase("_mcp_context")
		MCPDebugBuffer.record(
			"warning",
			"server",
			"Tool failed: %s — %s" % [tool_name, str(result.get("error", "execution failed"))],
			tool_name,
			{"arguments": _sanitize(logged_arguments)}
		)
	elif tool_name.begins_with("scene_run_"):
		MCPDebugBuffer.record(
			"info",
			"scene_run",
			str(result.get("message", "Scene run action completed")),
			tool_name
		)

	return _create_tool_result_payload(result, include_structured_content)


func _execute_tool_with_timeout_async(loader, category: String, actual_tool_name: String, arguments: Dictionary, public_tool_name: String, automation_guard: Dictionary):
	if _tool_call_timeout_ms <= 0:
		return await loader.execute_tool_async(category, actual_tool_name, arguments)
	var tree = Engine.get_main_loop()
	if not (tree is SceneTree):
		return await loader.execute_tool_async(category, actual_tool_name, arguments)
	_prune_retired_tool_call_tasks()
	var task := ToolCallTask.new()
	_tool_call_task_sequence += 1
	var task_id := _tool_call_task_sequence
	if _is_editor_automation_guard_acquired(automation_guard):
		_editor_task_id = task_id
		task.editor_guard = automation_guard
	_active_tool_call_tasks[task_id] = task
	var timeout_ms := _tool_call_timeout_ms
	var deadline := Time.get_ticks_msec() + timeout_ms
	task.deadline = deadline
	if task_id == _editor_task_id:
		var timer = tree.create_timer(_editor_automation_stale_timeout_ms / 1000.0, true, false, true)
		timer.timeout.connect(_warn_if_editor_running.bind(task_id, public_tool_name), CONNECT_ONE_SHOT)
	task.start(self, task_id, loader, category, actual_tool_name, arguments)
	while true:
		if task.completed and task.finished_msec < deadline:
			return task.result
		if Time.get_ticks_msec() >= deadline:
			# Retain the single serialized editor task independently of the
			# bounded retired queue so eviction cannot lose its completion.
			if not task.completed and task_id != _editor_task_id:
				_release_tool_call_task(task_id)
			return {
				"success": false,
				"error": tr("Tool '%s' timed out after %dms") % [public_tool_name, timeout_ms],
				"data": {
					"error_type": "tool_call_timeout",
					"tool_name": public_tool_name,
					"timeout_ms": timeout_ms
				}
			}
		await (tree as SceneTree).process_frame


func _warn_if_editor_running(task_id: int, tool_name: String) -> void:
	if _editor_task_id == task_id:
		MCPDebugBuffer.record("warning", "server", "Editor automation is still running: %s" % tool_name, tool_name)


func _begin_editor_automation_call(tool_name: String, loader = null) -> Dictionary:
	if not SERIAL_EDITOR_AUTOMATION_TOOLS.has(tool_name):
		return {"success": true, "acquired": false}

	if loader == null:
		loader = _shared_automation_owner if _shared_automation_owner != null else _get_loader()
	var shared: Dictionary = loader.get_meta(EDITOR_GUARD, {}) if loader != null else {}
	if not shared.is_empty() or not _active_editor_automation_tool.is_empty():
		var active_tool := str(shared.get("tool", _active_editor_automation_tool))
		var elapsed_ms := Time.get_ticks_msec() - int(shared.get("started", _active_editor_automation_started_msec))
		return {
			"success": false,
			"error": tr("Editor automation is already processing %s; retry after it completes.") % active_tool,
			"data": {
				"error_type": "editor_automation_busy",
				"active_tool": active_tool,
				"requested_tool": tool_name,
				"elapsed_ms": elapsed_ms,
				"retry_after_ms": 250,
				"stale_timeout_ms": _editor_automation_stale_timeout_ms
			},
			"hints": [
				"Editor UI automation is serialized to keep the Godot editor responsive.",
				"Retry the request after the active editor automation call finishes."
			]
		}

	_editor_automation_generation += 1
	_active_editor_automation_tool = tool_name
	_active_editor_automation_started_msec = Time.get_ticks_msec()
	_active_editor_automation_token = _editor_automation_generation
	var guard := {
		"success": true,
		"acquired": true,
		"started": _active_editor_automation_started_msec,
		"loader": weakref(loader),
		"tool": tool_name,
		"token": _active_editor_automation_token
	}
	if loader != null:
		loader.set_meta(EDITOR_GUARD, guard)
	return guard


func _end_editor_automation_call(guard: Dictionary) -> void:
	if not bool(guard.get("acquired", false)):
		return
	var token := int(guard.get("token", 0))
	if token != _active_editor_automation_token:
		return
	var loader = guard.loader.get_ref()
	if loader != null and is_same(loader.get_meta(EDITOR_GUARD, {}), guard):
		loader.remove_meta(EDITOR_GUARD)
	_clear_editor_automation_guard()




func _clear_editor_automation_guard() -> void:
	_active_editor_automation_tool = ""
	_active_editor_automation_started_msec = 0
	_active_editor_automation_token = 0


func _is_editor_automation_guard_acquired(guard: Dictionary) -> bool:
	return bool(guard.get("acquired", false))


func _merge_agent_context(params: Dictionary, arguments: Dictionary) -> void:
	if arguments.has("_mcp_context"):
		return
	if params.get("_mcp_context", null) is Dictionary:
		arguments["_mcp_context"] = (params.get("_mcp_context", {}) as Dictionary).duplicate(true)


func _resolve_tool_call_name(tool_name: String) -> Dictionary:
	var loader = _get_loader()
	if loader == null:
		return {"success": false}
	var candidates: Array = loader.get_visible_definitions_for_name(tool_name) if loader.has_method("get_visible_definitions_for_name") else loader.get_tool_definitions()
	for tool_def in candidates:
		if str(tool_def.get("name", "")) != tool_name:
			continue
		var exact_category = str(tool_def.get("category", ""))
		if exact_category.is_empty():
			break
		var resolved_tool = tool_name
		var exact_prefix = "%s_" % exact_category
		if tool_name.begins_with(exact_prefix):
			resolved_tool = tool_name.substr(exact_prefix.length())
		return {
			"success": true,
			"category": exact_category,
			"tool": resolved_tool
		}

	var matched_category := ""
	for state in loader.get_domain_states():
		var category = str(state.get("category", ""))
		if category.is_empty():
			continue
		var prefix = "%s_" % category
		if tool_name.begins_with(prefix) and prefix.length() > matched_category.length():
			matched_category = category

	if matched_category.is_empty():
		var parts = tool_name.split("_", true, 1)
		if parts.size() < 2:
			return {"success": false}
		return {
			"success": true,
			"category": parts[0],
			"tool": parts[1]
		}

	return {
		"success": true,
		"category": matched_category,
		"tool": tool_name.substr(matched_category.length() + 1)
	}


func _create_tool_result_payload(result: Dictionary, include_structured_content: bool = false) -> Dictionary:
	var normalized_result = _normalize_tool_result(result)
	var sanitized_result = _sanitize(normalized_result)
	var result_text = JSON.stringify(sanitized_result)
	var is_error = not normalized_result.get("success", false)

	_log_message("Tool response text length: %d, is_error=%s" % [result_text.length(), is_error], "debug")

	var payload := {
		"content": [{
			"type": "text",
			"text": result_text
		}],
		"isError": is_error
	}
	if include_structured_content:
		payload["structuredContent"] = sanitized_result
	return payload


func _normalize_tool_result(result) -> Dictionary:
	if not (result is Dictionary):
		return {
			"success": true,
			"data": result,
			"message": ""
		}

	var normalized: Dictionary = result.duplicate(true)
	var is_success = bool(normalized.get("success", true))
	normalized["success"] = is_success

	var reserved_keys = {
		"success": true,
		"data": true,
		"message": true,
		"error": true,
		"hints": true
	}
	if MCPToolActivityRegistry.is_protocol_activity_summary(normalized.get("activity", null)):
		reserved_keys["activity"] = true
	var extra_data := {}
	for key in normalized.keys():
		if reserved_keys.has(str(key)):
			continue
		extra_data[str(key)] = normalized[key]

	if is_success:
		if not normalized.has("data"):
			normalized["data"] = extra_data if not extra_data.is_empty() else null
		if not normalized.has("message"):
			normalized["message"] = ""
		normalized.erase("error")
		if normalized.has("hints") and normalized.get("hints", []).is_empty():
			normalized.erase("hints")
	else:
		if not normalized.has("error"):
			normalized["error"] = str(normalized.get("message", "Tool execution failed"))
		normalized.erase("message")
		if not normalized.has("data") and not extra_data.is_empty():
			normalized["data"] = extra_data

	for key in extra_data.keys():
		normalized.erase(key)

	return normalized


func _get_loader():
	if _get_tool_loader.is_valid():
		return _get_tool_loader.call()
	return null


func _ensure_tool_runtime_initialized() -> void:
	if _ensure_initialized.is_valid():
		_ensure_initialized.call()


func _sanitize(value):
	if _sanitize_for_json.is_valid():
		return _sanitize_for_json.call(value)
	return value


func _call_bool(callable_obj: Callable, args: Array, default_value: bool) -> bool:
	if callable_obj.is_valid():
		return bool(callable_obj.callv(args))
	return default_value


func _tool_has_advertised_output_schema(loader, tool_name: String) -> bool:
	if loader == null:
		return false
	if loader.has_method("get_exposed_tool_definition"):
		var definition: Dictionary = loader.get_exposed_tool_definition(tool_name)
		if definition.is_empty():
			return false
		var schema := ToolPresentationService.build_tool_output_schema(definition)
		return schema is Dictionary and not (schema as Dictionary).is_empty()
	if loader != null and loader.has_method("get_exposed_tool_definitions"):
		for tool_def in loader.get_exposed_tool_definitions():
			if not (tool_def is Dictionary):
				continue
			var exposed_def := tool_def as Dictionary
			var exposed_name := str(exposed_def.get("full_name", exposed_def.get("name", "")))
			if exposed_name != tool_name:
				continue
			var presented_schema := ToolPresentationService.build_tool_output_schema(exposed_def)
			return presented_schema is Dictionary and not (presented_schema as Dictionary).is_empty()
		return false
	if not loader.has_method("get_tool_definitions"):
		return false
	for tool_def in loader.get_tool_definitions():
		if not (tool_def is Dictionary):
			continue
		var def_dict := tool_def as Dictionary
		var full_name := str(def_dict.get("full_name", def_dict.get("name", "")))
		if full_name != tool_name:
			continue
		var output_schema = def_dict.get("outputSchema", null)
		return output_schema is Dictionary and not (output_schema as Dictionary).is_empty()
	return false


func _resolve_timeout_ms(context_value, environment_name: String, default_value: int, minimum_value: int) -> int:
	if context_value is int or context_value is float:
		var numeric_value := int(context_value)
		if numeric_value >= minimum_value:
			return numeric_value
	if OS.has_environment(environment_name):
		var raw_value := OS.get_environment(environment_name).strip_edges()
		if raw_value.is_valid_int():
			var parsed_value := int(raw_value)
			if parsed_value >= minimum_value:
				return parsed_value
	return default_value


func _release_tool_call_task(task_id: int) -> void:
	var task = _active_tool_call_tasks.get(task_id, null)
	_active_tool_call_tasks.erase(task_id)
	if not (task is ToolCallTask):
		_retired_tool_call_tasks.erase(task_id)
		_retired_tool_call_task_ticks.erase(task_id)
		return
	task.release_payload()
	_retired_tool_call_tasks[task_id] = task
	_retired_tool_call_task_ticks[task_id] = Time.get_ticks_msec()
	_prune_retired_tool_call_tasks()


func _release_tool_call_tasks() -> void:
	for task in _active_tool_call_tasks.values():
		if task is ToolCallTask:
			task.release_owner()
	for task in _retired_tool_call_tasks.values():
		if task is ToolCallTask:
			task.release_owner()
	_active_tool_call_tasks.clear()
	_retired_tool_call_tasks.clear()
	_retired_tool_call_task_ticks.clear()


func _complete_tool_call_task(task_id: int) -> void:
	if task_id == _editor_task_id:
		_editor_task_id = 0
		_clear_editor_automation_guard()
	_active_tool_call_tasks.erase(task_id)
	_retired_tool_call_tasks.erase(task_id)
	_retired_tool_call_task_ticks.erase(task_id)


func _prune_retired_tool_call_tasks() -> void:
	if _retired_tool_call_tasks.is_empty():
		return
	var now := Time.get_ticks_msec()
	for task_id in _retired_tool_call_tasks.keys():
		var retired_at := int(_retired_tool_call_task_ticks.get(task_id, now))
		if now - retired_at >= RETIRED_TOOL_CALL_TASK_TTL_MS:
			_drop_retired_tool_call_task(int(task_id))
	while _retired_tool_call_tasks.size() > MAX_RETIRED_TOOL_CALL_TASKS:
		var oldest_task_id := -1
		var oldest_ticks := now
		for task_id in _retired_tool_call_tasks.keys():
			var retired_at := int(_retired_tool_call_task_ticks.get(task_id, now))
			if oldest_task_id == -1 or retired_at < oldest_ticks:
				oldest_task_id = int(task_id)
				oldest_ticks = retired_at
		if oldest_task_id == -1:
			return
		_drop_retired_tool_call_task(oldest_task_id)


func _drop_retired_tool_call_task(task_id: int) -> void:
	var task = _retired_tool_call_tasks.get(task_id, null)
	if task is ToolCallTask:
		task.release_owner()
	_retired_tool_call_tasks.erase(task_id)
	_retired_tool_call_task_ticks.erase(task_id)


func _log_message(message: String, level: String) -> void:
	if _log.is_valid():
		_log.call(message, level)
