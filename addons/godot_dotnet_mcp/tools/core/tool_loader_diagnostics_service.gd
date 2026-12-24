@tool
extends RefCounted
class_name ToolLoaderDiagnosticsService

const PluginSelfDiagnosticStore = preload("res://addons/godot_dotnet_mcp/plugin/runtime/plugin_self_diagnostic_store.gd")

var _load_errors: Array[Dictionary] = []
var _reported_errors: Dictionary = {}
var _incident_keys: Dictionary = {}
var _pending_errors: Array[Dictionary] = []
var _store_generation := PluginSelfDiagnosticStore.clear_generation
var _reload_status: Dictionary = {}


func clear_load_errors() -> void:
	_load_errors.clear()
	_reported_errors.clear()
	_incident_keys.clear()
	_pending_errors.clear()


func replace_load_errors(load_errors: Array) -> void:
	# Match already reported occurrences even when the registry reorders entries.
	var reported := _reported_errors.duplicate()
	var incident_keys := _incident_keys.duplicate()
	clear_load_errors()
	for error_info in load_errors:
		if error_info is Dictionary:
			_load_errors.append((error_info as Dictionary).duplicate(true))
	for info in _load_errors:
		var signature := JSON.stringify(info)
		if reported.get(signature, 0) > 0 and PluginSelfDiagnosticStore.has_incident_key(incident_keys[signature]):
			reported[signature] -= 1
			_incident_keys[signature] = incident_keys[signature]
			_reported_errors[signature] = int(_reported_errors.get(signature, 0)) + 1
		else:
			_pending_errors.append(info)


func get_tool_load_errors() -> Array[Dictionary]:
	return _load_errors.duplicate(true)


func get_tool_load_error_count() -> int:
	return _load_errors.size()


func get_reload_status() -> Dictionary:
	return _reload_status.duplicate(true)


func record_load_error(category: String, path: String, message: String, phase: String = "record_load_error") -> Dictionary:
	var error_info := {
		"category": category,
		"path": path,
		"message": message
	}
	_load_errors.append(error_info.duplicate(true))
	_pending_errors.append(error_info)
	sync_load_error_incidents(phase)
	return error_info.duplicate(true)


func sync_load_error_incidents(phase: String) -> void:
	if _store_generation != PluginSelfDiagnosticStore.clear_generation:
		_store_generation = PluginSelfDiagnosticStore.clear_generation
		_reported_errors.clear()
		_incident_keys.clear()
		_pending_errors = _load_errors.duplicate()
	var pending := _pending_errors
	_pending_errors = []
	if not pending.is_empty() and not _incident_keys.is_empty():
		PluginSelfDiagnosticStore.retain_active_incidents(_incident_keys.values())
	for info in pending:
		var signature := JSON.stringify(info)
		_reported_errors[signature] = int(_reported_errors.get(signature, 0)) + 1
		var incident := PluginSelfDiagnosticStore.record_incident(
			"error",
			"tool_load_error",
			"tool_domain_load_failed",
			str(info.get("message", "Tool domain load failed")),
			"tool_loader",
			phase,
			str(info.get("path", "")),
			"",
			"",
			true,
			"Inspect the tool domain script and the editor output for the failing category.",
			{
				"category": str(info.get("category", "")),
				"source": str(info.get("source", "builtin"))
			}
		)
		_incident_keys[signature] = incident.dedupe_key


func record_reload_incident(category: String, path: String, message: String, phase: String) -> void:
	PluginSelfDiagnosticStore.record_incident(
		"error",
		"reload_conflict",
		"tool_reload_failed",
		message,
		"tool_loader",
		phase,
		path,
		"",
		"",
		true,
		"Inspect the last reload status and the failing tool domain script.",
		{
			"category": category
		}
	)


func update_reload_status(status: Dictionary) -> Dictionary:
	_reload_status = status.duplicate(true)
	return _reload_status.duplicate(true)
