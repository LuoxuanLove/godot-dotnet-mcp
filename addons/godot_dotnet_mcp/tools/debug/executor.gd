@tool
extends "res://addons/godot_dotnet_mcp/tools/base_tools.gd"

## Debug and console tools for Godot MCP
## Provides logging, debugging, and performance monitoring

const MCPDebugBuffer = preload("res://addons/godot_dotnet_mcp/tools/mcp_debug_buffer.gd")
const MCPRuntimeDebugStore = preload("res://addons/godot_dotnet_mcp/tools/shared/mcp_runtime_debug_store.gd")

const DOTNET_DEFAULT_TIMEOUT_SEC := 30
const DOTNET_BRIDGE_CSPROJ_PATH := "res://addons/godot_dotnet_mcp/.dotnet_bridge/DotnetBridge.csproj"
const AsyncProcessRunner = preload("res://addons/godot_dotnet_mcp/plugin/runtime/async_process_runner.gd")

var _process_runner := AsyncProcessRunner.new()
var _disposed := false
var _active_build_requests := 0
# The public executor and the system atomic bridge use separate instances.
static var _last_dotnet_result: Dictionary = {}
static var _build_generation := 0
static var _published_generation := 0

func get_tools() -> Array[Dictionary]:
	return [
		{
			"name": "log_write",
			"description": """LOG WRITE: Write messages to Godot's console/output.

ACTIONS:
- print: Print a message
- warning: Print a warning message
- error: Print an error message
- rich: Print rich text (supports BBCode)

EXAMPLES:
- Print message: {"action": "print", "message": "Hello from MCP"}
- Warning: {"action": "warning", "message": "Something might be wrong"}
- Error: {"action": "error", "message": "Something went wrong!"}""",
			"inputSchema": {
				"type": "object",
				"properties": {
					"action": {
						"type": "string",
						"enum": ["print", "warning", "error", "rich"],
						"description": "Log action"
					},
					"message": {
						"type": "string",
						"description": "Message to log"
					},
					"limit": {
						"type": "integer",
						"description": "Max number of events to return"
					}
				},
				"required": ["action"]
			}
		},
		{
			"name": "log_buffer",
			"description": """LOG BUFFER: Read or clear buffered MCP debug events.

ACTIONS:
- get_recent: Read recent buffered debug events
- get_errors: Read buffered warning/error events
- clear_buffer: Clear buffered debug events

EXAMPLES:
- Read recent events: {"action": "get_recent", "limit": 20}
- Read errors only: {"action": "get_errors", "limit": 20}
- Clear buffer: {"action": "clear_buffer"}""",
			"inputSchema": {
				"type": "object",
				"properties": {
					"action": {
						"type": "string",
						"enum": ["get_recent", "get_errors", "clear_buffer"],
						"description": "Buffer action"
					},
					"limit": {
						"type": "integer",
						"description": "Max number of events to return"
					}
				},
				"required": ["action"]
			}
		},
		{
			"name": "runtime_bridge",
			"description": """RUNTIME BRIDGE: Read structured runtime bridge events from the running project.

ACTIONS:
- get_recent: Read recent runtime bridge events
- get_since_event_id: Read the next runtime bridge events after an event_id cursor
- get_errors: Read runtime bridge warning/error events
- get_sessions: Read editor debugger session states
- get_summary: Read a combined runtime bridge summary
- clear_buffer: Clear captured runtime bridge events and session state
- get_recent_filtered: Read recent events filtered by level (error/warning/info) with tail support
- get_errors_context: Read error events with enriched context (error_type, message, script, node, stacktrace)
- get_scene_snapshot: Read last captured scene state (node tree, properties, signals) from runtime bridge

EXAMPLES:
- Read runtime events: {"action": "get_recent", "limit": 20}
- Read runtime events after a cursor: {"action": "get_since_event_id", "after_event_id": 42, "limit": 20}
- Read runtime errors: {"action": "get_errors", "limit": 20}
- Read debugger sessions: {"action": "get_sessions"}
- Filtered by level: {"action": "get_recent_filtered", "level": "error", "tail": 10}
- Error context: {"action": "get_errors_context", "limit": 10}
- Scene snapshot: {"action": "get_scene_snapshot"}""",
			"inputSchema": {
				"type": "object",
				"properties": {
					"action": {
						"type": "string",
						"enum": ["get_recent", "get_since_event_id", "get_errors", "get_sessions", "get_summary", "clear_buffer", "get_recent_filtered", "get_errors_context", "get_scene_snapshot"],
						"description": "Runtime bridge action"
					},
					"after_event_id": {
						"type": "integer",
						"description": "Return events with event_id greater than this cursor (for get_since_event_id)"
					},
					"limit": {
						"type": "integer",
						"description": "Max number of events to return"
					},
					"level": {
						"type": "string",
						"enum": ["error", "warning", "info"],
						"description": "Log level filter for get_recent_filtered"
					},
					"tail": {
						"type": "integer",
						"description": "Return only the last N events (for get_recent_filtered)"
					}
				},
				"required": ["action"]
			}
		},
		{
			"name": "dotnet",
			"description": """DOTNET DIAGNOSTICS: Run dotnet restore/build and return structured results.

ACTIONS:
- restore: Execute dotnet restore for a .csproj
- build: Execute dotnet build and parse warnings/errors
- get_last_result: Read the most recent explicit build diagnostics without starting a process

NOTES:
- build uses --no-restore and quiet MSBuild output
- build and restore use asynchronous execution with a 30-second default and a 120-second maximum

EXAMPLES:
- Restore: {"action": "restore", "path": "res://YourGame.csproj"}
- Build: {"action": "build", "path": "res://YourGame.csproj"}
- Build with timeout: {"action": "build", "path": "res://YourGame.csproj", "timeout_sec": 45}""",
			"inputSchema": {
				"type": "object",
				"properties": {
					"action": {
						"type": "string",
						"enum": ["restore", "build", "get_last_result"],
						"description": "dotnet action"
					},
					"path": {
						"type": "string",
						"description": "Optional .csproj path"
					},
					"timeout_sec": {
						"type": "integer",
						"description": "Execution timeout in seconds"
					}
				},
				"required": ["action"]
			}
		},
		{
			"name": "performance",
			"description": """PERFORMANCE: Get performance metrics and monitor resource usage.

ACTIONS:
- get_fps: Get current FPS
- get_memory: Get memory usage statistics
- get_monitors: Get all performance monitors
- get_render_info: Get rendering statistics

EXAMPLES:
- Get FPS: {"action": "get_fps"}
- Get memory: {"action": "get_memory"}
- Get all monitors: {"action": "get_monitors"}""",
			"inputSchema": {
				"type": "object",
				"properties": {
					"action": {
						"type": "string",
						"enum": ["get_fps", "get_memory", "get_monitors", "get_render_info"],
						"description": "Performance action"
					}
				},
				"required": ["action"]
			}
		},
		{
			"name": "profiler",
			"description": """PROFILER: Control the built-in profiler.

ACTIONS:
- start: Start profiling
- stop: Stop profiling
- is_active: Check if profiler is running
- get_summary: Return profiler/debugger summary available to the plugin

NOTE: Full profiling data is only available in the running game, not in editor.

EXAMPLES:
- Start profiling: {"action": "start"}
- Stop profiling: {"action": "stop"}
- Check status: {"action": "is_active"}""",
			"inputSchema": {
				"type": "object",
				"properties": {
					"action": {
						"type": "string",
						"enum": ["start", "stop", "is_active", "get_summary"],
						"description": "Profiler action"
					}
				},
				"required": ["action"]
			}
		},
		{
			"name": "editor_log",
			"description": """EDITOR LOG: Read or clear the Godot editor Output panel (EditorLog).

Reads the editor's Output panel content directly — distinct from log_buffer (MCP internal events)
and runtime_bridge (EngineDebugger structured events). Use this to capture print() output,
GDScript runtime push_error/push_warning, and third-party plugin log lines.

NOTE: Returned content reflects the current EditorLog filter state. If the user has filters
active (e.g. "errors only"), some lines may be absent. Toggle filters in the Output panel
to control visibility before reading.

ACTIONS:
- get_output: Read current Output panel lines (up to `limit`, newest last)
- get_errors: Extract error/warning lines from the Output panel
- clear: Clear the Output panel

EXAMPLES:
- Read output: {"action": "get_output", "limit": 100}
- Read errors: {"action": "get_errors", "limit": 50}
- Read errors without warnings: {"action": "get_errors", "include_warnings": false}
- Clear panel: {"action": "clear"}""",
			"inputSchema": {
				"type": "object",
				"properties": {
					"action": {
						"type": "string",
						"enum": ["get_output", "get_errors", "clear"],
						"description": "EditorLog action"
					},
					"limit": {
						"type": "integer",
						"description": "Max number of lines/errors to return (default: get_output=100, get_errors=50)"
					},
					"include_warnings": {
						"type": "boolean",
						"description": "Include warning lines in get_errors (default: true)"
					}
				},
				"required": ["action"]
			}
		},
		{
			"name": "class_db",
			"description": """CLASS DATABASE: Query information about Godot classes.

ACTIONS:
- get_class_list: Get all available classes
- get_class_info: Get detailed info about a class
- get_class_methods: Get methods of a class
- get_class_properties: Get properties of a class
- get_class_signals: Get signals of a class
- get_inheriters: Get classes that inherit from a class
- class_exists: Check if a class exists

EXAMPLES:
- Get all classes: {"action": "get_class_list"}
- Get Node2D info: {"action": "get_class_info", "class_name": "Node2D"}
- Get methods: {"action": "get_class_methods", "class_name": "CharacterBody2D"}
- Get inheriters: {"action": "get_inheriters", "class_name": "Node"}""",
			"inputSchema": {
				"type": "object",
				"properties": {
					"action": {
						"type": "string",
						"enum": ["get_class_list", "get_class_info", "get_class_methods", "get_class_properties", "get_class_signals", "get_inheriters", "class_exists"],
						"description": "ClassDB action"
					},
					"class_name": {
						"type": "string",
						"description": "Class name to query"
					},
					"include_inherited": {
						"type": "boolean",
						"description": "Include inherited members"
					}
				},
				"required": ["action"]
			}
		}
	]


func execute(tool_name: String, args: Dictionary) -> Dictionary:
	match tool_name:
		"log_write":
			return _execute_log_write(args)
		"log_buffer":
			return _execute_log_buffer(args)
		"runtime_bridge":
			return _execute_runtime_bridge(args)
		"dotnet":
			if str(args.get("action", "")) == "get_last_result":
				var requested := str(args.get("path", "")).strip_edges()
				var snapshot := _last_dotnet_result.duplicate(true)
				if not requested.is_empty() and snapshot.get("project_path", "") != _normalize_res_path(requested):
					snapshot.clear()
				snapshot["diagnostics_available"] = bool(snapshot.get("diagnostics_available", false))
				snapshot["source"] = "last_explicit_build"
				return _success(snapshot)
			return _error(tr("dotnet build and restore require asynchronous execution"), {"error_type": "async_required"})
		"performance":
			return _execute_performance(args)
		"profiler":
			return _execute_profiler(args)
		"class_db":
			return _execute_class_db(args)
		"editor_log":
			return _execute_editor_log(args)
		_:
			return _error("Unknown tool: %s" % tool_name)


func execute_async(tool_name: String, args: Dictionary) -> Dictionary:
	if tool_name == "dotnet" and str(args.get("action", "")) != "get_last_result":
		_active_build_requests += 1
		var result := await _execute_dotnet_async(args)
		_active_build_requests -= 1
		return result
	return execute(tool_name, args)


func has_active_process() -> bool:
	return _active_build_requests > 0


func dispose() -> void:
	_disposed = true
	_process_runner.cancel_all()
	dispose_context()


# ==================== LOG ====================

func _execute_log_write(args: Dictionary) -> Dictionary:
	var action = args.get("action", "")
	var message = args.get("message", "")

	match action:
		"print":
			if message.is_empty():
				return _error("Message is required")
			print("[MCP] %s" % message)
			MCPDebugBuffer.record("info", "debug_log_write", message)
		"warning":
			if message.is_empty():
				return _error("Message is required")
			push_warning("[MCP] %s" % message)
			MCPDebugBuffer.record("warning", "debug_log_write", message)
		"error":
			if message.is_empty():
				return _error("Message is required")
			push_error("[MCP] %s" % message)
			MCPDebugBuffer.record("error", "debug_log_write", message)
		"rich":
			if message.is_empty():
				return _error("Message is required")
			print_rich(message)
			MCPDebugBuffer.record("info", "debug_log_write", message)
		_:
			return _error("Unknown action: %s" % action)

	return _success({
		"action": action,
		"message": message
	}, "Message logged")


func _execute_log_buffer(args: Dictionary) -> Dictionary:
	match args.get("action", ""):
		"get_recent":
			return _success({
				"count": MCPDebugBuffer.size(),
				"events": MCPDebugBuffer.get_recent(int(args.get("limit", 50)))
			})
		"get_errors":
			var events := MCPDebugBuffer.get_by_levels(["warning", "error"], int(args.get("limit", 50)))
			return _success({
				"count": events.size(),
				"events": events
			})
		"clear_buffer":
			MCPDebugBuffer.clear()
			return _success({"count": 0}, "Debug buffer cleared")
		_:
			return _error("Unknown action: %s" % str(args.get("action", "")))


func _execute_runtime_bridge(args: Dictionary) -> Dictionary:
	match str(args.get("action", "")):
		"get_recent":
			var recent_events := MCPRuntimeDebugStore.get_recent(int(args.get("limit", 50)))
			return _success({
				"bridge_status": MCPRuntimeDebugStore.get_bridge_status(),
				"count": recent_events.size(),
				"events": recent_events
			})
		"get_since_event_id":
			var cursor_events := _get_runtime_events_after_event_id(int(args.get("after_event_id", -1)), int(args.get("limit", 50)))
			return _success({
				"bridge_status": MCPRuntimeDebugStore.get_bridge_status(),
				"count": cursor_events.size(),
				"events": cursor_events
			})
		"get_errors":
			var events := MCPRuntimeDebugStore.get_errors(int(args.get("limit", 50)))
			return _success({
				"bridge_status": MCPRuntimeDebugStore.get_bridge_status(),
				"count": events.size(),
				"events": events
			})
		"get_sessions":
			var sessions := MCPRuntimeDebugStore.get_sessions()
			return _success({
				"bridge_status": MCPRuntimeDebugStore.get_bridge_status(),
				"count": sessions.size(),
				"sessions": sessions
			})
		"get_summary":
			return _success(MCPRuntimeDebugStore.get_summary())
		"clear_buffer":
			MCPRuntimeDebugStore.clear()
			return _success({"count": 0}, "Runtime bridge buffer cleared")
		"get_recent_filtered":
			return _execute_runtime_bridge_filtered(args)
		"get_errors_context":
			return _execute_runtime_bridge_errors_context(args)
		"get_scene_snapshot":
			return _execute_runtime_bridge_scene_snapshot(args)
		_:
			return _error("Unknown action: %s" % str(args.get("action", "")))


func _get_runtime_events_after_event_id(after_event_id: int, limit: int) -> Array[Dictionary]:
	var resolved_limit := maxi(limit, 0)
	var filtered: Array[Dictionary] = []
	if resolved_limit == 0:
		return filtered
	for event in MCPRuntimeDebugStore.get_recent(100000):
		if int(event.get("event_id", -1)) <= after_event_id:
			continue
		filtered.append(event.duplicate(true))
		if filtered.size() >= resolved_limit:
			break
	return filtered


func _execute_runtime_bridge_filtered(args: Dictionary) -> Dictionary:
	var level: String = str(args.get("level", ""))
	var tail: int = int(args.get("tail", 0))
	var limit: int = int(args.get("limit", 100))

	var all_events: Array[Dictionary] = MCPRuntimeDebugStore.get_recent(limit)
	var filtered: Array[Dictionary] = []

	for evt in all_events:
		var payload = evt.get("payload", {})
		if not (payload is Dictionary):
			payload = {}
		var evt_level: String = str(payload.get("level", "info"))
		if level.is_empty() or evt_level == level:
			filtered.append(evt)

	if tail > 0 and filtered.size() > tail:
		var tail_items: Array[Dictionary] = []
		for i in range(filtered.size() - tail, filtered.size()):
			tail_items.append(filtered[i])
		filtered = tail_items

	return _success({
		"bridge_status": MCPRuntimeDebugStore.get_bridge_status(),
		"filter_level": level if not level.is_empty() else "all",
		"count": filtered.size(),
		"events": filtered
	})


func _execute_runtime_bridge_errors_context(args: Dictionary) -> Dictionary:
	var limit: int = int(args.get("limit", 20))
	var raw_errors: Array[Dictionary] = MCPRuntimeDebugStore.get_errors(limit)

	var enriched: Array = []
	for evt in raw_errors:
		var payload = evt.get("payload", {})
		if not (payload is Dictionary):
			payload = {}

		var ctx: Dictionary = {
			"timestamp": str(evt.get("timestamp_text", "")),
			"session_id": evt.get("session_id", -1),
			"error_type": str(payload.get("error_type", payload.get("level", "error"))),
			"message": str(payload.get("message", "")),
			"script": str(payload.get("script", payload.get("source", ""))),
			"line": int(payload.get("line", payload.get("line_number", -1))),
			"node": str(payload.get("node", payload.get("node_path", ""))),
			"stacktrace": payload.get("stacktrace", payload.get("stack_trace", []))
		}
		enriched.append(ctx)

	return _success({
		"bridge_status": MCPRuntimeDebugStore.get_bridge_status(),
		"count": enriched.size(),
		"errors": enriched,
		"note": "Fields may be empty if not captured by the runtime bridge"
	})


func _execute_runtime_bridge_scene_snapshot(_args: Dictionary) -> Dictionary:
	var sessions: Dictionary = MCPRuntimeDebugStore.get_sessions()
	var recent_events: Array[Dictionary] = MCPRuntimeDebugStore.get_recent(50)

	# Look for scene-related events
	var scene_events: Array = []
	for evt in recent_events:
		var kind: String = str(evt.get("kind", ""))
		if kind in ["scene_changed", "scene_loaded", "scene_ready", "node_added", "node_removed",
				"script_error", "ready", "enter_tree", "close_requested", "exit_tree"]:
			scene_events.append(evt)

	# Get last known scene from events
	var last_scene: String = ""
	for evt in recent_events:
		var payload = evt.get("payload", {})
		if payload is Dictionary:
			var scene_path: String = str(payload.get("scene", payload.get("scene_path", "")))
			if not scene_path.is_empty():
				last_scene = scene_path
				break

	return _success({
		"bridge_status": MCPRuntimeDebugStore.get_bridge_status(),
		"session_count": sessions.size(),
		"last_known_scene": last_scene,
		"scene_event_count": scene_events.size(),
		"scene_events": scene_events,
		"note": "Snapshot reflects last captured runtime state. Run the project to capture live data."
	})


func _execute_dotnet_async(args: Dictionary) -> Dictionary:
	var action = str(args.get("action", "")).strip_edges()
	if action != "build" and action != "restore":
		return _error("Unknown action: %s" % action)

	var timeout_sec = int(args.get("timeout_sec", DOTNET_DEFAULT_TIMEOUT_SEC))
	if timeout_sec <= 0:
		timeout_sec = DOTNET_DEFAULT_TIMEOUT_SEC

	var deadline := Time.get_ticks_msec() + clampi(timeout_sec, 1, 120) * 1000
	var scope: AsyncProcessRunner.Request = args.get("_process_scope")
	if scope != null and scope.deadline > 0:
		deadline = mini(deadline, scope.deadline)
	var project_path := await _resolve_csproj_path(str(args.get("path", "")), deadline, scope)
	if _disposed or (scope != null and scope.expired()):
		return _error(tr("Build cancelled during project discovery."))
	if Time.get_ticks_msec() >= deadline:
		return _error(tr("Project discovery timed out."))
	if project_path.is_empty():
		return _error("No .csproj file found under res://")

	var admission := {}
	var command_result = await _run_dotnet_command_async(action, project_path, deadline, scope, admission)
	if not bool(command_result.get("success", false)):
		return command_result

	var data = command_result.get("data", {})
	if action == "build":
		if int(admission.get("generation", 0)) > _published_generation and not _disposed and (scope == null or not scope.expired()):
			_published_generation = int(admission.generation)
			_last_dotnet_result = data.duplicate(true)
			_last_dotnet_result["recorded_at_unix"] = int(Time.get_unix_time_from_system())
		if int(data.get("exit_code", 1)) != 0:
			return _error("dotnet build failed", data)
		return _success(data, "dotnet build completed")

	if int(data.get("exit_code", 1)) != 0:
		return _error("dotnet restore failed", data)
	return _success(data, "dotnet restore completed")


func _resolve_csproj_path(requested_path: String, deadline: int = 0, scope: AsyncProcessRunner.Request = null) -> String:
	var normalized_path = _normalize_res_path(requested_path)
	if not normalized_path.is_empty():
		if not normalized_path.ends_with(".csproj"):
			return ""
		if not FileAccess.file_exists(normalized_path):
			return ""
		return normalized_path

	var project_paths := await _find_csproj_files("res://", deadline, scope)
	if project_paths.is_empty():
		return ""
	return project_paths[0]


func _find_csproj_files(dir_path: String, deadline: int = 0, scope: AsyncProcessRunner.Request = null) -> Array[String]:
	var results: Array[String] = []
	var pending: Array[String] = [dir_path]
	var tree := Engine.get_main_loop() as SceneTree
	var slice_start := Time.get_ticks_usec()
	while not pending.is_empty():
		var folder := str(pending.pop_back())
		var dir := DirAccess.open(folder)
		if dir == null:
			continue
		dir.list_dir_begin()
		while true:
			if deadline > 0 and tree != null and Time.get_ticks_usec() - slice_start >= 2000:
				await tree.process_frame
				slice_start = Time.get_ticks_usec()
			if _disposed or (scope != null and scope.expired()) or (deadline > 0 and Time.get_ticks_msec() >= deadline):
				dir.list_dir_end()
				return []
			var entry := dir.get_next()
			if entry.is_empty():
				break
			if entry.begins_with("."):
				continue
			var child := folder.path_join(entry)
			if dir.current_is_dir():
				if not dir.is_link(entry):
					pending.append(child)
			elif entry.ends_with(".csproj") and not dir.is_link(entry):
				var normalized := _normalize_res_path(child)
				if normalized.begins_with("res://") and not _is_plugin_bridge_csproj(normalized):
					results.append(normalized)
		dir.list_dir_end()
	results.sort()
	return results


func _is_plugin_bridge_csproj(path: String) -> bool:
	return _normalize_res_path(path) == DOTNET_BRIDGE_CSPROJ_PATH


func _run_dotnet_command_async(action: String, project_path: String, deadline: int, scope: AsyncProcessRunner.Request, admission: Dictionary) -> Dictionary:
	var global_project_path = ProjectSettings.globalize_path(project_path)
	var args: Array[String] = [action, global_project_path, "--nologo", "-v:q"]
	if action == "build":
		args.append("--no-restore")
	if action == "build" or action == "restore":
		args.append("--disable-build-servers")

	var on_started := func():
		if action == "build" and not _is_plugin_bridge_csproj(project_path):
			_build_generation += 1
			admission.generation = _build_generation
	var command_result: Dictionary = await _process_runner.run_async("dotnet", PackedStringArray(args), deadline - Time.get_ticks_msec(), scope, on_started)
	if not bool(command_result.get("success", false)):
		return command_result

	var data = command_result.get("data", {})
	var output_text = str(data.get("output_text", ""))
	if bool(data.get("timed_out", false)):
		return _error(tr("dotnet %s timed out") % action, _build_dotnet_result_data(action, project_path, args, data, output_text))
	if bool(data.get("cancelled", false)):
		return _error(tr("dotnet %s cancelled") % action, _build_dotnet_result_data(action, project_path, args, data, output_text))

	if _is_dotnet_missing(output_text):
		return _error("dotnet SDK not available", _build_dotnet_result_data(action, project_path, args, data, output_text))

	return {
		"success": true,
		"data": _build_dotnet_result_data(action, project_path, args, data, output_text)
	}


func _build_dotnet_result_data(action: String, project_path: String, args: Array[String], command_data: Dictionary, output_text: String) -> Dictionary:
	var diagnostics = _parse_msbuild_diagnostics(output_text)
	var completed := not bool(command_data.get("timed_out", false)) and not bool(command_data.get("cancelled", false))
	var has_result: bool = int(command_data.get("exit_code", -1)) == 0 or not diagnostics.get("errors", []).is_empty()
	return {
		"action": action,
		"project_path": project_path,
		"project_path_global": ProjectSettings.globalize_path(project_path),
		"command": args.duplicate(),
		"exit_code": int(command_data.get("exit_code", -1)),
		"timed_out": bool(command_data.get("timed_out", false)),
		"cancelled": bool(command_data.get("cancelled", false)),
		"output_truncated": bool(command_data.get("output_truncated", false)),
		"diagnostics_available": action == "build" and completed and has_result and not bool(command_data.get("output_truncated", false)),
		"duration_ms": int(command_data.get("duration_ms", 0)),
		"warning_count": diagnostics.get("warnings", []).size(),
		"warnings": diagnostics.get("warnings", []),
		"error_count": diagnostics.get("errors", []).size(),
		"errors": diagnostics.get("errors", []),
		"output_line_count": output_text.split("\n").size(),
		"output_excerpt": _build_output_excerpt(output_text, 80)
	}


func _is_dotnet_missing(output_text: String) -> bool:
	var lowered = output_text.to_lower()
	return lowered.contains("is not recognized as an internal or external command") \
		or lowered.contains("a compatible .net sdk was not found") \
		or lowered.contains("command not found") \
		or lowered.contains("could not execute because the specified command or file was not found")


func _parse_msbuild_diagnostics(output_text: String) -> Dictionary:
	var warnings: Array[Dictionary] = []
	var errors: Array[Dictionary] = []
	var seen_keys := {}
	var regex = RegEx.new()
	regex.compile("^(.*?)(?:\\((\\d+)(?:,(\\d+))?\\))?\\s*:\\s+(error|warning)\\s+([A-Za-z]+\\d+):\\s+(.*?)(?:\\s+\\[.*\\])?$")

	for raw_line in output_text.split("\n"):
		var line = raw_line.strip_edges()
		if line.is_empty():
			continue
		var match_result = regex.search(line)
		if match_result == null:
			continue

		var source_file = str(match_result.get_string(1)).replace("\\", "/")
		var source_line = int(match_result.get_string(2))
		var source_column = 0
		if not str(match_result.get_string(3)).is_empty():
			source_column = int(match_result.get_string(3))
		var severity = str(match_result.get_string(4))
		var code = str(match_result.get_string(5))
		var message = str(match_result.get_string(6)).strip_edges()
		var res_path = _absolute_path_to_res(source_file)
		var dedupe_key = "%s|%d|%d|%s|%s|%s" % [source_file, source_line, source_column, severity, code, message]
		if seen_keys.has(dedupe_key):
			continue
		seen_keys[dedupe_key] = true

		var diagnostic = {
			"severity": severity,
			"code": code,
			"message": message,
			"source_file": source_file,
			"source_path": res_path,
			"source_line": source_line,
			"source_column": source_column,
			"open_command": null
		}
		if not res_path.is_empty():
			diagnostic["open_command"] = {
				"path": res_path,
				"line": source_line
			}

		if severity == "warning":
			warnings.append(diagnostic)
		else:
			errors.append(diagnostic)

	return {
		"warnings": warnings,
		"errors": errors
	}


func _absolute_path_to_res(source_file: String) -> String:
	var project_root = ProjectSettings.globalize_path("res://").replace("\\", "/")
	var normalized_source = source_file.replace("\\", "/")
	if OS.get_name() == "Windows":
		project_root = project_root.to_lower()
		normalized_source = normalized_source.to_lower()

	if not normalized_source.begins_with(project_root):
		return ""

	var relative_path = source_file.replace("\\", "/").substr(ProjectSettings.globalize_path("res://").replace("\\", "/").length())
	relative_path = relative_path.trim_prefix("/")
	return "res://%s" % relative_path


func _build_output_excerpt(output_text: String, max_lines: int) -> String:
	var lines = output_text.split("\n")
	if lines.size() <= max_lines:
		return output_text.strip_edges()
	return "\n".join(lines.slice(lines.size() - max_lines)).strip_edges()


# ==================== PERFORMANCE ====================

func _execute_performance(args: Dictionary) -> Dictionary:
	var action = args.get("action", "")

	match action:
		"get_fps":
			return _get_fps()
		"get_memory":
			return _get_memory()
		"get_monitors":
			return _get_monitors()
		"get_render_info":
			return _get_render_info()
		_:
			return _error("Unknown action: %s" % action)


func _get_fps() -> Dictionary:
	return _success({
		"fps": Performance.get_monitor(Performance.TIME_FPS),
		"process_time": Performance.get_monitor(Performance.TIME_PROCESS),
		"physics_time": Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)
	})


func _get_memory() -> Dictionary:
	return _success({
		"static_memory": Performance.get_monitor(Performance.MEMORY_STATIC),
		"static_memory_max": Performance.get_monitor(Performance.MEMORY_STATIC_MAX),
		"message_buffer_max": Performance.get_monitor(Performance.MEMORY_MESSAGE_BUFFER_MAX)
	})


func _get_monitors() -> Dictionary:
	var monitors = {}

	# Time monitors
	monitors["time"] = {
		"fps": Performance.get_monitor(Performance.TIME_FPS),
		"process": Performance.get_monitor(Performance.TIME_PROCESS),
		"physics_process": Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS),
		"navigation_process": Performance.get_monitor(Performance.TIME_NAVIGATION_PROCESS)
	}

	# Memory monitors
	monitors["memory"] = {
		"static": Performance.get_monitor(Performance.MEMORY_STATIC),
		"static_max": Performance.get_monitor(Performance.MEMORY_STATIC_MAX)
	}

	# Object monitors
	monitors["objects"] = {
		"count": Performance.get_monitor(Performance.OBJECT_COUNT),
		"resource_count": Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT),
		"node_count": Performance.get_monitor(Performance.OBJECT_NODE_COUNT),
		"orphan_node_count": Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	}

	# Render monitors
	monitors["render"] = {
		"total_objects_in_frame": Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME),
		"total_primitives_in_frame": Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME),
		"total_draw_calls_in_frame": Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
	}

	# Physics monitors
	monitors["physics_2d"] = {
		"active_objects": Performance.get_monitor(Performance.PHYSICS_2D_ACTIVE_OBJECTS),
		"collision_pairs": Performance.get_monitor(Performance.PHYSICS_2D_COLLISION_PAIRS),
		"island_count": Performance.get_monitor(Performance.PHYSICS_2D_ISLAND_COUNT)
	}

	monitors["physics_3d"] = {
		"active_objects": Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS),
		"collision_pairs": Performance.get_monitor(Performance.PHYSICS_3D_COLLISION_PAIRS),
		"island_count": Performance.get_monitor(Performance.PHYSICS_3D_ISLAND_COUNT)
	}

	return _success(monitors)


func _get_render_info() -> Dictionary:
	return _success({
		"total_objects": Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME),
		"total_primitives": Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME),
		"total_draw_calls": Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		"video_memory_used": Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)
	})


# ==================== PROFILER ====================

func _execute_profiler(args: Dictionary) -> Dictionary:
	var action = args.get("action", "")

	match action:
		"start":
			return _start_profiler()
		"stop":
			return _stop_profiler()
		"is_active":
			return _is_profiler_active()
		"get_summary":
			return _get_profiler_summary()
		_:
			return _error("Unknown action: %s" % action)


func _start_profiler() -> Dictionary:
	# Note: The profiler is controlled differently in Godot 4
	# This is a simplified interface
	return _success({
		"note": "Use the Debugger panel in editor to access full profiling"
	}, "Profiler control is available in the Debugger panel")


func _stop_profiler() -> Dictionary:
	return _success({
		"note": "Use the Debugger panel in editor to control profiling"
	}, "Profiler control is available in the Debugger panel")


func _is_profiler_active() -> Dictionary:
	return _success({
		"note": "Profiler status is shown in the Debugger panel"
	})


func _get_profiler_summary() -> Dictionary:
	return _success({
		"fps": Performance.get_monitor(Performance.TIME_FPS),
		"process_time": Performance.get_monitor(Performance.TIME_PROCESS),
		"physics_time": Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS),
		"static_memory": Performance.get_monitor(Performance.MEMORY_STATIC),
		"object_count": Performance.get_monitor(Performance.OBJECT_COUNT),
		"draw_calls": Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		"recent_debug_events": MCPDebugBuffer.get_recent(10),
		"note": "Summary is limited to metrics available from the editor-side plugin."
	})


# ==================== CLASS DB ====================

func _execute_class_db(args: Dictionary) -> Dictionary:
	var action = args.get("action", "")

	match action:
		"get_class_list":
			return _get_class_list()
		"get_class_info":
			return _get_class_info(args.get("class_name", ""))
		"get_class_methods":
			return _get_class_methods(args.get("class_name", ""), args.get("include_inherited", false))
		"get_class_properties":
			return _get_class_properties(args.get("class_name", ""), args.get("include_inherited", false))
		"get_class_signals":
			return _get_class_signals(args.get("class_name", ""), args.get("include_inherited", false))
		"get_inheriters":
			return _get_inheriters(args.get("class_name", ""))
		"class_exists":
			return _class_exists(args.get("class_name", ""))
		_:
			return _error("Unknown action: %s" % action)


func _get_class_list() -> Dictionary:
	var classes = ClassDB.get_class_list()
	var class_array: Array[String] = []

	for c in classes:
		class_array.append(str(c))

	class_array.sort()

	return _success({
		"count": class_array.size(),
		"classes": class_array
	})


func _get_class_info(cls_name: String) -> Dictionary:
	if cls_name.is_empty():
		return _error("Class name is required")

	if not ClassDB.class_exists(cls_name):
		return _error("Class not found: %s" % cls_name)

	return _success({
		"name": cls_name,
		"parent": str(ClassDB.get_parent_class(cls_name)),
		"can_instantiate": ClassDB.can_instantiate(cls_name),
		"is_class": ClassDB.is_parent_class(cls_name, "Object"),
		"method_count": ClassDB.class_get_method_list(cls_name, true).size(),
		"property_count": ClassDB.class_get_property_list(cls_name, true).size(),
		"signal_count": ClassDB.class_get_signal_list(cls_name, true).size()
	})


func _get_class_methods(cls_name: String, include_inherited: bool) -> Dictionary:
	if cls_name.is_empty():
		return _error("Class name is required")

	if not ClassDB.class_exists(cls_name):
		return _error("Class not found: %s" % cls_name)

	var methods_list = ClassDB.class_get_method_list(cls_name, not include_inherited)
	var methods: Array[Dictionary] = []

	for method in methods_list:
		methods.append({
			"name": str(method.name),
			"args": method.args.size(),
			"return_type": method.get("return", {}).get("type", 0),
			"flags": method.flags
		})

	return _success({
		"class": cls_name,
		"include_inherited": include_inherited,
		"count": methods.size(),
		"methods": methods
	})


func _get_class_properties(cls_name: String, include_inherited: bool) -> Dictionary:
	if cls_name.is_empty():
		return _error("Class name is required")

	if not ClassDB.class_exists(cls_name):
		return _error("Class not found: %s" % cls_name)

	var props_list = ClassDB.class_get_property_list(cls_name, not include_inherited)
	var properties: Array[Dictionary] = []

	for prop in props_list:
		properties.append({
			"name": str(prop.name),
			"type": prop.type,
			"hint": prop.hint,
			"usage": prop.usage
		})

	return _success({
		"class": cls_name,
		"include_inherited": include_inherited,
		"count": properties.size(),
		"properties": properties
	})


func _get_class_signals(cls_name: String, include_inherited: bool) -> Dictionary:
	if cls_name.is_empty():
		return _error("Class name is required")

	if not ClassDB.class_exists(cls_name):
		return _error("Class not found: %s" % cls_name)

	var signals_list = ClassDB.class_get_signal_list(cls_name, not include_inherited)
	var signals_arr: Array[Dictionary] = []

	for sig in signals_list:
		signals_arr.append({
			"name": str(sig.name),
			"args": sig.args.size()
		})

	return _success({
		"class": cls_name,
		"include_inherited": include_inherited,
		"count": signals_arr.size(),
		"signals": signals_arr
	})


func _get_inheriters(cls_name: String) -> Dictionary:
	if cls_name.is_empty():
		return _error("Class name is required")

	if not ClassDB.class_exists(cls_name):
		return _error("Class not found: %s" % cls_name)

	var inheriters = ClassDB.get_inheriters_from_class(cls_name)
	var inheriter_array: Array[String] = []

	for c in inheriters:
		inheriter_array.append(str(c))

	inheriter_array.sort()

	return _success({
		"class": cls_name,
		"count": inheriter_array.size(),
		"inheriters": inheriter_array
	})


func _class_exists(cls_name: String) -> Dictionary:
	if cls_name.is_empty():
		return _error("Class name is required")

	return _success({
		"class": cls_name,
		"exists": ClassDB.class_exists(cls_name)
	})


# ==================== EDITOR LOG ====================

var _editor_log_rtl_cache: WeakRef = null


func _execute_editor_log(args: Dictionary) -> Dictionary:
	var action := str(args.get("action", ""))
	match action:
		"get_output":
			return _editor_log_get_output(args)
		"get_errors":
			return _editor_log_get_errors(args)
		"clear":
			return _editor_log_clear()
		_:
			return _error("Unknown action: %s" % action)


func _editor_log_lines(rtl: RichTextLabel) -> PackedStringArray:
	# Track quoted values before filtering errors or applying the tail limit.
	var lines := rtl.get_parsed_text().split("\n")
	var continued_quote := ""
	var pattern := RegEx.create_from_string("(?i)(?:password|token|secret|credential|authorization|api[_.-]?key|private[_.-]?key)[\"']?\\s*[:=]\\s*([\"'])")
	for index in range(lines.size()):
		var line := lines[index]
		var start := 0
		if not continued_quote.is_empty():
			lines[index] = "[redacted]"
		while start < line.length():
			if continued_quote.is_empty():
				var opening := pattern.search(line, start)
				if opening == null:
					break
				continued_quote = opening.get_string(1)
				start = opening.get_end()
			var closing := line.find(continued_quote, start)
			if closing < 0:
				break
			var back := closing - 1
			while back >= 0 and line[back] == "\\":
				back -= 1
			if (closing - back - 1) % 2 == 0:
				continued_quote = ""
			start = closing + 1
	return lines


func _editor_log_get_output(args: Dictionary) -> Dictionary:
	var rtl := _get_editor_log_rtl()
	if rtl == null:
		return _error("EditorLog not accessible — ensure plugin is running inside the Godot editor")
	var limit := int(args.get("limit", 100))
	var all_lines := _editor_log_lines(rtl)
	var lines: Array[String] = []
	for raw_line in all_lines:
		var ln := raw_line.strip_edges()
		if not ln.is_empty():
			lines.append(ln)
	if limit > 0 and lines.size() > limit:
		var trimmed: Array[String] = []
		for i in range(lines.size() - limit, lines.size()):
			trimmed.append(lines[i])
		lines = trimmed
	return _success({
		"lines": lines,
		"line_count": lines.size(),
		"source": "editor_log",
		"note": "Content reflects current EditorLog filter state in the Output panel."
	})


func _editor_log_get_errors(args: Dictionary) -> Dictionary:
	var rtl := _get_editor_log_rtl()
	if rtl == null:
		return _error("EditorLog not accessible — ensure plugin is running inside the Godot editor")
	var limit := int(args.get("limit", 50))
	var include_warnings := bool(args.get("include_warnings", true))
	var all_lines := _editor_log_lines(rtl)
	var errors: Array = []
	var error_prefixes: Array[String] = ["ERROR:", "SCRIPT ERROR:", "USER ERROR:", "Parse Error:", "Invalid"]
	var warning_prefixes: Array[String] = ["WARNING:", "USER WARNING:", "SCRIPT WARNING:"]
	for raw_line in all_lines:
		var ln := raw_line.strip_edges()
		if ln.is_empty():
			continue
		var is_error := false
		for prefix in error_prefixes:
			if ln.begins_with(prefix):
				is_error = true
				break
		if is_error:
			errors.append(_parse_editor_log_error_line(ln, "error"))
			continue
		if include_warnings:
			for prefix in warning_prefixes:
				if ln.begins_with(prefix):
					errors.append(_parse_editor_log_error_line(ln, "warning"))
					break
	if limit > 0 and errors.size() > limit:
		errors = errors.slice(errors.size() - limit)
	return _success({
		"errors": errors,
		"error_count": errors.size()
	})


func _editor_log_clear() -> Dictionary:
	var rtl := _get_editor_log_rtl()
	if rtl == null:
		return _error("EditorLog not accessible — ensure plugin is running inside the Godot editor")
	rtl.clear()
	return _success({"cleared": true})


func _get_editor_log_rtl() -> RichTextLabel:
	if _editor_log_rtl_cache != null:
		var cached = _editor_log_rtl_cache.get_ref()
		if cached != null and is_instance_valid(cached):
			return cached as RichTextLabel
	var main_loop = Engine.get_main_loop()
	if not (main_loop is SceneTree):
		return null
	var root := (main_loop as SceneTree).root
	if root == null:
		return null
	var rtl := _find_editor_log_rtl(root)
	if rtl != null:
		_editor_log_rtl_cache = weakref(rtl)
	return rtl


func _find_editor_log_rtl(node: Node) -> RichTextLabel:
	if node.get_class() == "EditorLog":
		var direct_rtl := _find_first_rich_text_label(node)
		if direct_rtl != null:
			return direct_rtl
	var node_name := str(node.name)
	if node_name == "Output" or str(node.get_path()).find("/Output") != -1:
		var output_rtl := _find_first_rich_text_label(node)
		if output_rtl != null:
			return output_rtl
	for i in range(node.get_child_count()):
		var result := _find_editor_log_rtl(node.get_child(i))
		if result != null:
			return result
	return null


func _find_first_rich_text_label(node: Node) -> RichTextLabel:
	for i in range(node.get_child_count()):
		var child := node.get_child(i)
		if child is RichTextLabel:
			return child as RichTextLabel
	for i in range(node.get_child_count()):
		var nested := _find_first_rich_text_label(node.get_child(i))
		if nested != null:
			return nested
	return null


func _parse_editor_log_error_line(line: String, severity: String) -> Dictionary:
	var entry: Dictionary = {
		"message": line,
		"severity": severity,
		"file": "",
		"line": -1
	}
	var res_idx := line.find("res://")
	if res_idx >= 0:
		var rest := line.substr(res_idx)
		var colon_idx := rest.rfind(":")
		if colon_idx > 0:
			var path_part := rest.substr(0, colon_idx)
			var after_colon := rest.substr(colon_idx + 1)
			var line_num_str := ""
			for ch in after_colon:
				if ch.is_valid_int() or (line_num_str.is_empty() and ch == "-"):
					line_num_str += ch
				else:
					break
			if not line_num_str.is_empty():
				entry["file"] = path_part
				entry["line"] = int(line_num_str)
	return entry
