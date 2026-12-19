extends RefCounted

# {"name": "tool_rpc_router_contracts"}

const ToolRpcRouterScript = preload("res://addons/godot_dotnet_mcp/plugin/runtime/mcp_tool_rpc_router.gd")
const ToolRpcRouterContextScript = preload("res://addons/godot_dotnet_mcp/plugin/runtime/mcp_tool_rpc_router_context.gd")
const ToolActivityRegistryScript = preload("res://addons/godot_dotnet_mcp/plugin/runtime/mcp_tool_activity_registry.gd")
const MCPDebugBuffer = preload("res://addons/godot_dotnet_mcp/tools/mcp_debug_buffer.gd")

const JSON_SCHEMA_2020_12_URI := "https://json-schema.org/draft/2020-12/schema"
const EXPECTED_RETIRED_TOOL_CALL_TASK_CAP := 32


class FakeToolLoader:
	extends RefCounted

	var activity_registry = null

	func get_exposed_tool_definitions() -> Array:
		return [{
			"name": "system_project_state",
			"description": "Inspect project state",
			"category": "system",
			"domain_key": "system",
			"load_state": "ready",
			"source": "builtin",
			"enabled": true,
			"inputSchema": {
				"type": "object",
				"properties": {}
			}
		}, {
			"name": "system_project_lifecycle",
			"description": "Start or stop a project runtime session",
			"category": "system",
			"domain_key": "system",
			"load_state": "ready",
			"source": "builtin",
			"enabled": true,
			"inputSchema": {
				"type": "object",
				"properties": {
					"action": {"type": "string", "enum": ["start", "stop"]}
				}
			},
			"outputSchema": {
				"type": "object",
				"properties": {
					"success": {"type": "boolean"},
					"data": {"type": "object"}
				}
			}
		}]

	func get_tool_definitions() -> Array:
		var definitions := get_exposed_tool_definitions()
		definitions.append({
			"name": "system_help",
			"description": "Removed help tool",
			"category": "system",
			"domain_key": "system",
			"load_state": "ready",
			"source": "builtin",
			"enabled": true,
			"inputSchema": {"type": "object", "properties": {}}
		})
		definitions.append({
			"name": "system_tool_catalog",
			"description": "Removed public tool catalog",
			"category": "system",
			"domain_key": "system",
			"load_state": "ready",
			"source": "builtin",
			"enabled": true,
			"inputSchema": {
				"type": "object",
				"properties": {
					"query": {"type": "string"}
				}
			}
		})
		definitions.append({
			"name": "system_tool_activity",
			"description": "Removed public activity tool",
			"category": "system",
			"domain_key": "system",
			"load_state": "ready",
			"source": "builtin",
			"enabled": true,
			"inputSchema": {
				"type": "object",
				"properties": {
					"action": {"type": "string", "enum": ["status", "recent", "get"]}
				}
			}
		})
		definitions.append({
			"name": "system_plugin_reload",
			"description": "Removed public plugin reload tool",
			"category": "system",
			"domain_key": "system",
			"load_state": "ready",
			"source": "builtin",
			"enabled": true,
			"inputSchema": {
				"type": "object",
				"properties": {
					"action": {"type": "string", "enum": ["get_freshness", "full_reload_plugin"]}
				}
			}
		})
		definitions.append({
			"name": "system_plugin_update",
			"description": "Removed public plugin update tool",
			"category": "system",
			"domain_key": "system",
			"load_state": "ready",
			"source": "builtin",
			"enabled": true,
			"inputSchema": {
				"type": "object",
				"properties": {
					"action": {"type": "string", "enum": ["get_current", "get_status", "set_source", "discover_refs", "start_sync"]}
				}
			}
		})
		definitions.append({
			"name": "system_scene_validate",
			"description": "Removed public scene validation tool",
			"category": "system",
			"domain_key": "system",
			"load_state": "ready",
			"source": "builtin",
			"enabled": true,
			"inputSchema": {
				"type": "object",
				"properties": {
					"scene": {"type": "string"}
				}
			}
		})
		definitions.append({
			"name": "system_scene_analyze",
			"description": "Removed public scene analysis tool",
			"category": "system",
			"domain_key": "system",
			"load_state": "ready",
			"source": "builtin",
			"enabled": true,
			"inputSchema": {
				"type": "object",
				"properties": {
					"scene": {"type": "string"}
				}
			}
		})
		return definitions

	func get_domain_states() -> Array:
		return [{
			"category": "system",
			"status": "ready"
		}]

	func is_public_removed_tool(tool_name: String) -> bool:
		return [
			"system_help",
			"system_plugin_reload",
			"system_plugin_update",
			"system_scene_analyze",
			"system_scene_validate",
			"system_tool_catalog",
			"system_tool_activity",
			"resource_manage"
		].has(tool_name)

	func build_removed_public_tool_result(tool_name: String, arguments: Dictionary = {}) -> Dictionary:
		if tool_name == "system_plugin_reload":
			return _removed_plugin_maintenance_tool(
				tool_name,
				{"action": "reload"} if str(arguments.get("action", "")) == "full_reload_plugin" else {"action": "status"}
			)
		if tool_name == "system_plugin_update":
			return _removed_plugin_maintenance_tool(
				tool_name,
				_plugin_update_replacement_arguments(str(arguments.get("action", "")), arguments)
			)
		if tool_name == "resource_manage":
			return _removed_resource_manage_tool(arguments)
		return {}

	func _removed_resource_manage_tool(arguments: Dictionary) -> Dictionary:
		var action := str(arguments.get("action", ""))
		var replacement_tool := "resource_file_ops"
		var replacement_arguments := arguments.duplicate(true)
		match action:
			"create":
				replacement_tool = "resource_create"
				replacement_arguments = {
					"type": arguments.get("type", ""),
					"path": arguments.get("path", "")
				}
			"delete", "reload":
				replacement_arguments = {
					"action": action,
					"source": arguments.get("path", arguments.get("source", ""))
				}
			"list", "search", "get_info", "get_dependencies":
				replacement_tool = "resource_query"
		replacement_arguments.erase("_mcp_context")
		return {
			"success": false,
			"error": "resource_manage has been removed from the public tool surface. Use canonical resource tools instead.",
			"data": {
				"error_type": "removed_public_tool",
				"removed_tool": "resource_manage",
				"replacement_tools": [{
					"name": replacement_tool,
					"arguments": replacement_arguments
				}],
				"replacement_methods": ["tools/call", "resources/read", "resources/list"],
				"replacement_resources": ["godot-dotnet-mcp://guides/capabilities", "godot-dotnet-mcp://tools/catalog/visible"]
			}
		}

	func _removed_plugin_maintenance_tool(tool_name: String, replacement_arguments: Dictionary) -> Dictionary:
		return {
			"success": false,
			"error": "%s has been removed from the public tool surface. Call system_plugin_maintenance instead." % tool_name,
			"data": {
				"error_type": "removed_public_tool",
				"removed_tool": tool_name,
				"replacement_tools": [{
					"name": "system_plugin_maintenance",
					"arguments": replacement_arguments
				}],
				"replacement_methods": ["tools/call", "resources/read", "resources/list"],
				"replacement_resources": ["godot-dotnet-mcp://guides/capabilities", "godot-dotnet-mcp://tools/catalog/visible"]
			}
		}

	func _plugin_update_replacement_arguments(action: String, arguments: Dictionary) -> Dictionary:
		match action:
			"get_current":
				return {"action": "status"}
			"get_status":
				return {"action": "update_status"}
			"discover_refs":
				return {
					"action": "refresh_update_refs",
					"force_refresh": arguments.get("force_refresh", true)
				}
			"set_source":
				return {
					"action": "set_update_source",
					"source": arguments.get("source", arguments.get("update_source", "")),
					"custom_branch": arguments.get("custom_branch", arguments.get("branch", "")),
					"release_tag": arguments.get("release_tag", arguments.get("tag", ""))
				}
			"start_sync":
				return {"action": "start_update"}
			_:
				return {"action": "status"}

	func get_all_tools_by_category() -> Dictionary:
		return {
			"system": [{
				"name": "project_state",
				"full_name": "system_project_state",
				"category": "system",
				"enabled": true,
				"inputSchema": {"type": "object", "properties": {}}
			}, {
				"name": "project_lifecycle",
				"full_name": "system_project_lifecycle",
				"category": "system",
				"enabled": true,
				"inputSchema": {"type": "object", "properties": {"action": {"type": "string", "enum": ["start", "stop"]}}}
			}, {
				"name": "help",
				"full_name": "system_help",
				"category": "system",
				"enabled": true,
				"inputSchema": {"type": "object", "properties": {}}
			}, {
				"name": "tool_catalog",
				"full_name": "system_tool_catalog",
				"category": "system",
				"enabled": true,
				"inputSchema": {"type": "object", "properties": {"query": {"type": "string"}}}
			}, {
				"name": "tool_activity",
				"full_name": "system_tool_activity",
				"category": "system",
				"enabled": true,
				"inputSchema": {"type": "object", "properties": {"action": {"type": "string", "enum": ["status", "recent", "get"]}}}
			}, {
				"name": "scene_validate",
				"full_name": "system_scene_validate",
				"category": "system",
				"enabled": true,
				"inputSchema": {"type": "object", "properties": {"scene": {"type": "string"}}}
			}, {
				"name": "scene_analyze",
				"full_name": "system_scene_analyze",
				"category": "system",
				"enabled": true,
				"inputSchema": {"type": "object", "properties": {"scene": {"type": "string"}}}
			}],
			"project": [{
				"name": "info",
				"full_name": "project_info",
				"category": "project",
				"enabled": true,
				"inputSchema": {"type": "object", "properties": {}}
			}],
			"filesystem": [{
				"name": "directory",
				"full_name": "filesystem_directory",
				"category": "filesystem",
				"enabled": true,
				"inputSchema": {"type": "object", "properties": {}}
			}]
		}

	func execute_tool_async(category: String, tool_name: String, arguments: Dictionary) -> Dictionary:
		if category == "system" and tool_name == "tool_catalog":
			return {
				"success": false,
				"error": "system_tool_catalog has been removed from the public tool surface. Read the catalog resources instead.",
				"data": {
					"error_type": "removed_public_tool",
					"removed_tool": "system_tool_catalog",
					"replacement_methods": ["resources/read", "resources/list"],
					"replacement_resources": ["godot-dotnet-mcp://tools/catalog/visible", "godot-dotnet-mcp://tools/catalog/exposed"]
				}
			}
		if category == "system" and tool_name == "tool_activity":
			return {
				"success": false,
				"error": "system_tool_activity has been removed from the public tool surface. Read the activity resources instead.",
				"data": {
					"error_type": "removed_public_tool",
					"removed_tool": "system_tool_activity",
					"replacement_methods": ["resources/read", "resources/list", "resources/templates/list"],
					"replacement_resources": ["godot-dotnet-mcp://activity/status"]
				}
			}
		if category == "system" and (tool_name == "scene_validate" or tool_name == "scene_analyze"):
			var removed_tool := "system_scene_validate" if tool_name == "scene_validate" else "system_scene_analyze"
			var replacement_action := "validate" if tool_name == "scene_validate" else "analyze"
			return {
				"success": false,
				"error": "%s has been removed from the public tool surface. Call system_scene_inspect with action=%s instead." % [removed_tool, replacement_action],
				"data": {
					"error_type": "removed_public_tool",
					"removed_tool": removed_tool,
					"replacement_tools": [{
						"name": "system_scene_inspect",
						"arguments": {"action": replacement_action, "scene": str(arguments.get("scene", ""))}
					}],
					"replacement_methods": ["tools/call", "resources/read", "resources/templates/list"],
					"replacement_resources": ["godot-dotnet-mcp://scene/{path}", "godot-dotnet-mcp://guides/capabilities"]
				}
			}
		var execution_args := arguments.duplicate(true)
		var agent_context := {}
		if execution_args.get("_mcp_context", null) is Dictionary:
			agent_context = (execution_args.get("_mcp_context", {}) as Dictionary).duplicate(true)
		execution_args.erase("_mcp_context")
		var record := {}
		if activity_registry != null:
			record = activity_registry.begin_call("%s_%s" % [category, tool_name], category, tool_name, execution_args, agent_context, {})
		var result := {
			"success": true,
			"data": {
				"category": category,
				"tool": tool_name,
				"arguments": execution_args
			},
			"message": "ok"
		}
		if activity_registry != null and not record.is_empty():
			var finished: Dictionary = activity_registry.finish_call(str(record.get("call_id", "")), true)
			result["activity"] = activity_registry.summarize_record(finished)
		if category == "system" and tool_name == "help":
			result = {
				"success": false,
				"error": "system_help has been removed from the public MCP tool surface.",
				"data": {
					"error_type": "removed_public_tool",
					"removed_tool": "system_help",
					"replacement_resources": ["godot-dotnet-mcp://guides/index"]
				}
			}
		return result


class FailingToolLoader:
	extends FakeToolLoader

	func execute_tool_async(category: String, tool_name: String, arguments: Dictionary) -> Dictionary:
		return {
			"success": false,
			"error": "contract failure",
			"data": {
				"category": category,
				"tool": tool_name,
				"arguments_seen": arguments
			}
		}


class SlowToolLoader:
	extends FakeToolLoader

	var completed := false

	func execute_tool_async(_category: String, _tool_name: String, _arguments: Dictionary) -> Dictionary:
		var started_msec := Time.get_ticks_msec()
		while Time.get_ticks_msec() - started_msec < 250:
			await Engine.get_main_loop().process_frame
		completed = true
		return {"success": true, "data": {"completed": true}}


class LateSynchronousLoader:
	extends FakeToolLoader

	func execute_tool_async(_category: String, _tool_name: String, _arguments: Dictionary) -> Dictionary:
		# Simulate an indivisible editor operation that finishes after the deadline.
		OS.delay_msec(120)
		return {"success": true}


class PlainActivityToolLoader:
	extends FakeToolLoader

	func execute_tool_async(category: String, tool_name: String, arguments: Dictionary) -> Dictionary:
		return {
			"success": true,
			"activity": {
				"user_supplied": true
			},
			"category": category,
			"tool": tool_name,
			"arguments": arguments
		}


class NonDictionaryEditorToolLoader:
	extends RefCounted

	func get_tool_definitions() -> Array:
		return [{
			"name": "system_editor_state",
			"description": "Inspect editor state",
			"category": "system",
			"domain_key": "system",
			"load_state": "ready",
			"source": "builtin",
			"enabled": true,
			"inputSchema": {"type": "object", "properties": {}}
		}]

	func get_exposed_tool_definitions() -> Array:
		return get_tool_definitions()

	func get_domain_states() -> Array:
		return [{"category": "system", "status": "ready"}]

	func is_public_removed_tool(_tool_name: String) -> bool:
		return false

	func execute_tool_async(_category: String, _tool_name: String, _arguments: Dictionary):
		return "non-dictionary-editor-result"


class FailingEditorToolLoader:
	extends NonDictionaryEditorToolLoader

	func execute_tool_async(category: String, tool_name: String, arguments: Dictionary) -> Dictionary:
		return {
			"success": false,
			"error": "editor automation contract failure",
			"data": {
				"category": category,
				"tool": tool_name,
				"arguments_seen": arguments
			}
		}


class FakeCallbacks:
	extends RefCounted

	var loader = FakeToolLoader.new()
	var activity_registry = ToolActivityRegistryScript.new()
	var last_log: Dictionary = {}
	var disabled_tools: Dictionary = {}
	var ensure_called_count := 0

	func _init() -> void:
		loader.activity_registry = activity_registry

	func get_tool_loader():
		return loader

	func ensure_initialized() -> void:
		ensure_called_count += 1

	func is_tool_enabled(tool_name: String) -> bool:
		if disabled_tools.has(tool_name):
			return false
		return (
			tool_name == "system_project_state"
			or tool_name == "system_project_lifecycle"
			or tool_name == "system_editor_state"
			or tool_name == "system_editor_control"
			or tool_name == "system_editor_evidence"
			or tool_name == "system_inspector"
			or tool_name == "system_settings_dialog"
			or tool_name == "system_help"
			or tool_name == "system_plugin_reload"
			or tool_name == "system_plugin_update"
			or tool_name == "system_tool_catalog"
			or tool_name == "system_tool_activity"
			or tool_name == "system_scene_validate"
			or tool_name == "system_scene_analyze"
			or tool_name == "resource_manage"
		)

	func is_tool_exposed(tool_name: String) -> bool:
		return is_tool_enabled(tool_name) and (
			tool_name == "system_project_state"
			or tool_name == "system_project_lifecycle"
			or tool_name == "system_editor_state"
			or tool_name == "system_editor_control"
			or tool_name == "system_editor_evidence"
			or tool_name == "system_inspector"
			or tool_name == "system_settings_dialog"
			or tool_name == "system_help"
			or tool_name == "system_plugin_reload"
			or tool_name == "system_plugin_update"
			or tool_name == "system_tool_catalog"
			or tool_name == "system_tool_activity"
			or tool_name == "system_scene_validate"
			or tool_name == "system_scene_analyze"
			or tool_name == "resource_manage"
		)

	func log(message: String, level: String) -> void:
		last_log = {
			"message": message,
			"level": level
		}

	func sanitize_for_json(value):
		return value


func run_case(_tree: SceneTree) -> Dictionary:
	var router = ToolRpcRouterScript.new()
	var callbacks = FakeCallbacks.new()
	var context = ToolRpcRouterContextScript.new()
	context.get_tool_loader = Callable(callbacks, "get_tool_loader")
	context.is_tool_enabled = Callable(callbacks, "is_tool_enabled")
	context.is_tool_exposed = Callable(callbacks, "is_tool_exposed")
	context.log = Callable(callbacks, "log")
	context.sanitize_for_json = Callable(callbacks, "sanitize_for_json")
	context.ensure_initialized = Callable(callbacks, "ensure_initialized")
	context.tool_activity_registry = callbacks.activity_registry
	router.configure(context)

	var tools_list: Dictionary = router.build_tools_list_result()
	if callbacks.ensure_called_count <= 0:
		return _failure("Tool RPC router tools/list should initialize the lazy tool runtime before reading tools.")
	var tools = tools_list.get("tools", [])
	if not (tools is Array) or (tools as Array).is_empty():
		return _failure("Tool RPC router did not surface exposed tool definitions.")
	for presentation_key in ["presentationVersion", "toolTree", "toolGroups"]:
		if tools_list.has(presentation_key):
			return _failure("Tool RPC router tools/list should not expose presentation key %s." % presentation_key)
	for removed_tool_name in ["system_help", "system_plugin_reload", "system_plugin_update", "system_editor_log", "system_tool_catalog", "system_tool_activity", "system_scene_validate", "system_scene_analyze", "resource_manage", "debug_log"]:
		if _contains_tool_name_recursive(tools_list, removed_tool_name):
			return _failure("Tool RPC router tools/list should not expose removed tool %s." % removed_tool_name)
	for tool_entry in tools:
		if not (tool_entry is Dictionary):
			continue
		var tool_dict := tool_entry as Dictionary
		if (tool_entry as Dictionary).has("groupPath") or (tool_entry as Dictionary).has("treeChildren"):
			return _failure("Tool RPC router tools/list should not expose presentation metadata on flat tool entries.")
		for internal_key in ["category", "domainKey", "loadState", "source", "enabled"]:
			if (tool_entry as Dictionary).has(internal_key):
				return _failure("Tool RPC router tools/list should not expose internal metadata key: %s" % internal_key)
		if not (tool_dict.get("annotations", {}) is Dictionary):
			return _failure("Tool RPC router tools/list should include MCP tool annotations.")
		if str(tool_dict.get("name", "")) == "system_project_state":
			var annotations := tool_dict.get("annotations", {}) as Dictionary
			if bool(annotations.get("readOnlyHint", false)) != true:
				return _failure("Tool RPC router should preserve read-only annotations on tools/list entries.")
			if bool(annotations.get("destructiveHint", true)) != false:
				return _failure("Tool RPC router should preserve non-destructive annotations on tools/list entries.")
			if bool(annotations.get("openWorldHint", true)) != false:
				return _failure("Tool RPC router should explicitly preserve closed-world annotations on local tools/list entries.")
		if not _has_json_schema_2020_12(tool_entry, "inputSchema"):
			return _failure("Tool RPC router tools/list should advertise JSON Schema 2020-12 on inputSchema.")
		if not _has_json_schema_2020_12(tool_entry, "outputSchema"):
			return _failure("Tool RPC router tools/list should advertise JSON Schema 2020-12 on outputSchema.")
		if str((tool_entry as Dictionary).get("name", "")) == "system_project_stop":
			return _failure("Tool RPC router should omit removed project lifecycle entries from tools/list.")
		if str((tool_entry as Dictionary).get("name", "")) == "system_project_run":
			return _failure("Tool RPC router should not expose removed system_project_run.")
		if str((tool_entry as Dictionary).get("name", "")) == "system_help":
			return _failure("Tool RPC router should omit removed system_help from tools/list.")

	var success_result: Dictionary = await router.build_tool_call_result_async({
		"name": "system_project_state",
		"arguments": {
			"scope": "full",
			"_mcp_context": {
				"agent_id": "router-contract-agent",
				"purpose": "verify context stripping",
				"notes": "This note should stay in activity only."
			}
		}
	})
	if bool(success_result.get("isError", true)):
		return _failure("Tool RPC router should return isError=false for a successful tool execution.")
	var content = success_result.get("content", [])
	if not (content is Array) or (content as Array).is_empty():
		return _failure("Tool RPC router did not include text content for a successful tool execution.")
	var text_payload := str(((content as Array)[0] as Dictionary).get("text", ""))
	var parsed = JSON.parse_string(text_payload)
	if not (parsed is Dictionary):
		return _failure("Tool RPC router did not serialize the tool result as a JSON object.")
	var parsed_dict: Dictionary = parsed
	if not bool(parsed_dict.get("success", false)):
		return _failure("Tool RPC router did not preserve the success flag in the serialized payload.")
	var parsed_data = parsed_dict.get("data", {})
	if not (parsed_data is Dictionary) or str((parsed_data as Dictionary).get("tool", "")) != "project_state":
		return _failure("Tool RPC router did not preserve the resolved tool name in the serialized payload.")
	var success_structured = success_result.get("structuredContent", {})
	if not (success_structured is Dictionary):
		return _failure("Tool RPC router should expose structuredContent when tools/list advertises an outputSchema.")
	if JSON.stringify((success_structured as Dictionary).get("data", {})) != JSON.stringify(parsed_data):
		return _failure("Tool RPC router structuredContent should mirror text JSON for advertised output schemas.")
	var executed_arguments = (parsed_data as Dictionary).get("arguments", {})
	if not (executed_arguments is Dictionary) or (executed_arguments as Dictionary).has("_mcp_context"):
		return _failure("Tool RPC router should strip _mcp_context before executing the concrete tool.")
	var activity = parsed_dict.get("activity", {})
	if not (activity is Dictionary) or str((activity as Dictionary).get("call_id", "")).is_empty():
		return _failure("Tool RPC router should attach an activity summary to normal tool responses.")
	var activity_status: Dictionary = callbacks.activity_registry.get_status()
	var recent = activity_status.get("recent", [])
	if not (recent is Array) or (recent as Array).is_empty():
		return _failure("Tool activity registry should retain recent completed tool calls.")
	var recent_context = (((recent as Array)[0] as Dictionary).get("agent_context", {}) as Dictionary)
	if str(recent_context.get("agent_id", "")) != "router-contract-agent":
		return _failure("Tool activity registry should retain sanitized self-reported agent context.")

	var lifecycle_result: Dictionary = await router.build_tool_call_result_async({
		"name": "system_project_lifecycle",
		"arguments": {"action": "stop"}
	})
	if bool(lifecycle_result.get("isError", true)):
		return _failure("Tool RPC router should allow system_project_lifecycle(action=stop) through tools/call.")
	var lifecycle_payload = JSON.parse_string(str(((lifecycle_result.get("content", []) as Array)[0] as Dictionary).get("text", "")))
	if not (lifecycle_payload is Dictionary):
		return _failure("Tool RPC router should serialize lifecycle calls.")
	var lifecycle_data = (lifecycle_payload as Dictionary).get("data", {})
	if not (lifecycle_data is Dictionary) or str((lifecycle_data as Dictionary).get("tool", "")) != "project_lifecycle":
		return _failure("Tool RPC router should resolve system_project_lifecycle to the project_lifecycle implementation.")
	var lifecycle_structured = lifecycle_result.get("structuredContent", {})
	if not (lifecycle_structured is Dictionary):
		return _failure("Tool RPC router should expose structuredContent when tools/list advertises an outputSchema.")
	if JSON.stringify((lifecycle_structured as Dictionary).get("data", {})) != JSON.stringify(lifecycle_data):
		return _failure("Tool RPC router structuredContent should mirror text JSON for advertised output schemas.")

	for removed_tool_name in ["system_project_run", "system_project_stop"]:
		var removed_result: Dictionary = await router.build_tool_call_result_async({
			"name": removed_tool_name,
			"arguments": {}
		})
		if not bool(removed_result.get("isError", false)):
			return _failure("Tool RPC router should reject removed project lifecycle entry '%s'." % removed_tool_name)

	var removed_help_result: Dictionary = await router.build_tool_call_result_async({
		"name": "system_help",
		"arguments": {}
	})
	if not bool(removed_help_result.get("isError", false)):
		return _failure("Tool RPC router should return an error result for removed system_help legacy calls.")
	var removed_help_payload := _tool_result_payload(removed_help_result)
	var removed_help_data = removed_help_payload.get("data", {})
	if not (removed_help_data is Dictionary) or not (((removed_help_data as Dictionary).get("replacement_resources", []) as Array).has("godot-dotnet-mcp://guides/index")):
		return _failure("Tool RPC router should preserve system_help replacement resource URIs.")

	var removed_resource_manage_result: Dictionary = await router.build_tool_call_result_async({
		"name": "resource_manage",
		"arguments": {"action": "create", "type": "Resource", "path": "res://Tmp/removed_resource_manage.tres"}
	})
	if not bool(removed_resource_manage_result.get("isError", false)):
		return _failure("Tool RPC router should reject removed resource_manage legacy calls.")
	var removed_resource_manage_payload := _tool_result_payload(removed_resource_manage_result)
	if bool(removed_resource_manage_payload.get("success", true)):
		return _failure("Tool RPC router removed resource_manage should return a failing payload.")
	if str(removed_resource_manage_payload.get("error", "")).find("resource_manage") == -1:
		return _failure("Tool RPC router removed resource_manage error should include the legacy tool name.")
	if not _is_removed_resource_manage_tool(removed_resource_manage_payload, "resource_create"):
		return _failure("Tool RPC router removed resource_manage should expose removed_public_tool guidance and resource_create replacement.")
	for resource_file_action in ["delete", "reload"]:
		var removed_resource_file_result: Dictionary = await router.build_tool_call_result_async({
			"name": "resource_manage",
			"arguments": {"action": resource_file_action, "path": "res://Tmp/removed_resource_manage.tres"}
		})
		if not bool(removed_resource_file_result.get("isError", false)):
			return _failure("Tool RPC router should reject removed resource_manage %s legacy calls." % resource_file_action)
		var removed_resource_file_payload := _tool_result_payload(removed_resource_file_result)
		if not _is_removed_resource_manage_tool(removed_resource_file_payload, "resource_file_ops"):
			return _failure("Tool RPC router removed resource_manage %s should point to resource_file_ops." % resource_file_action)
		var removed_resource_file_arguments := _first_replacement_arguments(removed_resource_file_payload.get("data", {}))
		if str(removed_resource_file_arguments.get("action", "")) != resource_file_action:
			return _failure("Tool RPC router removed resource_manage %s should preserve replacement action." % resource_file_action)
		if str(removed_resource_file_arguments.get("source", "")) != "res://Tmp/removed_resource_manage.tres":
			return _failure("Tool RPC router removed resource_manage %s should map path to resource_file_ops source." % resource_file_action)
		if removed_resource_file_arguments.has("path"):
			return _failure("Tool RPC router removed resource_manage %s should not emit schema-invalid path argument." % resource_file_action)

	var removed_debug_log_result: Dictionary = await router.build_tool_call_result_async({
		"name": "debug_log",
		"arguments": {"action": "print", "message": "removed debug_log"}
	})
	if not bool(removed_debug_log_result.get("isError", false)):
		return _failure("Tool RPC router should reject removed debug_log legacy calls.")
	var removed_debug_log_payload := _tool_result_payload(removed_debug_log_result)
	if bool(removed_debug_log_payload.get("success", true)):
		return _failure("Tool RPC router removed debug_log should return a failing payload.")
	if str(removed_debug_log_payload.get("error", "")).find("debug_log") == -1:
		return _failure("Tool RPC router removed debug_log error should include the legacy tool name.")

	var removed_catalog_result: Dictionary = await router.build_tool_call_result_async({
		"name": "system_tool_catalog",
		"arguments": {"query": "runtime"}
	})
	if not bool(removed_catalog_result.get("isError", false)):
		return _failure("Tool RPC router should return isError=true for removed system_tool_catalog.")
	var removed_catalog_payload := _tool_result_payload(removed_catalog_result)
	if bool(removed_catalog_payload.get("success", true)):
		return _failure("Tool RPC router removed system_tool_catalog should expose a failing payload.")
	var removed_catalog_data = removed_catalog_payload.get("data", {})
	if not (removed_catalog_data is Dictionary) or str((removed_catalog_data as Dictionary).get("error_type", "")) != "removed_public_tool":
		return _failure("Tool RPC router removed system_tool_catalog should expose removed_public_tool guidance.")
	if not (((removed_catalog_data as Dictionary).get("replacement_resources", []) as Array).has("godot-dotnet-mcp://tools/catalog/visible")):
		return _failure("Tool RPC router removed system_tool_catalog should point to catalog resources.")

	var removed_activity_result: Dictionary = await router.build_tool_call_result_async({
		"name": "system_tool_activity",
		"arguments": {"action": "status"}
	})
	if not bool(removed_activity_result.get("isError", false)):
		return _failure("Tool RPC router should return isError=true for removed system_tool_activity.")
	var removed_activity_payload := _tool_result_payload(removed_activity_result)
	if bool(removed_activity_payload.get("success", true)):
		return _failure("Tool RPC router removed system_tool_activity should expose a failing payload.")
	var removed_activity_data = removed_activity_payload.get("data", {})
	if not (removed_activity_data is Dictionary) or str((removed_activity_data as Dictionary).get("error_type", "")) != "removed_public_tool":
		return _failure("Tool RPC router removed system_tool_activity should expose removed_public_tool guidance.")
	if not (((removed_activity_data as Dictionary).get("replacement_resources", []) as Array).has("godot-dotnet-mcp://activity/status")):
		return _failure("Tool RPC router removed system_tool_activity should point to activity/status.")
	for removed_plugin_case in [
		{"tool": "system_plugin_reload", "arguments": {"action": "full_reload_plugin"}, "replacement_action": "reload"},
		{"tool": "system_plugin_update", "arguments": {"action": "get_current"}, "replacement_action": "status"},
		{"tool": "system_plugin_update", "arguments": {"action": "start_sync"}, "replacement_action": "start_update"},
		{"tool": "system_plugin_update", "arguments": {"action": "discover_refs", "force_refresh": false}, "replacement_action": "refresh_update_refs"}
	]:
		var removed_plugin_result: Dictionary = await router.build_tool_call_result_async({
			"name": str(removed_plugin_case.get("tool", "")),
			"arguments": removed_plugin_case.get("arguments", {})
		})
		if not bool(removed_plugin_result.get("isError", false)):
			return _failure("Tool RPC router should return isError=true for removed %s." % str(removed_plugin_case.get("tool", "")))
		var removed_plugin_payload := _tool_result_payload(removed_plugin_result)
		if not _is_removed_plugin_maintenance_tool(removed_plugin_payload, str(removed_plugin_case.get("tool", "")), str(removed_plugin_case.get("replacement_action", ""))):
			return _failure("Tool RPC router removed %s should point to system_plugin_maintenance." % str(removed_plugin_case.get("tool", "")))
		if str(removed_plugin_case.get("replacement_action", "")) == "refresh_update_refs":
			var removed_plugin_data = removed_plugin_payload.get("data", {})
			var replacement_args := _first_replacement_arguments(removed_plugin_data)
			if bool(replacement_args.get("force_refresh", true)):
				return _failure("Tool RPC router removed system_plugin_update discover_refs should preserve force_refresh=false.")
	for removed_scene_case in [
		{"tool": "system_scene_validate", "action": "validate"},
		{"tool": "system_scene_analyze", "action": "analyze"}
	]:
		var removed_scene_result: Dictionary = await router.build_tool_call_result_async({
			"name": str(removed_scene_case.get("tool", "")),
			"arguments": {"scene": "res://Main.tscn"}
		})
		if not bool(removed_scene_result.get("isError", false)):
			return _failure("Tool RPC router should return isError=true for removed %s." % str(removed_scene_case.get("tool", "")))
		var removed_scene_payload := _tool_result_payload(removed_scene_result)
		if not _is_removed_scene_tool(removed_scene_payload, str(removed_scene_case.get("tool", "")), str(removed_scene_case.get("action", ""))):
			return _failure("Tool RPC router removed %s should point to system_scene_inspect." % str(removed_scene_case.get("tool", "")))

	callbacks.disabled_tools["system_project_lifecycle"] = true
	var disabled_lifecycle_result: Dictionary = await router.build_tool_call_result_async({
		"name": "system_project_lifecycle",
		"arguments": {}
	})
	if not bool(disabled_lifecycle_result.get("isError", false)):
		return _failure("Tool RPC router should reject system_project_lifecycle when disabled.")
	callbacks.disabled_tools.clear()

	var error_result: Dictionary = await router.build_tool_call_result_async({})
	if not bool(error_result.get("isError", false)):
		return _failure("Tool RPC router should return isError=true when the tool name is missing.")
	var invalid_arguments_result: Dictionary = await router.build_tool_call_result_async({
		"name": "system_project_state",
		"arguments": []
	})
	if not bool(invalid_arguments_result.get("isError", false)):
		return _failure("Tool RPC router should return isError=true when arguments are not an object.")
	var invalid_arguments_content = invalid_arguments_result.get("content", [])
	if not (invalid_arguments_content is Array) or (invalid_arguments_content as Array).is_empty():
		return _failure("Tool RPC router non-object arguments error should include text content.")
	if str(((invalid_arguments_content as Array)[0] as Dictionary).get("text", "")).find("Tool arguments must be an object") == -1:
		return _failure("Tool RPC router non-object arguments error should preserve the validation message.")

	MCPDebugBuffer.clear()
	var failing_callbacks = FakeCallbacks.new()
	failing_callbacks.loader = FailingToolLoader.new()
	var failing_context = ToolRpcRouterContextScript.new()
	failing_context.get_tool_loader = Callable(failing_callbacks, "get_tool_loader")
	failing_context.is_tool_enabled = Callable(failing_callbacks, "is_tool_enabled")
	failing_context.is_tool_exposed = Callable(failing_callbacks, "is_tool_exposed")
	failing_context.log = Callable(failing_callbacks, "log")
	failing_context.sanitize_for_json = Callable(failing_callbacks, "sanitize_for_json")
	failing_context.tool_activity_registry = failing_callbacks.activity_registry
	var failing_router = ToolRpcRouterScript.new()
	failing_router.configure(failing_context)
	var failing_result: Dictionary = await failing_router.build_tool_call_result_async({
		"name": "system_project_state",
		"arguments": {
			"scope": "full",
			"_mcp_context": {
				"agent_id": "debug-leak-agent",
				"notes": "do not log this note"
			}
		}
	})
	if not bool(failing_result.get("isError", false)):
		return _failure("Tool RPC router should mark failing tool execution as an error.")
	var failing_payload := _tool_result_payload(failing_result)
	if bool(failing_payload.get("success", true)):
		return _failure("Tool RPC router should expose failing tool payloads through text JSON.")
	var debug_events := MCPDebugBuffer.get_recent(1)
	if debug_events.is_empty():
		return _failure("Tool RPC router should record failing tool calls in the debug buffer.")
	var debug_json := JSON.stringify(debug_events[0])
	if debug_json.find("_mcp_context") != -1 or debug_json.find("debug-leak-agent") != -1 or debug_json.find("do not log this note") != -1:
		return _failure("Tool RPC router should remove _mcp_context before recording failed-call arguments.")

	var plain_callbacks = FakeCallbacks.new()
	plain_callbacks.loader = PlainActivityToolLoader.new()
	var plain_context = ToolRpcRouterContextScript.new()
	plain_context.get_tool_loader = Callable(plain_callbacks, "get_tool_loader")
	plain_context.is_tool_enabled = Callable(plain_callbacks, "is_tool_enabled")
	plain_context.is_tool_exposed = Callable(plain_callbacks, "is_tool_exposed")
	plain_context.log = Callable(plain_callbacks, "log")
	plain_context.sanitize_for_json = Callable(plain_callbacks, "sanitize_for_json")
	plain_context.tool_activity_registry = plain_callbacks.activity_registry
	var plain_router = ToolRpcRouterScript.new()
	plain_router.configure(plain_context)
	var plain_result: Dictionary = await plain_router.build_tool_call_result_async({
		"name": "system_project_state",
		"arguments": {"scope": "plain"}
	})
	var plain_payload = JSON.parse_string(str(((plain_result.get("content", []) as Array)[0] as Dictionary).get("text", "")))
	if not (plain_payload is Dictionary):
		return _failure("Tool RPC router should serialize plain activity test payload.")
	var plain_structured = plain_result.get("structuredContent", {})
	if not (plain_structured is Dictionary):
		return _failure("Tool RPC router should expose structuredContent for normalized payloads when tools/list advertises an outputSchema.")
	if (plain_payload as Dictionary).has("activity"):
		return _failure("Tool RPC router should reserve top-level activity only for protocol activity summaries.")
	var plain_data = (plain_payload as Dictionary).get("data", {})
	if not (plain_data is Dictionary) or not (((plain_data as Dictionary).get("activity", {}) as Dictionary).get("user_supplied", false)):
		return _failure("Tool RPC router should move non-protocol tool activity fields into data.")
	if JSON.stringify((plain_structured as Dictionary).get("data", {})) != JSON.stringify(plain_data):
		return _failure("Tool RPC router structuredContent should mirror normalized non-protocol activity data.")

	var blocking_callbacks = FakeCallbacks.new()
	var blocking_context = ToolRpcRouterContextScript.new()
	blocking_context.get_tool_loader = Callable(blocking_callbacks, "get_tool_loader")
	blocking_context.is_tool_enabled = Callable(blocking_callbacks, "is_tool_enabled")
	blocking_context.is_tool_exposed = Callable(blocking_callbacks, "is_tool_exposed")
	blocking_context.log = Callable(blocking_callbacks, "log")
	blocking_context.sanitize_for_json = Callable(blocking_callbacks, "sanitize_for_json")
	var blocking_router = ToolRpcRouterScript.new()
	blocking_router.configure(blocking_context)
	var editor_guard: Dictionary = blocking_router.call("_begin_editor_automation_call", "system_editor_control")
	if not bool(editor_guard.get("success", false)) or not bool(editor_guard.get("acquired", false)):
		return _failure("Tool RPC router editor automation guard setup should acquire the first editor slot.")
	var blocked_editor_call: Dictionary = await blocking_router.build_tool_call_result_async({
		"name": "system_editor_state",
		"arguments": {}
	})
	if not bool(blocked_editor_call.get("isError", false)):
		return _failure("Tool RPC router should reject overlapping editor automation calls quickly.")
	var blocked_payload := _tool_result_payload(blocked_editor_call)
	var blocked_data = blocked_payload.get("data", {})
	if not (blocked_data is Dictionary) or str((blocked_data as Dictionary).get("error_type", "")) != "editor_automation_busy":
		return _failure("Tool RPC router overlapping editor automation should use editor_automation_busy.")
	blocking_router.call("_end_editor_automation_call", editor_guard)
	var released_editor_call: Dictionary = await blocking_router.build_tool_call_result_async({
		"name": "system_editor_state",
		"arguments": {}
	})
	if bool(released_editor_call.get("isError", true)):
		return _failure("Tool RPC router should allow editor automation after the guard is released.")

	var non_dictionary_callbacks = FakeCallbacks.new()
	non_dictionary_callbacks.loader = NonDictionaryEditorToolLoader.new()
	var non_dictionary_context = ToolRpcRouterContextScript.new()
	non_dictionary_context.get_tool_loader = Callable(non_dictionary_callbacks, "get_tool_loader")
	non_dictionary_context.is_tool_enabled = Callable(non_dictionary_callbacks, "is_tool_enabled")
	non_dictionary_context.is_tool_exposed = Callable(non_dictionary_callbacks, "is_tool_exposed")
	non_dictionary_context.log = Callable(non_dictionary_callbacks, "log")
	non_dictionary_context.sanitize_for_json = Callable(non_dictionary_callbacks, "sanitize_for_json")
	var non_dictionary_router = ToolRpcRouterScript.new()
	non_dictionary_router.configure(non_dictionary_context)
	var non_dictionary_result: Dictionary = await non_dictionary_router.build_tool_call_result_async({
		"name": "system_editor_state",
		"arguments": {}
	})
	if bool(non_dictionary_result.get("isError", true)):
		return _failure("Tool RPC router should normalize non-dictionary editor tool results.")
	var non_dictionary_released: Dictionary = await non_dictionary_router.build_tool_call_result_async({
		"name": "system_editor_state",
		"arguments": {}
	})
	if bool(non_dictionary_released.get("isError", true)):
		return _failure("Tool RPC router should release editor automation guard after non-dictionary tool results.")

	var failing_editor_callbacks = FakeCallbacks.new()
	failing_editor_callbacks.loader = FailingEditorToolLoader.new()
	var failing_editor_context = ToolRpcRouterContextScript.new()
	failing_editor_context.get_tool_loader = Callable(failing_editor_callbacks, "get_tool_loader")
	failing_editor_context.is_tool_enabled = Callable(failing_editor_callbacks, "is_tool_enabled")
	failing_editor_context.is_tool_exposed = Callable(failing_editor_callbacks, "is_tool_exposed")
	failing_editor_context.log = Callable(failing_editor_callbacks, "log")
	failing_editor_context.sanitize_for_json = Callable(failing_editor_callbacks, "sanitize_for_json")
	var failing_editor_router = ToolRpcRouterScript.new()
	failing_editor_router.configure(failing_editor_context)
	var failing_editor_result: Dictionary = await failing_editor_router.build_tool_call_result_async({
		"name": "system_editor_state",
		"arguments": {}
	})
	if not bool(failing_editor_result.get("isError", false)):
		return _failure("Tool RPC router should expose failing editor tool results as tool errors.")
	var failing_editor_released: Dictionary = await failing_editor_router.build_tool_call_result_async({
		"name": "system_editor_state",
		"arguments": {}
	})
	if not bool(failing_editor_released.get("isError", false)):
		return _failure("Tool RPC router should preserve the failing editor tool error on repeat calls.")
	var failing_editor_payload := _tool_result_payload(failing_editor_released)
	if str(failing_editor_payload.get("error", "")) != "editor automation contract failure":
		return _failure("Tool RPC router should release editor automation guard immediately after failing editor tool results.")

	var slow_callbacks = FakeCallbacks.new()
	slow_callbacks.loader = SlowToolLoader.new()
	var slow_context = ToolRpcRouterContextScript.new()
	slow_context.get_tool_loader = Callable(slow_callbacks, "get_tool_loader")
	slow_context.is_tool_enabled = Callable(slow_callbacks, "is_tool_enabled")
	slow_context.is_tool_exposed = Callable(slow_callbacks, "is_tool_exposed")
	slow_context.log = Callable(slow_callbacks, "log")
	slow_context.sanitize_for_json = Callable(slow_callbacks, "sanitize_for_json")
	slow_context.tool_call_timeout_ms = 100
	slow_context.tool_activity_registry = RefCounted.new()
	var slow_router = ToolRpcRouterScript.new()
	slow_router.configure(slow_context)
	var timed_out_call: Dictionary = await slow_router.build_tool_call_result_async({
		"name": "system_project_state",
		"arguments": {}
	})
	var timeout_payload := _tool_result_payload(timed_out_call)
	var timeout_data = timeout_payload.get("data", {})
	if not bool(timed_out_call.get("isError", false)) or not (timeout_data is Dictionary) or str((timeout_data as Dictionary).get("error_type", "")) != "tool_call_timeout":
		return _failure("Tool RPC router should bound non-editor tool calls with a per-call timeout.")
	if not (slow_router.get("_active_tool_call_tasks") as Dictionary).is_empty():
		return _failure("Tool RPC router should release timed-out background task references immediately.")
	for _index in range(40):
		if slow_callbacks.loader.completed:
			break
		await _tree.process_frame
	if not slow_callbacks.loader.completed:
		return _failure("Tool RPC router timeout test fixture should settle after the timeout response.")
	for _index in range(4):
		await _tree.process_frame
	if not (slow_router.get("_retired_tool_call_tasks") as Dictionary).is_empty():
		return _failure("Tool RPC router should clear retired timeout tasks after their coroutine settles.")
	slow_callbacks.loader.completed = false
	slow_router.set("_editor_automation_stale_timeout_ms", 50)
	var timed_editor: Dictionary = await slow_router.build_tool_call_result_async({"name": "system_editor_state"})
	if not timed_editor.get("isError", false) or _tool_result_payload(timed_editor).get("data", {}).get("error_type") != "tool_call_timeout":
		return _failure("Editor automation should honor the RPC deadline.")
	var other_router = ToolRpcRouterScript.new()
	var replacement_callbacks := FakeCallbacks.new()
	var other_context = ToolRpcRouterContextScript.new()
	other_context.get_tool_loader = Callable(replacement_callbacks, "get_tool_loader")
	other_context.is_tool_enabled = Callable(replacement_callbacks, "is_tool_enabled")
	other_context.is_tool_exposed = Callable(replacement_callbacks, "is_tool_exposed")
	other_context.tool_activity_registry = slow_context.tool_activity_registry
	other_context.tool_call_timeout_ms = 100
	other_router.configure(other_context)
	var overlap: Dictionary = await other_router.build_tool_call_result_async({"name": "system_editor_state"})
	if not overlap.get("isError", false) or _tool_result_payload(overlap).get("data", {}).get("error_type") != "editor_automation_busy":
		return _failure("A timed-out editor task must retain the guard while it is still running.")
	for _index in range(60):
		if slow_callbacks.loader.completed:
			break
		await _tree.process_frame
	if not slow_callbacks.loader.completed or slow_router.get("_active_editor_automation_token") != 0:
		return _failure("A late editor completion should release its own guard.")
	var next_guard: Dictionary = other_router.call("_begin_editor_automation_call", "system_editor_state")
	if not next_guard.get("acquired", false):
		return _failure("A second transport should regain access after the editor task finishes.")
	other_router.call("_end_editor_automation_call", next_guard)
	replacement_callbacks.loader = LateSynchronousLoader.new()
	var late: Dictionary = await other_router.build_tool_call_result_async({"name": "system_editor_state"})
	if not late.get("isError", false) or _tool_result_payload(late).get("data", {}).get("error_type") != "tool_call_timeout":
		return _failure("Completion after the deadline must not return a successful editor result.")
	other_router.dispose()
	slow_router.dispose()
	var expired := ToolRpcRouterScript.ToolCallTask.new()
	var skipped_loader := SlowToolLoader.new()
	expired.deadline = Time.get_ticks_msec() - 1
	expired.start(null, 101, skipped_loader, "system", "editor_control", {})
	await _tree.process_frame
	await _tree.process_frame
	if not expired.completed or skipped_loader.completed:
		return _failure("Expired deferred editor actions must finish without invoking the loader.")

	var prune_router = ToolRpcRouterScript.new()
	var synthetic_retired_tasks := {}
	var synthetic_retired_ticks := {}
	var now := Time.get_ticks_msec()
	for index in range(EXPECTED_RETIRED_TOOL_CALL_TASK_CAP + 3):
		var task_id := index + 1
		synthetic_retired_tasks[task_id] = RefCounted.new()
		synthetic_retired_ticks[task_id] = now + index
	prune_router.set("_retired_tool_call_tasks", synthetic_retired_tasks)
	prune_router.set("_retired_tool_call_task_ticks", synthetic_retired_ticks)
	prune_router.call("_prune_retired_tool_call_tasks")
	var retired_tasks = prune_router.get("_retired_tool_call_tasks") as Dictionary
	if retired_tasks.size() > EXPECTED_RETIRED_TOOL_CALL_TASK_CAP:
		return _failure("Tool RPC router should cap retired timeout task references for permanently hung calls.")
	prune_router.dispose()

	return {
		"name": "tool_rpc_router_contracts",
		"success": true,
		"error": "",
		"details": {
			"tool_count": (tools as Array).size(),
			"serialized_tool": str((parsed_data as Dictionary).get("tool", "")),
			"activity_call_id": str((activity as Dictionary).get("call_id", "")),
			"log_level": str(callbacks.last_log.get("level", ""))
		}
	}


func _failure(message: String) -> Dictionary:
	return {
		"name": "tool_rpc_router_contracts",
		"success": false,
		"error": message
	}


func _has_json_schema_2020_12(tool_entry, key: String) -> bool:
	if not (tool_entry is Dictionary):
		return false
	var schema = (tool_entry as Dictionary).get(key, {})
	return schema is Dictionary and str((schema as Dictionary).get("$schema", "")) == JSON_SCHEMA_2020_12_URI


func _contains_tool_name_recursive(value, tool_name: String) -> bool:
	if value is String:
		return str(value) == tool_name
	if value is Array:
		for item in value:
			if _contains_tool_name_recursive(item, tool_name):
				return true
		return false
	if value is Dictionary:
		var dict := value as Dictionary
		for key in ["name", "fullName", "full_name"]:
			if str(dict.get(key, "")) == tool_name:
				return true
		for nested in dict.values():
			if _contains_tool_name_recursive(nested, tool_name):
				return true
	return false


func _tool_result_payload(result: Dictionary) -> Dictionary:
	var structured = result.get("structuredContent", null)
	if structured is Dictionary:
		return structured as Dictionary
	var content = result.get("content", [])
	if not (content is Array) or (content as Array).is_empty():
		return {}
	var first = (content as Array)[0]
	if not (first is Dictionary):
		return {}
	var parsed = JSON.parse_string(str((first as Dictionary).get("text", "")))
	if parsed is Dictionary:
		return parsed as Dictionary
	return {}


func _is_removed_scene_tool(structured, removed_tool: String, replacement_action: String) -> bool:
	if not (structured is Dictionary) or bool((structured as Dictionary).get("success", true)):
		return false
	var data = (structured as Dictionary).get("data", {})
	if not (data is Dictionary):
		return false
	var data_dict := data as Dictionary
	if str(data_dict.get("error_type", "")) != "removed_public_tool":
		return false
	if str(data_dict.get("removed_tool", "")) != removed_tool:
		return false
	if not ((data_dict.get("replacement_resources", []) as Array).has("godot-dotnet-mcp://scene/{path}")):
		return false
	var replacement_tools = data_dict.get("replacement_tools", [])
	if not (replacement_tools is Array) or (replacement_tools as Array).is_empty():
		return false
	var replacement = (replacement_tools as Array)[0]
	if not (replacement is Dictionary):
		return false
	var replacement_arguments = (replacement as Dictionary).get("arguments", {})
	return str((replacement as Dictionary).get("name", "")) == "system_scene_inspect" and replacement_arguments is Dictionary and str((replacement_arguments as Dictionary).get("action", "")) == replacement_action


func _is_removed_plugin_maintenance_tool(structured, removed_tool: String, replacement_action: String) -> bool:
	if not (structured is Dictionary) or bool((structured as Dictionary).get("success", true)):
		return false
	var data = (structured as Dictionary).get("data", {})
	if not (data is Dictionary):
		return false
	var data_dict := data as Dictionary
	if str(data_dict.get("error_type", "")) != "removed_public_tool":
		return false
	if str(data_dict.get("removed_tool", "")) != removed_tool:
		return false
	var replacement_tools = data_dict.get("replacement_tools", [])
	if not (replacement_tools is Array) or (replacement_tools as Array).is_empty():
		return false
	var replacement = (replacement_tools as Array)[0]
	if not (replacement is Dictionary):
		return false
	var replacement_arguments = (replacement as Dictionary).get("arguments", {})
	return str((replacement as Dictionary).get("name", "")) == "system_plugin_maintenance" and replacement_arguments is Dictionary and str((replacement_arguments as Dictionary).get("action", "")) == replacement_action


func _is_removed_resource_manage_tool(structured, expected_replacement_tool: String) -> bool:
	if not (structured is Dictionary) or bool((structured as Dictionary).get("success", true)):
		return false
	var data = (structured as Dictionary).get("data", {})
	if not (data is Dictionary):
		return false
	var data_dict := data as Dictionary
	if str(data_dict.get("error_type", "")) != "removed_public_tool":
		return false
	if str(data_dict.get("removed_tool", "")) != "resource_manage":
		return false
	if not ((data_dict.get("replacement_methods", []) as Array).has("tools/call")):
		return false
	if not ((data_dict.get("replacement_resources", []) as Array).has("godot-dotnet-mcp://tools/catalog/visible")):
		return false
	var replacement_tools = data_dict.get("replacement_tools", [])
	if not (replacement_tools is Array) or (replacement_tools as Array).is_empty():
		return false
	var replacement = (replacement_tools as Array)[0]
	return replacement is Dictionary and str((replacement as Dictionary).get("name", "")) == expected_replacement_tool


func _first_replacement_arguments(data) -> Dictionary:
	if not (data is Dictionary):
		return {}
	var replacement_tools = (data as Dictionary).get("replacement_tools", [])
	if not (replacement_tools is Array) or (replacement_tools as Array).is_empty():
		return {}
	var replacement = (replacement_tools as Array)[0]
	if not (replacement is Dictionary):
		return {}
	var replacement_arguments = (replacement as Dictionary).get("arguments", {})
	if replacement_arguments is Dictionary:
		return replacement_arguments
	return {}
