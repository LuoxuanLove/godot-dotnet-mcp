extends RefCounted

# {"name": "dap_debugger_contracts"}

const SystemExecutorScript = preload("res://addons/godot_dotnet_mcp/tools/system/executor.gd")
const ProtocolFactsScript = preload("res://addons/godot_dotnet_mcp/plugin/runtime/mcp_protocol_facts.gd")

const CONTRACT_SOURCE_PATH := "res://scripts/contract_player.gd"
const REQUEST_TIMEOUT_MS := 800

var _servers: Array = []


class FakeDapServer extends Node:
	var _server := TCPServer.new()
	var _client: StreamPeerTCP
	var _buffer := PackedByteArray()
	var _received_messages: Array[Dictionary] = []
	var _queued_messages: Array[Dictionary] = []
	var _queued_raw_frames: Array[PackedByteArray] = []
	var _failed_commands: Dictionary = {}
	var _oversized_commands: Dictionary = {}
	var _output_on_connect := false
	var _output_sent := false

	func start(port: int, output_on_connect: bool = false) -> bool:
		_output_on_connect = output_on_connect
		set_process(true)
		return _server.listen(port, "127.0.0.1") == OK

	func stop() -> void:
		set_process(false)
		if _client != null:
			_client.disconnect_from_host()
		_client = null
		if _server.is_listening():
			_server.stop()
		_buffer = PackedByteArray()
		_received_messages.clear()
		_queued_messages.clear()
		_queued_raw_frames.clear()

	func _process(_delta: float) -> void:
		tick()

	func tick() -> void:
		if _client == null and _server.is_connection_available():
			_client = _server.take_connection()
			if _output_on_connect and not _output_sent:
				_queue_output("contract output one\n")
				_queue_output("contract output two\n")
				_output_sent = true

		if _client == null:
			return
		_client.poll()
		if _client.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			_client = null
			return

		var available := _client.get_available_bytes()
		if available > 0:
			var packet := _client.get_data(available)
			if int(packet[0]) == OK and packet[1] is PackedByteArray:
				_buffer.append_array(packet[1] as PackedByteArray)
				_drain_messages()

		while not _queued_messages.is_empty():
			_send_message(_queued_messages[0])
			_queued_messages.remove_at(0)
		while not _queued_raw_frames.is_empty():
			_send_raw_frame(_queued_raw_frames[0])
			_queued_raw_frames.remove_at(0)

	func drain_messages() -> Array[Dictionary]:
		var copy := _received_messages.duplicate(true)
		_received_messages.clear()
		return copy

	func fail_next_command(command: String, message: String = "contract failure") -> void:
		_failed_commands[command] = message

	func send_oversized_frame_for_command(command: String, declared_length: int) -> void:
		_oversized_commands[command] = declared_length

	func _queue_output(output: String) -> void:
		_queue_message({
			"seq": 1 + _queued_messages.size(),
			"type": "event",
			"event": "output",
			"body": {
				"category": "stdout",
				"output": output
			}
		})

	func _drain_messages() -> void:
		while true:
			var message := _try_parse_frame()
			if message.is_empty():
				return
			_received_messages.append(message)
			_auto_respond(message)

	func _auto_respond(message: Dictionary) -> void:
		if str(message.get("type", "")) != "request":
			return
		var command := str(message.get("command", ""))
		var request_seq := int(message.get("seq", 0))
		if _oversized_commands.has(command):
			var declared_length := int(_oversized_commands.get(command, 1048577))
			_oversized_commands.erase(command)
			_queue_raw_frame(("Content-Length: %d\r\n\r\n" % declared_length).to_utf8_buffer())
			return
		if _failed_commands.has(command):
			var failure_message := str(_failed_commands.get(command, "contract failure"))
			_failed_commands.erase(command)
			_queue_message({
				"seq": 100 + request_seq,
				"type": "response",
				"request_seq": request_seq,
				"success": false,
				"command": command,
				"message": failure_message,
				"body": {
					"output": failure_message,
					"value": failure_message
				}
			})
			return
		var body := {}
		match command:
			"initialize":
				body = {"supportsConfigurationDoneRequest": true, "supportsTerminateRequest": true}
			"setBreakpoints":
				body = {"breakpoints": _build_verified_breakpoints(message)}
			"stackTrace":
				body = {
					"stackFrames": [
						{
							"id": 7,
							"name": "_ready",
							"line": 42,
							"column": 1,
							"source": {"path": ProjectSettings.globalize_path(CONTRACT_SOURCE_PATH)}
						}
					],
					"totalFrames": 1
				}
			"continue":
				body = {"allThreadsContinued": true}
			"threads":
				body = {"threads": [{"id": 1, "name": "Main"}]}
			_:
				body = {}
		_queue_message({
			"seq": 100 + request_seq,
			"type": "response",
			"request_seq": request_seq,
			"success": true,
			"command": command,
			"body": body
		})

	func _build_verified_breakpoints(message: Dictionary) -> Array[Dictionary]:
		var args = message.get("arguments", {})
		var raw_breakpoints = args.get("breakpoints", []) if args is Dictionary else []
		var breakpoints: Array[Dictionary] = []
		if not (raw_breakpoints is Array):
			return breakpoints
		for raw_breakpoint in raw_breakpoints:
			if not (raw_breakpoint is Dictionary):
				continue
			breakpoints.append({
				"verified": true,
				"line": int((raw_breakpoint as Dictionary).get("line", 0))
			})
		return breakpoints

	func _queue_message(message: Dictionary) -> void:
		_queued_messages.append(message.duplicate(true))

	func _queue_raw_frame(frame: PackedByteArray) -> void:
		_queued_raw_frames.append(frame)

	func _send_message(message: Dictionary) -> void:
		if _client == null or _client.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			return
		var body := JSON.stringify(message)
		var body_bytes := body.to_utf8_buffer()
		var header := ("Content-Length: %d\r\n\r\n" % body_bytes.size()).to_utf8_buffer()
		var frame := PackedByteArray()
		frame.append_array(header)
		frame.append_array(body_bytes)
		_client.put_data(frame)

	func _send_raw_frame(frame: PackedByteArray) -> void:
		if _client == null or _client.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			return
		_client.put_data(frame)

	func _try_parse_frame() -> Dictionary:
		if _buffer.size() < 4:
			return {}
		var header_end := -1
		for index in range(_buffer.size() - 3):
			if _buffer[index] == 13 and _buffer[index + 1] == 10 and _buffer[index + 2] == 13 and _buffer[index + 3] == 10:
				header_end = index + 4
				break
		if header_end == -1:
			return {}
		var header := _buffer.slice(0, header_end).get_string_from_utf8()
		var content_length := -1
		for line in header.split("\r\n"):
			if line.to_lower().begins_with("content-length:"):
				content_length = int(line.substr(line.find(":") + 1).strip_edges())
				break
		if content_length < 0:
			_buffer = PackedByteArray()
			return {}
		if _buffer.size() - header_end < content_length:
			return {}
		var body_bytes := _buffer.slice(header_end, header_end + content_length)
		_buffer = _buffer.slice(header_end + content_length)
		var json := JSON.new()
		if json.parse(body_bytes.get_string_from_utf8()) != OK:
			return {}
		var data = json.get_data()
		if data is Dictionary:
			return (data as Dictionary).duplicate(true)
		return {}


func run_case(tree: SceneTree) -> Dictionary:
	var DapExecutorScript = load("res://addons/godot_dotnet_mcp/tools/dap/executor.gd")
	if DapExecutorScript == null:
		return _failure("DAP executor script should load.")
	var dap_executor = DapExecutorScript.new()
	var burst := "Content-Length: 2\r\n\r\n{}".repeat(35).to_utf8_buffer()
	var drained: Array = []
	var first: Dictionary = dap_executor._drain_frames(burst, drained, "burst")
	if not first.get("more", false) or drained.size() != 32:
		return _failure("DAP event bursts must yield after 32 frames.")
	var tail: Dictionary = dap_executor._drain_frames(first.buffer, drained, "burst")
	if not tail.buffer.is_empty() or drained.size() != 35:
		return _failure("Deferred DAP frames must resume without losing the tail.")
	var full := ("Content-Length: 1048576\r\n\r\n" + "{}" + " ".repeat(1048574) + "Content-Length: 2\r\n\r\n{}").to_utf8_buffer()
	if full.size() > dap_executor.MAX_BUFFER_BYTES:
		return _failure("A complete maximum-size DAP body needs room for framing and the next header.")
	var full_result: Dictionary = dap_executor._drain_frames(full, drained, "full")
	if not full_result.success or not full_result.buffer.is_empty() or drained.size() != 37:
		return _failure("A full DAP body and following frame must both decode.")
	var fresh: Array = []
	drained.resize(200)
	dap_executor._drain_frames(burst, drained, "rollover", fresh)
	if fresh.size() != 32 or drained.size() != 200:
		return _failure("A full session history must still collect newly polled events.")
	for _index in range(6):
		dap_executor._drain_frames(burst, drained, "rollover", fresh)
	if fresh.size() != 224 or drained.size() != 200:
		return _failure("One output poll must retain new messages beyond the session history window.")
	var rows := [[""], {"a": "", "b": [""]}, [""]]
	if dap_executor._remaining_request_budget(rows, JSON.stringify(rows).length()) != 0:
		return _failure("Request preflight must only charge separators between container entries.")
	var capped: Array = []
	capped.resize(1023)
	var boundary: Dictionary = dap_executor._drain_frames(burst, drained, "bounded", capped)
	if not boundary.get("poll_limit", false) or capped.size() != 1024:
		return _failure("A partial batch must stop before exceeding the output count limit.")
	var tiny: Dictionary = dap_executor._drain_frames(burst, drained, "bytes", [], 20)
	if not tiny.get("poll_limit", false) or tiny.buffer != burst:
		return _failure("An over-budget frame must remain intact for the next poll.")
	var final_event := JSON.stringify({"type": "event", "event": "output", "body": {"output": "tail"}})
	var final_frame := ("Content-Length: %d\r\n\r\n" % final_event.length() + final_event).to_utf8_buffer()
	dap_executor._remember_session("closed", {
		"id": "closed", "peer": StreamPeerTCP.new(), "host": "127.0.0.1",
		"port": 26600, "buffer": final_frame, "messages": []
	})
	var final_output: Dictionary = await dap_executor.execute_async("debugger", {
		"action": "output", "session_id": "closed", "host": "127.0.0.1", "port": 26600, "timeout_ms": 100
	})
	if not dap_executor._get_session("closed").is_empty():
		return _failure("The final output poll must retire a closed adapter session.")
	if final_output.get("data", {}).get("outputs", []) != [{"output": "tail"}]:
		return _failure("An output poll must recover a complete buffered tail after the adapter closes.")
	var dap_tools: Array[Dictionary] = dap_executor.get_tools()
	var dap_tool := _find_tool(dap_tools, "debugger")
	if dap_tool.is_empty():
		return _failure("DAP executor should expose the debugger atomic tool.")
	var action_schema: Dictionary = dap_tool.get("inputSchema", {}).get("properties", {}).get("action", {})
	for action in ["status", "get_settings", "set_settings", "initialize", "launch", "attach", "configuration_done", "disconnect", "terminate", "threads", "set_breakpoint", "remove_breakpoint", "list_breakpoints", "pause", "continue", "step_over", "stack_trace", "output"]:
		if not (action_schema.get("enum", []) as Array).has(action):
			return _failure("DAP debugger schema should expose action '%s'." % action)

	var unavailable_port := _pick_free_port(26606)
	if unavailable_port < 0:
		return _failure("Could not reserve an unavailable DAP port probe.")
	var unavailable_result: Dictionary = await dap_executor.execute_async("debugger", {
		"action": "pause",
		"host": "127.0.0.1",
		"port": unavailable_port,
		"thread_id": 1,
		"timeout_ms": 180
	})
	var unavailable_check := _expect_unavailable(unavailable_result, "pause")
	if not bool(unavailable_check.get("success", false)):
		return unavailable_check

	var settings_result: Dictionary = dap_executor.execute("debugger", {
		"action": "set_settings",
		"settings": {
			"timeout_ms": REQUEST_TIMEOUT_MS,
			"default_session_id": "contract-default",
			"default_launch_args": {"project": "res://"}
		}
	})
	if not bool(settings_result.get("success", false)):
		return _failure("DAP set_settings should accept runtime defaults: %s" % str(settings_result.get("error", "")))
	var settings_data: Dictionary = settings_result.get("data", {})
	if str(settings_data.get("default_session_id", "")) != "contract-default" or int(settings_data.get("timeout_ms", 0)) != REQUEST_TIMEOUT_MS:
		return _failure("DAP set_settings should return updated runtime defaults.")
	var get_settings_result: Dictionary = dap_executor.execute("debugger", {"action": "get_settings"})
	if str(get_settings_result.get("data", {}).get("default_session_id", "")) != "contract-default":
		return _failure("DAP get_settings should return the current runtime defaults.")
	if not (get_settings_result.get("data", {}).get("default_launch_args", {}) as Dictionary).is_empty():
		return _failure("DAP get_settings should not expose default launch adapter args by default.")
	var remote_settings_result: Dictionary = dap_executor.execute("debugger", {
		"action": "set_settings",
		"settings": {"host": "192.0.2.10"}
	})
	if bool(remote_settings_result.get("success", false)):
		return _failure("DAP set_settings should reject non-loopback hosts unless remote hosts are explicitly enabled.")
	var remote_opt_in_settings_result: Dictionary = dap_executor.execute("debugger", {
		"action": "set_settings",
		"settings": {"host": "192.0.2.10", "allow_remote_hosts": true}
	})
	if not bool(remote_opt_in_settings_result.get("success", false)):
		return _failure("DAP set_settings should allow host and allow_remote_hosts to be updated together.")
	var reset_settings_result: Dictionary = dap_executor.execute("debugger", {
		"action": "set_settings",
		"settings": {"host": "127.0.0.1", "allow_remote_hosts": false}
	})
	if not bool(reset_settings_result.get("success", false)):
		return _failure("DAP set_settings should reset host and allow_remote_hosts together.")

	var invalid_lifecycle_result: Dictionary = await dap_executor.execute_async("debugger", {
		"action": "configuration_done",
		"session_id": "missing-lifecycle"
	})
	if bool(invalid_lifecycle_result.get("success", false)):
		return _failure("DAP configuration_done should fail before initialize/launch.")
	if str(invalid_lifecycle_result.get("data", {}).get("error_type", "")) != "dap_invalid_session_state":
		return _failure("DAP invalid lifecycle order should report dap_invalid_session_state.")
	if not ProtocolFactsScript.get_error_codes().has("dap_invalid_session_state"):
		return _failure("Protocol facts should include the dap_invalid_session_state error code.")
	if not ProtocolFactsScript.get_error_codes().has("dap_limit_exceeded"):
		return _failure("Protocol facts should include the dap_limit_exceeded error code.")
	var timeout_limit_settings_result: Dictionary = dap_executor.execute("debugger", {
		"action": "set_settings",
		"settings": {"timeout_ms": 30001}
	})
	if bool(timeout_limit_settings_result.get("success", false)):
		return _failure("DAP set_settings should reject timeout_ms values above the maximum.")
	if str(timeout_limit_settings_result.get("data", {}).get("error_type", "")) != "dap_limit_exceeded":
		return _failure("DAP timeout_ms settings above the maximum should report dap_limit_exceeded.")
	var timeout_limit_action_result: Dictionary = await dap_executor.execute_async("debugger", {
		"action": "pause",
		"host": "127.0.0.1",
		"port": unavailable_port,
		"thread_id": 1,
		"timeout_ms": 30001
	})
	if bool(timeout_limit_action_result.get("success", false)):
		return _failure("DAP async actions should reject timeout_ms values above the maximum before connecting.")
	if str(timeout_limit_action_result.get("data", {}).get("error_type", "")) != "dap_limit_exceeded":
		return _failure("DAP async timeout_ms values above the maximum should report dap_limit_exceeded.")
	var seeded_sources := {}
	for index in range(512):
		seeded_sources["res://scripts/seeded_%d.gd" % index] = [1]
	DapExecutorScript._breakpoints_by_session["contract-default"] = seeded_sources
	var breakpoint_limit_result: Dictionary = await dap_executor.execute_async("debugger", {
		"action": "set_breakpoint",
		"host": "127.0.0.1",
		"port": unavailable_port,
		"timeout_ms": 180,
		"source_path": "res://scripts/new_source.gd",
		"line": 1
	})
	if bool(breakpoint_limit_result.get("success", false)):
		return _failure("DAP set_breakpoint should reject new sources after the per-session source limit is reached.")
	if str(breakpoint_limit_result.get("data", {}).get("error_type", "")) != "dap_limit_exceeded":
		return _failure("DAP breakpoint source limit should report dap_limit_exceeded.")
	var seeded_list_result: Dictionary = dap_executor.execute("debugger", {"action": "list_breakpoints"})
	if int(seeded_list_result.get("data", {}).get("count", 0)) != 512:
		return _failure("DAP breakpoint source limit should not evict existing local breakpoint sources.")
	DapExecutorScript._breakpoints_by_session.erase("contract-default")

	var lifecycle_port := _pick_free_port(unavailable_port + 1)
	if lifecycle_port < 0:
		return _failure("Could not reserve a fake DAP lifecycle server port.")
	var lifecycle_server = _start_server(tree, lifecycle_port)
	if lifecycle_server == null:
		return _failure("Failed to start the fake DAP lifecycle server.")
	var lifecycle_session := "contract-lifecycle"
	var initialize_result: Dictionary = await dap_executor.execute_async("debugger", {
		"action": "initialize",
		"session_id": lifecycle_session,
		"host": "127.0.0.1",
		"port": lifecycle_port,
		"timeout_ms": REQUEST_TIMEOUT_MS
	})
	if not bool(initialize_result.get("success", false)):
		return _failure("DAP initialize should complete against a fake DAP server: %s" % str(initialize_result.get("error", "")))
	var mismatch_port := _pick_free_port(lifecycle_port + 1)
	if mismatch_port < 0:
		return _failure("Could not reserve a fake DAP mismatch server port.")
	var mismatch_server = _start_server(tree, mismatch_port)
	if mismatch_server == null:
		return _failure("Failed to start the fake DAP mismatch server.")
	var mismatch_launch_result: Dictionary = await dap_executor.execute_async("debugger", {
		"action": "launch",
		"session_id": lifecycle_session,
		"host": "127.0.0.1",
		"port": mismatch_port,
		"timeout_ms": REQUEST_TIMEOUT_MS
	})
	if bool(mismatch_launch_result.get("success", false)):
		return _failure("DAP launch should reject endpoint changes for initialized sessions.")
	if str(mismatch_launch_result.get("data", {}).get("error_type", "")) != "dap_invalid_session_state":
		return _failure("DAP endpoint mismatch should report dap_invalid_session_state.")
	if not _commands(mismatch_server.drain_messages()).is_empty():
		return _failure("DAP endpoint mismatch should not send launch to the new endpoint.")
	var mismatch_disconnect_result: Dictionary = await dap_executor.execute_async("debugger", {
		"action": "disconnect",
		"session_id": lifecycle_session,
		"host": "127.0.0.1",
		"port": mismatch_port,
		"timeout_ms": REQUEST_TIMEOUT_MS
	})
	if bool(mismatch_disconnect_result.get("success", false)):
		return _failure("DAP disconnect should reject endpoint changes for existing sessions.")
	if str(mismatch_disconnect_result.get("data", {}).get("error_type", "")) != "dap_invalid_session_state":
		return _failure("DAP endpoint mismatch disconnect should report dap_invalid_session_state.")
	if not _commands(mismatch_server.drain_messages()).is_empty():
		return _failure("DAP endpoint mismatch should not send disconnect to the new endpoint.")
	var launch_text := "调试".repeat(25000)
	var launch_frame := Engine.get_process_frames()
	var concurrent := []
	_check_busy.call_deferred(dap_executor, lifecycle_session, concurrent)
	var launch_result: Dictionary = await dap_executor.execute_async("debugger", {
		"action": "launch",
		"session_id": lifecycle_session,
		"host": "127.0.0.1",
		"port": lifecycle_port,
		"timeout_ms": REQUEST_TIMEOUT_MS,
		"adapter_args": {"scene": "res://GameMain.tscn", "text": launch_text}
	})
	if not bool(launch_result.get("success", false)):
		return _failure("DAP launch should complete after initialize: %s" % str(launch_result.get("error", "")))
	if Engine.get_process_frames() - launch_frame < 2:
		return _failure("A multi-slice DAP request must yield to the editor between writes.")
	if concurrent != [false, true]:
		return _failure("Only the active DAP session should reject a concurrent operation.")
	var lifecycle_breakpoint_result: Dictionary = await dap_executor.execute_async("debugger", {
		"action": "set_breakpoint",
		"session_id": lifecycle_session,
		"host": "127.0.0.1",
		"port": lifecycle_port,
		"timeout_ms": REQUEST_TIMEOUT_MS,
		"source_path": CONTRACT_SOURCE_PATH,
		"line": 42
	})
	if not bool(lifecycle_breakpoint_result.get("success", false)):
		return _failure("DAP lifecycle set_breakpoint should reuse the initialized session.")
	var lifecycle_breakpoints: Dictionary = dap_executor.execute("debugger", {
		"action": "list_breakpoints",
		"session_id": lifecycle_session
	})
	if int(lifecycle_breakpoints.get("data", {}).get("count", 0)) != 1:
		return _failure("DAP list_breakpoints should include breakpoints for the requested lifecycle session.")
	var default_breakpoints_before_request: Dictionary = dap_executor.execute("debugger", {"action": "list_breakpoints"})
	if int(default_breakpoints_before_request.get("data", {}).get("count", 0)) != 0:
		return _failure("DAP list_breakpoints should not leak lifecycle session breakpoints into the default session.")
	var configuration_result: Dictionary = await dap_executor.execute_async("debugger", {
		"action": "configuration_done",
		"session_id": lifecycle_session,
		"host": "127.0.0.1",
		"port": lifecycle_port,
		"timeout_ms": REQUEST_TIMEOUT_MS
	})
	if not bool(configuration_result.get("success", false)):
		return _failure("DAP configuration_done should complete after initialize and launch.")
	var threads_result: Dictionary = await dap_executor.execute_async("debugger", {
		"action": "threads",
		"session_id": lifecycle_session,
		"host": "127.0.0.1",
		"port": lifecycle_port,
		"timeout_ms": REQUEST_TIMEOUT_MS
	})
	if (threads_result.get("data", {}).get("response", {}).get("body", {}).get("threads", []) as Array).is_empty():
		return _failure("DAP threads should return thread data from the persistent session.")
	var lifecycle_messages: Array = lifecycle_server.drain_messages()
	var lifecycle_commands := _commands(lifecycle_messages)
	if lifecycle_messages.size() < 2 or lifecycle_messages[1].arguments.get("text", "") != launch_text:
		return _failure("The full UTF-8 launch argument should survive partial DAP writes.")
	var expected_prefix := ["initialize", "launch", "setBreakpoints", "configurationDone", "threads"]
	if lifecycle_commands.slice(0, expected_prefix.size()) != expected_prefix:
		return _failure("DAP lifecycle should preserve command order. Expected %s, got %s" % [str(expected_prefix), str(lifecycle_commands)])
	var disconnect_result: Dictionary = await dap_executor.execute_async("debugger", {
		"action": "disconnect",
		"session_id": lifecycle_session,
		"host": "127.0.0.1",
		"port": lifecycle_port,
		"timeout_ms": REQUEST_TIMEOUT_MS,
		"terminate_debuggee": true
	})
	if not bool(disconnect_result.get("success", false)):
		return _failure("DAP disconnect should complete and close the session.")
	lifecycle_breakpoints = dap_executor.execute("debugger", {
		"action": "list_breakpoints",
		"session_id": lifecycle_session
	})
	if int(lifecycle_breakpoints.get("data", {}).get("count", 0)) != 0:
		return _failure("DAP disconnect should clear breakpoint state for the closed session.")

	var request_port := _pick_free_port(mismatch_port + 1)
	if request_port < 0:
		return _failure("Could not reserve a fake DAP request server port.")
	var request_server = _start_server(tree, request_port)
	if request_server == null:
		return _failure("Failed to start the fake DAP request server.")

	request_server.send_oversized_frame_for_command("pause", 1048577)
	var oversized_frame_result: Dictionary = await dap_executor.execute_async("debugger", {
		"action": "pause",
		"session_id": "oversized-frame",
		"host": "127.0.0.1",
		"port": request_port,
		"timeout_ms": REQUEST_TIMEOUT_MS,
		"thread_id": 1
	})
	if bool(oversized_frame_result.get("success", false)):
		return _failure("DAP should reject oversized Content-Length frames instead of waiting for timeout.")
	if str(oversized_frame_result.get("data", {}).get("error_type", "")) != "dap_limit_exceeded":
		return _failure("DAP oversized Content-Length frames should report dap_limit_exceeded.")
	if int(oversized_frame_result.get("data", {}).get("frame_bytes", 0)) <= int(oversized_frame_result.get("data", {}).get("limit", 0)):
		return _failure("DAP oversized frame result should include the declared frame size and limit.")

	var set_result: Dictionary = await dap_executor.execute_async("debugger", {
		"action": "set_breakpoint",
		"host": "127.0.0.1",
		"port": request_port,
		"timeout_ms": REQUEST_TIMEOUT_MS,
		"source_path": CONTRACT_SOURCE_PATH,
		"line": 42
	})
	if not bool(set_result.get("success", false)):
		return _failure("DAP set_breakpoint should complete against a fake DAP server: %s" % str(set_result.get("error", "")))
	if set_result.get("data", {}).has("request") or set_result.get("data", {}).has("messages"):
		return _failure("DAP request results should not expose raw request/messages unless include_raw=true.")
	var set_request := _find_command(request_server.drain_messages(), "setBreakpoints")
	if set_request.is_empty():
		return _failure("DAP set_breakpoint should send a setBreakpoints request frame.")
	var set_args: Dictionary = set_request.get("arguments", {})
	var source: Dictionary = set_args.get("source", {})
	if str(source.get("path", "")).find("contract_player.gd") == -1:
		return _failure("DAP setBreakpoints request should include the source path.")
	var requested_breakpoints: Array = set_args.get("breakpoints", [])
	if requested_breakpoints.size() != 1 or int((requested_breakpoints[0] as Dictionary).get("line", 0)) != 42:
		return _failure("DAP setBreakpoints request should include the requested line.")

	var list_result: Dictionary = dap_executor.execute("debugger", {"action": "list_breakpoints"})
	if not bool(list_result.get("success", false)):
		return _failure("DAP list_breakpoints should return the local breakpoint store.")
	if int(list_result.get("data", {}).get("count", 0)) != 1:
		return _failure("DAP list_breakpoints should include the breakpoint added by set_breakpoint.")
	request_server.fail_next_command("setBreakpoints", "password=hunter2 token=abc123")
	var failed_set_result: Dictionary = await dap_executor.execute_async("debugger", {
		"action": "set_breakpoint",
		"host": "127.0.0.1",
		"port": request_port,
		"timeout_ms": REQUEST_TIMEOUT_MS,
		"source_path": CONTRACT_SOURCE_PATH,
		"line": 77,
		"include_raw": true
	})
	if bool(failed_set_result.get("success", false)):
		return _failure("DAP set_breakpoint should propagate failed DAP responses.")
	if str(failed_set_result.get("data", {}).get("error_type", "")) != "dap_response_failed":
		return _failure("DAP set_breakpoint failures should include data.error_type=dap_response_failed.")
	var failed_set_json := JSON.stringify(failed_set_result)
	if failed_set_json.find("hunter2") >= 0 or failed_set_json.find("abc123") >= 0:
		return _failure("DAP include_raw error payloads should redact sensitive values embedded in generic string fields.")
	if failed_set_json.find("[redacted]") == -1:
		return _failure("DAP include_raw error payloads should preserve redaction markers for sensitive values.")
	if not ProtocolFactsScript.get_error_codes().has("dap_response_failed"):
		return _failure("Protocol facts should include the dap_response_failed error code.")
	request_server.drain_messages()
	list_result = dap_executor.execute("debugger", {"action": "list_breakpoints"})
	var cached_breakpoints: Array = list_result.get("data", {}).get("breakpoints", [])
	if int(list_result.get("data", {}).get("count", 0)) != 1 or int((cached_breakpoints[0] as Dictionary).get("line", 0)) != 42:
		return _failure("DAP failed set_breakpoint should not mutate the local breakpoint cache.")

	var remove_result: Dictionary = await dap_executor.execute_async("debugger", {
		"action": "remove_breakpoint",
		"host": "127.0.0.1",
		"port": request_port,
		"timeout_ms": REQUEST_TIMEOUT_MS,
		"source_path": CONTRACT_SOURCE_PATH,
		"line": 42
	})
	if not bool(remove_result.get("success", false)):
		return _failure("DAP remove_breakpoint should complete against a fake DAP server: %s" % str(remove_result.get("error", "")))
	var remove_request := _find_command(request_server.drain_messages(), "setBreakpoints")
	if remove_request.is_empty():
		return _failure("DAP remove_breakpoint should send a clearing setBreakpoints request frame.")
	var remove_args: Dictionary = remove_request.get("arguments", {})
	if (remove_args.get("breakpoints", []) as Array).size() != 0:
		return _failure("DAP remove_breakpoint should clear the removed breakpoint from the request.")
	list_result = dap_executor.execute("debugger", {"action": "list_breakpoints"})
	if int(list_result.get("data", {}).get("count", 0)) != 0:
		return _failure("DAP successful remove_breakpoint should clear the local breakpoint cache.")

	var pause_result: Dictionary = await dap_executor.execute_async("debugger", {
		"action": "pause",
		"host": "127.0.0.1",
		"port": request_port,
		"timeout_ms": REQUEST_TIMEOUT_MS,
		"thread_id": 1
	})
	if not bool(pause_result.get("success", false)):
		return _failure("DAP pause should complete against a fake DAP server.")
	if _find_command(request_server.drain_messages(), "pause").is_empty():
		return _failure("DAP pause should send a pause request frame.")

	var stack_result: Dictionary = await dap_executor.execute_async("debugger", {
		"action": "stack_trace",
		"host": "127.0.0.1",
		"port": request_port,
		"timeout_ms": REQUEST_TIMEOUT_MS,
		"thread_id": 1
	})
	if not bool(stack_result.get("success", false)):
		return _failure("DAP stack_trace should complete against a fake DAP server.")
	var stack_body: Dictionary = stack_result.get("data", {}).get("response", {}).get("body", {})
	if (stack_body.get("stackFrames", []) as Array).is_empty():
		return _failure("DAP stack_trace should return stackFrames from the response body.")

	var output_port := _pick_free_port(request_port + 1)
	if output_port < 0:
		return _failure("Could not reserve a fake DAP output server port.")
	var output_server = _start_server(tree, output_port, true)
	if output_server == null:
		return _failure("Failed to start the fake DAP output server.")
	var output_result: Dictionary = await dap_executor.execute_async("debugger", {
		"action": "output",
		"host": "127.0.0.1",
		"port": output_port,
		"timeout_ms": 300
	})
	if not bool(output_result.get("success", false)):
		return _failure("DAP output should collect output events from a fake DAP server.")
	var output_lines: Array = output_result.get("data", {}).get("outputs", [])
	if output_lines.size() != 2:
		return _failure("DAP output should keep collecting output events until timeout.")
	if str((output_lines[0] as Dictionary).get("output", "")).find("contract output one") == -1 or str((output_lines[1] as Dictionary).get("output", "")).find("contract output two") == -1:
		return _failure("DAP output should preserve all output event payloads.")
	var long_line := "x".repeat(90000)
	var event_body := JSON.stringify({"type": "event", "event": "output", "body": {"output": long_line}})
	var event_bytes := ("Content-Length: %d\r\n\r\n" % event_body.length() + event_body).to_utf8_buffer()
	var existing_session: Dictionary = dap_executor._get_session(dap_executor._session_id({}))
	existing_session.buffer = event_bytes.slice(0, 65536)
	output_server._send_raw_frame(event_bytes.slice(65536))
	var resumed: Array = []
	for _attempt in range(8):
		var poll: Dictionary = await dap_executor.execute_async("debugger", {
			"action": "output", "host": "127.0.0.1", "port": output_port, "timeout_ms": 1
		})
		resumed = poll.get("data", {}).get("outputs", [])
		if not resumed.is_empty():
			break
	if resumed.size() != 1 or resumed[0].output != long_line:
		return _failure("A short output poll must read the tail of an incomplete frame.")
	var repeated_output_result: Dictionary = await dap_executor.execute_async("debugger", {
		"action": "output",
		"host": "127.0.0.1",
		"port": output_port,
		"timeout_ms": 120
	})
	if not bool(repeated_output_result.get("success", false)):
		return _failure("DAP repeated output polling should complete against a fake DAP server.")
	if not (repeated_output_result.get("data", {}).get("outputs", []) as Array).is_empty():
		return _failure("DAP repeated output polling should only return newly collected output events.")

	var system_executor = SystemExecutorScript.new()
	var system_tools: Array[Dictionary] = system_executor.get_tools()
	var system_tool := _find_tool(system_tools, "dap_debugger")
	if system_tool.is_empty():
		return _failure("System executor should expose the high-level system_dap_debugger tool.")
	var system_result: Dictionary = await system_executor.execute_async("dap_debugger", {
		"action": "pause",
		"host": "127.0.0.1",
		"port": unavailable_port,
		"thread_id": 1,
		"timeout_ms": 180
	})
	system_result = _expect_unavailable(system_result, "pause")
	if not bool(system_result.get("success", false)):
		return system_result

	return {
		"name": "dap_debugger_contracts",
		"success": true,
		"error": "",
		"details": {
			"dap_tool_count": dap_tools.size(),
			"lifecycle_port": lifecycle_port,
			"request_port": request_port,
			"output_port": output_port,
			"stack_frame_count": (stack_body.get("stackFrames", []) as Array).size()
		}
	}


func _check_busy(executor, session_id: String, results: Array) -> void:
	for id in [session_id, "independent"]:
		var reply: Dictionary = await executor.execute_async("debugger", {"action": "list_breakpoints", "session_id": id})
		results.append(reply.success)


func cleanup_case(_tree: SceneTree) -> void:
	for server in _servers:
		if server != null and is_instance_valid(server):
			server.stop()
			if server.get_parent() != null:
				server.get_parent().remove_child(server)
			server.queue_free()
	_servers.clear()


func _start_server(tree: SceneTree, port: int, output_on_connect: bool = false):
	var server := FakeDapServer.new()
	tree.root.add_child(server)
	_servers.append(server)
	if not server.start(port, output_on_connect):
		return null
	return server


func _find_tool(tools: Array, name: String) -> Dictionary:
	for tool in tools:
		if tool is Dictionary and str((tool as Dictionary).get("name", "")) == name:
			return (tool as Dictionary)
	return {}


func _find_command(messages: Array, command: String) -> Dictionary:
	for message in messages:
		if message is Dictionary and str((message as Dictionary).get("command", "")) == command:
			return (message as Dictionary)
	return {}


func _commands(messages: Array) -> Array[String]:
	var commands: Array[String] = []
	for message in messages:
		if message is Dictionary and str((message as Dictionary).get("type", "")) == "request":
			commands.append(str((message as Dictionary).get("command", "")))
	return commands


func _expect_unavailable(result: Dictionary, action: String) -> Dictionary:
	if bool(result.get("success", false)):
		return _failure("DAP %s should return a structured dap_unavailable result when no endpoint is listening." % action)
	var data = result.get("data", {})
	if not (data is Dictionary):
		return _failure("DAP %s unavailable result should include structured data: %s" % [action, JSON.stringify(result)])
	if str((data as Dictionary).get("error_type", "")) != "dap_unavailable":
		return _failure("DAP %s unavailable result should set data.error_type=dap_unavailable: %s" % [action, JSON.stringify(result)])
	if not ProtocolFactsScript.get_error_codes().has("dap_unavailable"):
		return _failure("Protocol facts should include the dap_unavailable error code.")
	if str((data as Dictionary).get("endpoint", "")).find("127.0.0.1") == -1:
		return _failure("DAP %s unavailable result should include the endpoint." % action)
	return {"success": true}


func _pick_free_port(start_port: int) -> int:
	for port in range(start_port, start_port + 40):
		var probe := TCPServer.new()
		if probe.listen(port, "127.0.0.1") == OK:
			probe.stop()
			return port
	return -1


func _failure(message: String) -> Dictionary:
	return {
		"name": "dap_debugger_contracts",
		"success": false,
		"error": message
	}
