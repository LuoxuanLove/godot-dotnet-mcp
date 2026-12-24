@tool
extends EditorDebuggerPlugin
class_name MCPEditorDebuggerBridge

signal runtime_reply_received(session_id: int, payload: Dictionary)
signal session_state_changed(session_id: int, state: String, metadata: Dictionary)

const MCPDebugBuffer = preload("res://addons/godot_dotnet_mcp/tools/mcp_debug_buffer.gd")
const MCPRuntimeDebugStore = preload("res://addons/godot_dotnet_mcp/tools/shared/mcp_runtime_debug_store.gd")
const EditorDebuggerSessionRegistryServiceScript = preload("res://addons/godot_dotnet_mcp/plugin/runtime/editor_debugger_session_registry_service.gd")

const MESSAGE_PREFIX := "godot_mcp/"
const EVENT_CHANNEL := "godot_mcp/runtime_event"
const LOG_CHANNEL := "godot_mcp/runtime_log"
const REPLY_CHANNEL := "godot_mcp/runtime_reply"
const COMMAND_MESSAGE := "godot_mcp/runtime_command:call"

var _wired_sessions: Dictionary = {}
var _stopped_sessions: Dictionary = {}
var _last_active_session_id := -1
var _session_registry_service = EditorDebuggerSessionRegistryServiceScript.new()


func _has_capture(message: String) -> bool:
	return str(message).begins_with(MESSAGE_PREFIX)


func _capture(message: String, data, session_id: int) -> bool:
	var payload := _extract_payload(data)
	var channel := _resolve_channel(message, payload)
	payload.erase("_mcp_channel")
	match channel:
		EVENT_CHANNEL:
			var event_name := str(payload.get("event", "runtime_event"))
			MCPRuntimeDebugStore.record_runtime_event("runtime_event", payload, session_id)
			MCPDebugBuffer.record("info", "runtime_bridge", event_name, "", {
				"session_id": session_id,
				"payload": payload.duplicate(true)
			})
			return true
		LOG_CHANNEL:
			var level := str(payload.get("level", "info")).to_lower()
			var message_text := str(payload.get("message", ""))
			MCPRuntimeDebugStore.record_runtime_event("runtime_log", payload, session_id)
			MCPDebugBuffer.record(level, "runtime_bridge", message_text, "", {
				"session_id": session_id,
				"payload": payload.duplicate(true)
			})
			return true
		REPLY_CHANNEL:
			MCPRuntimeDebugStore.record_runtime_event("runtime_reply", payload, session_id)
			MCPDebugBuffer.record("debug", "runtime_bridge", "runtime_reply", "", {
				"session_id": session_id,
				"payload": payload.duplicate(true)
			})
			runtime_reply_received.emit(session_id, payload.duplicate(true))
			return true
		_:
			return false


func _resolve_channel(message: String, payload: Dictionary) -> String:
	var text := str(message)
	if text == EVENT_CHANNEL or text == LOG_CHANNEL or text == REPLY_CHANNEL:
		return text
	var separator := text.find(":")
	if separator > 0:
		var prefix := text.substr(0, separator)
		if prefix == EVENT_CHANNEL or prefix == LOG_CHANNEL or prefix == REPLY_CHANNEL:
			return prefix
	var payload_channel := str(payload.get("_mcp_channel", ""))
	if payload_channel == EVENT_CHANNEL or payload_channel == LOG_CHANNEL or payload_channel == REPLY_CHANNEL:
		return payload_channel
	return text


func _setup_session(session_id: int) -> void:
	_wire_session(session_id)


func _wire_session(session_id: int) -> void:
	var session: EditorDebuggerSession = _resolve_session(session_id)
	if session == null or not is_instance_valid(session):
		return
	var is_new_session := not _wired_sessions.has(session_id)

	if is_new_session:
		for signal_name in ["started", "stopped", "breaked", "continued"]:
			var handler := Callable(self, "_on_session_" + signal_name).bind(session_id)
			if not session.is_connected(signal_name, handler):
				session.connect(signal_name, handler)
		_wired_sessions[session_id] = true
		MCPDebugBuffer.record("debug", "editor_debugger", "Wired debugger session %d" % session_id, "", _build_session_snapshot(session_id, session))
		_record_session_state(session_id, session, "attached", {})


func _on_session_started(session_id: int) -> void:
	_stopped_sessions.erase(session_id)
	var session: EditorDebuggerSession = _resolve_session(session_id)
	_record_session_state(session_id, session, "started", {})
	_record_runtime_session_event(session_id, "session_started")


func _on_session_stopped(session_id: int) -> void:
	if _stopped_sessions.has(session_id):
		return
	_stopped_sessions[session_id] = true
	# Include the stop marker before capturing the final cursor or notifying
	# observers that may synchronously start a replacement scene.
	_record_runtime_session_event(session_id, "session_stopped")
	if Engine.is_editor_hint() and Engine.has_singleton("EditorInterface") and not _has_other_active_session(session_id):
		var editor := Engine.get_singleton("EditorInterface")
		if editor.has_meta(&"_godot_dotnet_mcp_marker_owner"):
			var owner = instance_from_id(int(editor.get_meta(&"_godot_dotnet_mcp_marker_owner")))
			editor.remove_meta(&"_godot_dotnet_mcp_marker_owner")
			if owner != null and owner.has_method("record_marker_run_end"):
				var recent := MCPRuntimeDebugStore.get_recent(1)
				owner.record_marker_run_end(-1 if recent.is_empty() else int(recent[0].get("event_id", -1)))
	var session: EditorDebuggerSession = _resolve_session(session_id)
	_record_session_state(session_id, session, "stopped", {})
	_wired_sessions.erase(session_id)


func _has_other_active_session(stopped_id: int) -> bool:
	for id in _collect_known_session_ids():
		if id != stopped_id and _is_live_session_for_sync(id):
			return true
	return false


func _on_session_breaked(can_debug: bool, session_id: int) -> void:
	var session: EditorDebuggerSession = _resolve_session(session_id)
	_record_session_state(session_id, session, "breaked", {
		"can_debug": can_debug
	})


func _on_session_continued(session_id: int) -> void:
	var session: EditorDebuggerSession = _resolve_session(session_id)
	_record_session_state(session_id, session, "continued", {})


func _record_session_state(session_id: int, session: EditorDebuggerSession, state: String, metadata: Dictionary) -> void:
	if session != null and not is_instance_valid(session):
		return
	var payload := {
		"active": session != null and session.is_active(),
		"debuggable": session != null and session.is_debuggable(),
		"breaked": session != null and session.is_breaked()
	}
	if metadata is Dictionary:
		for key in metadata.keys():
			payload[key] = metadata[key]
	MCPRuntimeDebugStore.record_session_state(session_id, state, payload)
	MCPDebugBuffer.record("info", "editor_debugger", "Session %d %s" % [session_id, state], "", payload)
	_update_last_active_session_id(session_id, session, state)
	session_state_changed.emit(session_id, state, payload.duplicate(true))


func _record_runtime_session_event(session_id: int, event_name: String) -> void:
	var payload := {
		"event": event_name,
		"scene": "",
		"metadata": {
			"session_id": session_id
		}
	}
	MCPRuntimeDebugStore.record_runtime_event("runtime_event", payload, session_id)
	MCPDebugBuffer.record("info", "runtime_bridge", event_name, "", {
		"session_id": session_id,
		"payload": payload.duplicate(true)
	})


func _extract_payload(data) -> Dictionary:
	if data is Array and data.size() > 0 and data[0] is Dictionary:
		return (data[0] as Dictionary).duplicate(true)
	if data is Dictionary:
		return (data as Dictionary).duplicate(true)
	return {}


func get_preferred_runtime_session_id() -> int:
	_sync_available_sessions()
	if _is_session_commandable_internal(_last_active_session_id):
		return _last_active_session_id
	for resolved_session_id in _collect_known_session_ids():
		if _is_session_commandable_internal(resolved_session_id):
			_last_active_session_id = resolved_session_id
			return _last_active_session_id
	return -1


func is_session_commandable(session_id: int) -> bool:
	_sync_available_sessions()
	return _is_session_commandable_internal(session_id)


func get_runtime_session_snapshot() -> Dictionary:
	_sync_available_sessions()
	var sessions: Array[Dictionary] = []
	var active_session_count := 0
	var debuggable_session_count := 0
	var commandable_session_count := 0
	for session_id in _collect_known_session_ids():
		var session := get_session(session_id)
		var snapshot := _build_session_snapshot(session_id, session)
		if bool(snapshot.get("active", false)):
			active_session_count += 1
		if bool(snapshot.get("debuggable", false)):
			debuggable_session_count += 1
		if bool(snapshot.get("commandable", false)):
			commandable_session_count += 1
		sessions.append(snapshot)
	return {
		"last_active_session_id": _last_active_session_id,
		"session_count": sessions.size(),
		"active_session_count": active_session_count,
		"debuggable_session_count": debuggable_session_count,
		"commandable_session_count": commandable_session_count,
		"sessions": sessions
	}


func _sync_available_sessions() -> void:
	var live_session_ids := _collect_known_session_ids(false)
	_prune_stale_wired_sessions(live_session_ids)
	for session_id in live_session_ids:
		_wire_session(session_id)


func _collect_known_session_ids(include_wired: bool = true) -> Array[int]:
	var ids: Array[int] = []
	var seen: Dictionary = {}
	var live_sessions = _resolve_sessions_list()
	if live_sessions is Array:
		for index in range(live_sessions.size()):
			var raw_session_id = live_sessions[index]
			var session_id := index if raw_session_id is EditorDebuggerSession else _normalize_session_id(raw_session_id)
			if session_id < 0 or seen.has(session_id):
				continue
			if not include_wired and not _is_live_session_for_sync(session_id):
				continue
			seen[session_id] = true
			ids.append(session_id)
	if include_wired:
		for raw_session_id in _wired_sessions.keys():
			var session_id := _normalize_session_id(raw_session_id)
			if session_id < 0 or seen.has(session_id):
				continue
			seen[session_id] = true
			ids.append(session_id)
	ids.sort()
	return ids


func _is_live_session_for_sync(session_id: int) -> bool:
	var session: EditorDebuggerSession = _resolve_session(session_id)
	return session != null and is_instance_valid(session) and session.is_active()


func _normalize_session_id(raw_session_id) -> int:
	if raw_session_id is int:
		return int(raw_session_id)
	if raw_session_id is float:
		return int(raw_session_id)
	var text := str(raw_session_id).strip_edges()
	if text.is_valid_int():
		return int(text)
	return -1


func _prune_stale_wired_sessions(live_session_ids: Array[int]) -> void:
	if _session_registry_service == null:
		_session_registry_service = EditorDebuggerSessionRegistryServiceScript.new()
	var result: Dictionary = _session_registry_service.prune_stale_wired_sessions(_wired_sessions, live_session_ids, _last_active_session_id)
	_wired_sessions = result.get("wired_sessions", {}).duplicate(true)
	_last_active_session_id = int(result.get("last_active_session_id", -1))


func _build_session_snapshot(session_id: int, session: EditorDebuggerSession) -> Dictionary:
	var available := session != null and is_instance_valid(session)
	var active := available and session.is_active()
	return {
		"session_id": session_id,
		"wired": _wired_sessions.has(session_id),
		"available": available,
		"active": active,
		"commandable": active,
		"debuggable": available and session.is_debuggable(),
		"breaked": available and session.is_breaked()
	}


func _is_session_commandable_internal(session_id: int) -> bool:
	if session_id < 0:
		return false
	var session: EditorDebuggerSession = _resolve_session(session_id)
	if session == null or not is_instance_valid(session):
		return false
	return session.is_active()


func send_runtime_command(session_id: int, payload: Dictionary) -> Dictionary:
	if not is_session_commandable(session_id):
		return {
			"success": false,
			"error": "runtime_session_lost",
			"message": "The target runtime debugger session is unavailable."
		}
	var session: EditorDebuggerSession = _resolve_session(session_id)
	session.send_message(COMMAND_MESSAGE, [payload.duplicate(true)])
	return {
		"success": true,
		"session_id": session_id
	}


func _resolve_sessions_list():
	return get_sessions()


func _resolve_session(session_id: int):
	return get_session(session_id)


func _update_last_active_session_id(session_id: int, session: EditorDebuggerSession, state: String) -> void:
	if state in ["attached", "started", "continued", "breaked"] and session != null and is_instance_valid(session) and session.is_active():
		_last_active_session_id = session_id
		return
	if state == "stopped" and _last_active_session_id == session_id:
		_last_active_session_id = -1
		for other_session_id in _wired_sessions.keys():
			var resolved_session_id := int(other_session_id)
			if resolved_session_id != session_id and _is_session_commandable_internal(resolved_session_id):
				_last_active_session_id = resolved_session_id
				break
