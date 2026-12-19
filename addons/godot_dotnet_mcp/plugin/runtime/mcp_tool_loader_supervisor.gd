@tool
extends RefCounted
class_name MCPToolLoaderSupervisor

const MCPToolLoader = preload("res://addons/godot_dotnet_mcp/tools/core/tool_loader.gd")

var _server_context
var _tool_loader: MCPToolLoader
var _tool_loader_initialized := false
var _tool_loader_healthy := false
var _tool_loader_status: String = "uninitialized"
var _tool_loader_last_summary: Dictionary = {}
var _disabled_tools: Dictionary = {}
var _disabled_tools_signature := ""
var _log := Callable()
var _record_registration_issue := Callable()
var _tool_activity_registry = null


func configure(server_context, context = null) -> void:
	_server_context = server_context
	if context == null:
		_log = Callable()
		_record_registration_issue = Callable()
	else:
		_log = context.log
		_record_registration_issue = context.record_registration_issue
	if _tool_loader == null:
		_replace_tool_loader()


func ensure_initialized() -> void:
	if _tool_loader == null:
		_replace_tool_loader()
	if not _tool_loader_initialized:
		register_tools("lazy_initialize")
	elif _tool_loader_status == "empty_registry":
		register_tools("lazy_recover", true)


func register_tools(reason: String = "initialize", force_reload_scripts: bool = false) -> Dictionary:
	if _tool_loader == null:
		_replace_tool_loader()
	var summary = _rebuild_tool_loader(reason, force_reload_scripts)
	if _should_recover_tool_loader(summary):
		_log_message("Tool loader came back empty during %s; retrying with a fresh force-reload pass" % reason, "warning")
		summary = _rebuild_tool_loader("%s_recover" % reason, true)
	var status := _classify_tool_loader_health(summary)
	_apply_status(status, summary)
	_log_message("Registered %d tools across %d categories (%s)" % [
		int(summary.get("tool_count", 0)),
		int(summary.get("category_count", 0)),
		reason
	], "info")
	_maybe_record_registration_issue(reason, status, summary)
	return summary


func set_disabled_tools(disabled: Array) -> void:
	var normalized := _normalize_disabled_tools(disabled)
	var next_signature := "|".join(normalized)
	if next_signature == _disabled_tools_signature:
		return
	_disabled_tools.clear()
	for name in normalized:
		_disabled_tools[name] = true
	if _tool_loader != null:
		_tool_loader.set_disabled_tools(normalized)
		refresh_status_from_loader()
	_disabled_tools_signature = next_signature


func get_disabled_tools() -> Array:
	return _disabled_tools.keys()


func is_tool_enabled(tool_name: String) -> bool:
	if not _is_tool_known(tool_name):
		return false
	return not _disabled_tools.has(tool_name)


func is_tool_exposed(tool_name: String) -> bool:
	if _tool_loader == null:
		return false
	if not _tool_loader.has_method("is_tool_exposed"):
		return false
	return bool(_tool_loader.is_tool_exposed(tool_name))


func is_tool_known(tool_name: String) -> bool:
	return _is_tool_known(tool_name)


func get_tool_loader() -> MCPToolLoader:
	return _tool_loader


func set_tool_activity_registry(registry) -> void:
	_tool_activity_registry = registry
	if _tool_loader != null and _tool_loader.has_method("set_tool_activity_registry"):
		_tool_loader.set_tool_activity_registry(registry)


func tick(delta: float) -> void:
	if _tool_loader != null and _tool_loader.has_method("tick"):
		_tool_loader.tick(delta)


func get_status() -> Dictionary:
	var status := get_light_status()
	status["last_summary"] = _tool_loader_last_summary.duplicate(true)
	return status


func get_light_status() -> Dictionary:
	return {
		"initialized": _tool_loader_initialized,
		"healthy": _tool_loader_healthy,
		"status": _tool_loader_status,
		"tool_count": int(_tool_loader_last_summary.get("tool_count", 0)),
		"exposed_tool_count": int(_tool_loader_last_summary.get("exposed_tool_count", 0)),
		"category_count": int(_tool_loader_last_summary.get("category_count", 0)),
		"tool_load_error_count": int(_tool_loader_last_summary.get("tool_load_error_count", 0)),
		"catalog_revision": _get_tool_loader_catalog_revision()
	}


func refresh_status_from_loader() -> void:
	if _tool_loader == null:
		return
	var summary := {
		"tool_count": _tool_loader.get_tool_definitions().size(),
		"exposed_tool_count": _tool_loader.get_exposed_tool_definitions().size(),
		"category_count": _tool_loader.get_domain_states().size(),
		"tool_load_error_count": _tool_loader.get_tool_load_errors().size(),
		"catalog_revision": _get_tool_loader_catalog_revision()
	}
	var status := _classify_tool_loader_health(summary)
	_apply_status(status, summary)


func dispose() -> void:
	if _tool_loader != null and _tool_loader.has_method("shutdown"):
		_tool_loader.shutdown()
	_tool_loader = null
	_server_context = null
	_tool_loader_initialized = false
	_tool_loader_healthy = false
	_tool_loader_status = "disposed"
	_tool_loader_last_summary = {}
	_disabled_tools.clear()
	_disabled_tools_signature = ""
	_log = Callable()
	_record_registration_issue = Callable()
	_tool_activity_registry = null


func _rebuild_tool_loader(reason: String, force_reload_scripts: bool) -> Dictionary:
	# Cold registration populates the shell already handed to other transports.
	if _tool_loader_initialized or force_reload_scripts:
		_replace_tool_loader()
	var summary = _tool_loader.initialize(get_disabled_tools(), force_reload_scripts)
	if _tool_loader != null and _tool_loader.has_method("get_performance_summary"):
		summary["performance"] = _tool_loader.get_performance_summary()
	summary["catalog_revision"] = _get_tool_loader_catalog_revision()
	var category_count = int(summary.get("category_count", 0))
	var tool_count = int(summary.get("tool_count", 0))
	_log_message("Tool loader summary after %s: %d tools / %d categories" % [reason, tool_count, category_count], "debug")
	return summary


func _is_tool_known(tool_name: String) -> bool:
	var normalized := tool_name.strip_edges()
	if normalized.is_empty() or _tool_loader == null or not _tool_loader.has_method("get_tool_definitions"):
		return false
	if _tool_loader.has_method("get_visible_definitions_for_name"):
		return not _tool_loader.get_visible_definitions_for_name(normalized).is_empty()
	for tool_def in _tool_loader.get_tool_definitions():
		if not (tool_def is Dictionary):
			continue
		var def_dict := tool_def as Dictionary
		var full_name := str(def_dict.get("full_name", def_dict.get("name", "")))
		if full_name == normalized:
			return true
	return false


func _replace_tool_loader() -> void:
	if _tool_loader != null and _tool_loader.has_method("shutdown"):
		_tool_loader.shutdown()
	_tool_loader = MCPToolLoader.new()
	if _server_context != null:
		_tool_loader.configure(_server_context)
	if _tool_activity_registry != null and _tool_loader.has_method("set_tool_activity_registry"):
		_tool_loader.set_tool_activity_registry(_tool_activity_registry)
	if not _disabled_tools.is_empty():
		_tool_loader.set_disabled_tools(get_disabled_tools())


func _normalize_disabled_tools(disabled: Array) -> Array[String]:
	var unique := {}
	for name in disabled:
		var normalized := str(name).strip_edges()
		if normalized.is_empty():
			continue
		unique[normalized] = true
	var result: Array[String] = []
	for name in unique.keys():
		result.append(str(name))
	result.sort()
	return result


func _should_recover_tool_loader(summary: Dictionary) -> bool:
	return int(summary.get("category_count", 0)) <= 0 and int(summary.get("tool_load_error_count", 0)) <= 0


func _classify_tool_loader_health(summary: Dictionary) -> Dictionary:
	var category_count := int(summary.get("category_count", 0))
	var tool_count := int(summary.get("tool_count", 0))
	var exposed_tool_count := int(summary.get("exposed_tool_count", 0))
	var tool_load_error_count := int(summary.get("tool_load_error_count", 0))
	var status := "ready"
	var healthy := true
	if category_count <= 0 and tool_load_error_count <= 0:
		status = "empty_registry"
		healthy = false
	elif tool_count <= 0 or exposed_tool_count <= 0:
		status = "no_visible_tools"
		healthy = false
	elif tool_load_error_count > 0:
		status = "degraded"
	return {
		"initialized": category_count > 0 or tool_count > 0 or tool_load_error_count > 0,
		"healthy": healthy,
		"status": status
	}


func _apply_status(status: Dictionary, summary: Dictionary) -> void:
	_tool_loader_initialized = bool(status.get("initialized", false))
	_tool_loader_healthy = bool(status.get("healthy", false))
	_tool_loader_status = str(status.get("status", "unknown"))
	_tool_loader_last_summary = summary.duplicate(true)


func _get_tool_loader_catalog_revision() -> int:
	if _tool_loader != null and _tool_loader.has_method("get_catalog_revision"):
		return int(_tool_loader.get_catalog_revision())
	return 0


func _maybe_record_registration_issue(reason: String, status: Dictionary, summary: Dictionary) -> void:
	if not _record_registration_issue.is_valid():
		return
	if not bool(status.get("healthy", false)):
		_record_registration_issue.call("error", reason, status.duplicate(true), summary.duplicate(true))
	elif int(summary.get("tool_load_error_count", 0)) > 0:
		_record_registration_issue.call("warning", reason, status.duplicate(true), summary.duplicate(true))


func _log_message(message: String, level: String) -> void:
	if _log.is_valid():
		_log.call(message, level)
