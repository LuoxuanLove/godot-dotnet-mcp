@tool
extends RefCounted

const WriteBuffer = preload("res://addons/godot_dotnet_mcp/plugin/runtime/mcp_http_write_buffer.gd")
const EventQueue = preload("res://addons/godot_dotnet_mcp/plugin/runtime/mcp_http_sse_event_queue.gd")

var _connection_state = null
var _request_decoder = null
var _log_callback := Callable()
var _emit_client_connected := Callable()
var _emit_client_disconnected := Callable()
var _route_request_async := Callable()
var _write_http_response := Callable()
var _write_sse_stream_open := Callable()
var _write_sse_heartbeat := Callable()
var _write_sse_events := Callable()
var _get_sse_events_since_index := Callable()
var _tick_loader := Callable()
var _max_pending_request_bytes := DEFAULT_MAX_PENDING_REQUEST_BYTES
var _sse_heartbeat_interval_seconds := DEFAULT_SSE_HEARTBEAT_INTERVAL_SECONDS
var _http_idle_connection_timeout_seconds := DEFAULT_HTTP_IDLE_CONNECTION_TIMEOUT_SECONDS
var _last_sse_inbound_log_at_unix := 0
var _incomplete_request_sizes: Dictionary = {}
var _request_budget_frame := -1
var _requests_this_frame := 0
var _first_client_index := 0

const MAX_REQUESTS_PER_DRAIN := 16
const MAX_ACCEPTS_PER_FRAME := 8
const MAX_CLIENTS := 32
const MAX_READ_BYTES_PER_CLIENT_FRAME := 64 * 1024
const Decoder = preload("res://addons/godot_dotnet_mcp/plugin/runtime/mcp_http_request_decoder.gd")
# Allow a full body plus headers, chunk framing, trailers and a pipelined read.
const DEFAULT_MAX_PENDING_REQUEST_BYTES := Decoder.MAX_CONTENT_LENGTH + 2 * Decoder.MAX_HEADER_BYTES + Decoder.MAX_CHUNK_FRAMING_BYTES + MAX_READ_BYTES_PER_CLIENT_FRAME
const DEFAULT_SSE_HEARTBEAT_INTERVAL_SECONDS := 15
const DEFAULT_HTTP_IDLE_CONNECTION_TIMEOUT_SECONDS := 30
const ENV_SSE_HEARTBEAT_INTERVAL_SECONDS := "GODOT_DOTNET_MCP_SSE_HEARTBEAT_INTERVAL_SECONDS"
const ENV_HTTP_IDLE_CONNECTION_TIMEOUT_SECONDS := "GODOT_DOTNET_MCP_HTTP_IDLE_CONNECTION_TIMEOUT_SECONDS"
const SSE_INBOUND_LOG_THROTTLE_SECONDS := 5


func configure(connection_state, request_decoder, context = null) -> void:
	if _connection_state != connection_state or _request_decoder != request_decoder:
		_incomplete_request_sizes.clear()
		_first_client_index = 0
		_last_sse_inbound_log_at_unix = 0
	_connection_state = connection_state
	_request_decoder = request_decoder
	_max_pending_request_bytes = DEFAULT_MAX_PENDING_REQUEST_BYTES
	_sse_heartbeat_interval_seconds = _read_positive_int_environment(ENV_SSE_HEARTBEAT_INTERVAL_SECONDS, DEFAULT_SSE_HEARTBEAT_INTERVAL_SECONDS)
	_http_idle_connection_timeout_seconds = _read_positive_int_environment(ENV_HTTP_IDLE_CONNECTION_TIMEOUT_SECONDS, DEFAULT_HTTP_IDLE_CONNECTION_TIMEOUT_SECONDS)
	if context == null:
		_reset_callbacks()
		return
	_log_callback = context.log
	_emit_client_connected = context.emit_client_connected
	_emit_client_disconnected = context.emit_client_disconnected
	_route_request_async = context.route_request_async
	_write_http_response = context.write_http_response
	_write_sse_stream_open = context.write_sse_stream_open
	_write_sse_heartbeat = context.write_sse_heartbeat
	_write_sse_events = context.write_sse_events
	_get_sse_events_since_index = context.get_sse_events_since_index
	_tick_loader = context.tick_loader
	if int(context.max_pending_request_bytes) > 0:
		_max_pending_request_bytes = int(context.max_pending_request_bytes)


func dispose() -> void:
	_incomplete_request_sizes.clear()
	_connection_state = null
	_request_decoder = null
	_reset_callbacks()


func process_frame(tcp_server: TCPServer, running: bool, delta: float) -> void:
	if not running or tcp_server == null or _connection_state == null:
		return
	for client in _incomplete_request_sizes.keys():
		if not _connection_state.has_client(client):
			_incomplete_request_sizes.erase(client)

	_accept_new_connections(tcp_server)

	var clients_to_remove: Array[StreamPeerTCP] = []
	var clients: Array = _connection_state.get_clients_snapshot()
	var start := _first_client_index
	if not clients.is_empty():
		_first_client_index = (start + 1) % clients.size()
	for offset in range(clients.size()):
		var client: StreamPeerTCP = clients[(start + offset) % clients.size()]
		if _connection_state == null or not _connection_state.has_client(client):
			continue
		var should_remove := _process_client(client)
		if should_remove:
			clients_to_remove.append(client)

	for client in clients_to_remove:
		_incomplete_request_sizes.erase(client)
		if _connection_state == null or not _connection_state.has_client(client):
			continue
		_connection_state.remove_client(client)
		_log("Client disconnected", "info")
		if _emit_client_disconnected.is_valid():
			_emit_client_disconnected.call()

	if _tick_loader.is_valid():
		_tick_loader.call(delta)


func _accept_new_connections(tcp_server: TCPServer) -> void:
	var accepted_count := 0
	while accepted_count < MAX_ACCEPTS_PER_FRAME and tcp_server.is_connection_available():
		var client = tcp_server.take_connection()
		if client == null:
			return
		accepted_count += 1
		if _connection_state.get_connection_count() >= MAX_CLIENTS:
			client.disconnect_from_host()
			continue
		_connection_state.add_client(client)
		_log("Client connected (total: %d)" % _connection_state.get_connection_count(), "info")
		if _emit_client_connected.is_valid():
			_emit_client_connected.call()


func _flush_pending_write(client: StreamPeerTCP) -> Error:
	return WriteBuffer.flush(client)


func _process_client(client: StreamPeerTCP) -> bool:
	var pending_size: int = _connection_state.get_pending_byte_size(client)
	var deferred_input := pending_size > 0 and int(_incomplete_request_sizes.get(client, -1)) != pending_size
	# Polling a peer that has shut down its write half can close both directions.
	# Complete already accepted work before asking for more input.
	var pending_replay: bool = _connection_state.has_method("has_pending_replay") and _connection_state.has_pending_replay(client)
	if not WriteBuffer.pending(client) and not deferred_input and not pending_replay and not _connection_state.is_processing(client):
		client.poll()
	var status = client.get_status()

	if status == StreamPeerTCP.STATUS_CONNECTED:
		if WriteBuffer.pending(client):
			var packet: Dictionary = client.get_meta(WriteBuffer.PENDING)
			var error := _flush_pending_write(client)
			if error != OK:
				_log("Closing client after socket write failed: %s (%d)" % [error_string(error), error], "warning")
				client.disconnect_from_host()
				return true
			if not WriteBuffer.pending(client):
				match packet.kind:
					"http":
						_connection_state.mark_response_sent(client)
					"heartbeat":
						_connection_state.mark_sse_heartbeat(client)
					"open", "events":
						if packet.has("next_index"):
							_connection_state.mark_sse_events_sent(client, packet.next_index)
			return client.get_status() != StreamPeerTCP.STATUS_CONNECTED
		if _connection_state.is_processing(client):
			return false
		if _connection_state.has_method("is_sse_streaming") and bool(_connection_state.is_sse_streaming(client)):
			return _process_sse_streaming_client(client)
		# Unexamined bytes may already hold a complete pipeline deferred by the frame cap.
		if deferred_input:
			_process_http_request_async(client)
			return false
		var capacity := _max_pending_request_bytes - pending_size
		if capacity <= 0:
			_log("Closing client with incomplete HTTP request at buffer capacity", "warning")
			if _connection_state.has_method("record_rejected_request"):
				_connection_state.record_rejected_request()
			client.disconnect_from_host()
			return true
		var available := client.get_available_bytes()
		if available > 0:
			var data := client.get_partial_data(mini(available, mini(capacity, MAX_READ_BYTES_PER_CLIENT_FRAME)))
			if data[0] != OK:
				_log("Error receiving data: %s" % data[0], "warning")
				return true
			var incoming_bytes: PackedByteArray = data[1]
			if not incoming_bytes.is_empty():
				pending_size = _connection_state.append_pending_bytes(client, incoming_bytes)
				_log("Received %d bytes, total pending: %d bytes" % [incoming_bytes.size(), pending_size], "debug")
				_process_http_request_async(client)
				return false
		if _should_disconnect_idle_http_client(client):
			_log("Closing idle HTTP client after %d seconds without activity" % _http_idle_connection_timeout_seconds, "debug")
			client.disconnect_from_host()
			return true
		return false

	if status == StreamPeerTCP.STATUS_ERROR or status == StreamPeerTCP.STATUS_NONE:
		_log("Client status changed: %s" % status, "debug")
		return true

	return false


func _should_disconnect_idle_http_client(client: StreamPeerTCP) -> bool:
	if _connection_state == null:
		return false
	if not _connection_state.has_method("get_last_seen_at_unix"):
		return false
	var last_seen_at_unix := int(_connection_state.get_last_seen_at_unix(client))
	if last_seen_at_unix <= 0:
		return false
	var now := int(Time.get_unix_time_from_system())
	return now - last_seen_at_unix >= _http_idle_connection_timeout_seconds


func _process_http_request_async(client: StreamPeerTCP) -> void:
	if _connection_state.is_processing(client):
		return
	if _request_decoder == null:
		return

	var drained_count := 0
	while _connection_state != null and _connection_state.has_client(client):
		var frame := Engine.get_process_frames()
		if frame != _request_budget_frame:
			_request_budget_frame = frame
			_requests_this_frame = 0
		if _requests_this_frame >= MAX_REQUESTS_PER_DRAIN:
			return
		var data: PackedByteArray = _connection_state.get_pending_bytes(client)
		if data.is_empty():
			return
		var decoded_request: Dictionary = _request_decoder.decode_pending_request_bytes(data)
		if not bool(decoded_request.get("ready", false)):
			_incomplete_request_sizes[client] = data.size()
			_log_pending_request_wait(decoded_request, data.size())
			return
		_incomplete_request_sizes.erase(client)
		_requests_this_frame += 1
		if bool(decoded_request.get("framing_error", false)):
			_handle_framing_error(client, decoded_request)
			return

		var headers: Dictionary = decoded_request.get("headers", {})
		var remaining_bytes: PackedByteArray = decoded_request.get("remaining_bytes", PackedByteArray())
		_connection_state.set_pending_bytes(client, remaining_bytes)
		if headers.is_empty():
			if _connection_state.is_pending_empty(client):
				return
			continue

		var request_body := str(decoded_request.get("request_body", ""))
		var content_length := int(decoded_request.get("content_length", 0))
		var body_byte_size := int(decoded_request.get("body_byte_size", 0))
		var is_chunked := bool(decoded_request.get("is_chunked", false))

		_log(
			"Request headers: method=%s, content_length=%d, body_bytes=%d, chunked=%s"
			% [headers.get("method", "?"), content_length, body_byte_size, is_chunked],
			"debug"
		)

		_connection_state.mark_processing(client)
		var method := str(headers.get("method", "GET"))
		var path := str(headers.get("path", "/"))
		_log("Processing: %s %s (body: %d bytes)" % [method, path, request_body.length()], "debug")
		var request_id := ""
		if _connection_state.has_method("record_request"):
			request_id = str(_connection_state.record_request(method, client, path, headers, request_body, body_byte_size))
		_log("Request audit identity: connection_request_id=%s" % request_id, "debug")

		if not _route_request_async.is_valid() or not _write_http_response.is_valid():
			_connection_state.clear_processing(client)
			return

		var response: Dictionary = await _route_request_async.call(method, path, request_body, headers)
		var no_body := bool(response.get("_no_body", false))
		if response.has("_no_body"):
			response.erase("_no_body")
		var terminate_mcp_session_id := str(response.get("_terminate_mcp_session_id", "")).strip_edges()
		if response.has("_terminate_mcp_session_id"):
			response.erase("_terminate_mcp_session_id")
		var stream_mode := str(response.get("_stream_mode", "")).strip_edges()
		if response.has("_stream_mode"):
			response.erase("_stream_mode")

		if _connection_state == null:
			return
		if not terminate_mcp_session_id.is_empty():
			_disconnect_mcp_sse_session(terminate_mcp_session_id)
			if _connection_state == null:
				return
		if _connection_state.has_client(client) and client.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			var write_ok := false
			if stream_mode == "sse":
				write_ok = _open_sse_stream(client, response)
			else:
				write_ok = bool(_write_http_response.call(client, response, no_body))
			if not write_ok:
				_log("Closing client after HTTP response write failure", "warning")
				client.disconnect_from_host()
				_connection_state.clear_processing(client)
				return
			if stream_mode == "sse" or WriteBuffer.pending(client):
				_connection_state.clear_processing(client)
				return
			_connection_state.mark_response_sent(client)
		_connection_state.clear_processing(client)

		drained_count += 1
		if drained_count >= MAX_REQUESTS_PER_DRAIN and not _connection_state.is_pending_empty(client):
			return


func _handle_framing_error(client: StreamPeerTCP, decoded_request: Dictionary) -> void:
	var error_type := str(decoded_request.get("error", "bad_request"))
	var message := str(decoded_request.get("message", "Invalid HTTP request framing."))
	_log("Rejecting malformed HTTP request: %s (%s)" % [message, error_type], "warning")
	if _connection_state != null:
		_connection_state.set_pending_data(client, "")
		if _connection_state.has_method("record_rejected_request"):
			_connection_state.record_rejected_request()
	if _write_http_response.is_valid():
		_write_http_response.call(client, {
			"_status_code": 400,
			"jsonrpc": "2.0",
			"error": {
				"code": -32700,
				"message": message,
				"data": {"type": error_type}
			},
			"id": null
		}, false)
	WriteBuffer.close_after_write(client)


func _open_sse_stream(client: StreamPeerTCP, response: Dictionary) -> bool:
	if not _write_sse_stream_open.is_valid():
		return false
	var stream_response := response.duplicate(true)
	var session_id := str(stream_response.get("_sse_session_id", "")).strip_edges()
	var next_event_index := int(stream_response.get("_sse_next_event_index", 0))
	var replay_end := int(stream_response.get("_sse_replay_end", 0))
	stream_response.erase("_sse_replay_end")
	stream_response.erase("_sse_session_id")
	stream_response.erase("_sse_next_event_index")
	var write_ok := bool(_write_sse_stream_open.call(client, stream_response))
	if write_ok and _connection_state != null and _connection_state.has_method("mark_sse_streaming"):
		if WriteBuffer.pending(client):
			client.get_meta(WriteBuffer.PENDING)["next_index"] = next_event_index
			_connection_state.mark_sse_streaming(client, session_id, 0, replay_end)
		else:
			_connection_state.mark_sse_streaming(client, session_id, next_event_index, replay_end)
		_connection_state.set_pending_data(client, "")
	return write_ok


func _process_sse_streaming_client(client: StreamPeerTCP) -> bool:
	if client.get_available_bytes() > 0:
		var byte_count := mini(client.get_available_bytes(), MAX_READ_BYTES_PER_CLIENT_FRAME)
		var discarded := client.get_partial_data(byte_count)
		if discarded[0] != OK:
			client.disconnect_from_host()
			return true
		_log_sse_inbound_bytes(discarded[1].size())
	if _drain_sse_events(client):
		return true
	if WriteBuffer.pending(client) or not _write_sse_heartbeat.is_valid():
		return false
	var last_heartbeat := 0
	if _connection_state != null and _connection_state.has_method("get_sse_last_heartbeat_at_unix"):
		last_heartbeat = int(_connection_state.get_sse_last_heartbeat_at_unix(client))
	var now := int(Time.get_unix_time_from_system())
	if last_heartbeat > 0 and now - last_heartbeat < _sse_heartbeat_interval_seconds:
		return false
	var heartbeat_ok := bool(_write_sse_heartbeat.call(client))
	if not heartbeat_ok:
		_log("Closing SSE stream after heartbeat write failure", "warning")
		client.disconnect_from_host()
		return true
	if not WriteBuffer.pending(client) and _connection_state != null and _connection_state.has_method("mark_sse_heartbeat"):
		_connection_state.mark_sse_heartbeat(client)
	return false


func _log_sse_inbound_bytes(byte_count: int) -> void:
	var now := int(Time.get_unix_time_from_system())
	if _last_sse_inbound_log_at_unix > 0 and now - _last_sse_inbound_log_at_unix < SSE_INBOUND_LOG_THROTTLE_SECONDS:
		return
	_last_sse_inbound_log_at_unix = now
	_log("Discarded %d inbound byte(s) from a server-to-client SSE stream." % byte_count, "debug")


func _disconnect_mcp_sse_session(session_id: String) -> void:
	if _connection_state == null or not _connection_state.has_method("disconnect_sse_session"):
		return
	var disconnected_count := int(_connection_state.disconnect_sse_session(session_id))
	if disconnected_count > 0:
		_log("Disconnected %d SSE stream(s) for terminated MCP session %s" % [disconnected_count, session_id], "info")
		if _emit_client_disconnected.is_valid():
			for _i in range(disconnected_count):
				_emit_client_disconnected.call()


func _drain_sse_events(client: StreamPeerTCP) -> bool:
	if not _write_sse_events.is_valid() or not _get_sse_events_since_index.is_valid():
		return false
	if _connection_state == null:
		return false
	if not _connection_state.has_method("get_sse_session_id") or not _connection_state.has_method("get_sse_next_event_index"):
		return false
	var session_id := str(_connection_state.get_sse_session_id(client)).strip_edges()
	if session_id.is_empty():
		return false
	var next_event_index := int(_connection_state.get_sse_next_event_index(client))
	var event_batch = _get_sse_events_since_index.call(session_id, next_event_index)
	var events: Array = []
	var next_batch_index := next_event_index
	if event_batch is Dictionary:
		if int(event_batch.get("start_index", next_event_index)) != next_event_index:
			_log("Closing SSE stream because its cursor is outside the replay window", "warning")
			client.disconnect_from_host()
			return true
		var batch_events = (event_batch as Dictionary).get("events", [])
		if batch_events is Array:
			events = batch_events
		next_batch_index = int((event_batch as Dictionary).get("next_index", next_event_index))
	elif event_batch is Array:
		events = event_batch
		next_batch_index = next_event_index + events.size()
	if events.is_empty():
		return false
	var prefix := EventQueue.format_prefix(events)
	if int(prefix.count) < events.size():
		next_batch_index = next_event_index + int(prefix.count)
	var write_ok := bool(_write_sse_events.call(client, prefix.body))
	if not write_ok:
		_log("Closing SSE stream after queued event write failure", "warning")
		client.disconnect_from_host()
		return true
	if WriteBuffer.pending(client):
		client.get_meta(WriteBuffer.PENDING)["next_index"] = next_batch_index
	elif _connection_state.has_method("mark_sse_events_sent"):
		_connection_state.mark_sse_events_sent(client, next_batch_index)
	return false


func _log_pending_request_wait(decoded_request: Dictionary, pending_byte_size: int) -> void:
	var waiting_for := str(decoded_request.get("waiting_for", ""))
	if waiting_for == "headers" and pending_byte_size > 0:
		_log("Waiting for headers... current data length: %d bytes" % pending_byte_size, "debug")
	elif waiting_for == "chunked_body":
		_log("Waiting for chunked body...", "debug")
	elif waiting_for == "body":
		_log(
			"Waiting for body... need %d bytes, have %d bytes"
			% [int(decoded_request.get("content_length", 0)), int(decoded_request.get("body_byte_size", 0))],
			"debug"
		)


func _log(message: String, level: String = "debug") -> void:
	if _log_callback.is_valid():
		_log_callback.call(message, level)


func _read_positive_int_environment(name: String, default_value: int) -> int:
	if not OS.has_environment(name):
		return default_value
	var value := OS.get_environment(name).strip_edges()
	if not value.is_valid_int():
		return default_value
	var parsed := int(value)
	return parsed if parsed > 0 else default_value


func _reset_callbacks() -> void:
	_log_callback = Callable()
	_emit_client_connected = Callable()
	_emit_client_disconnected = Callable()
	_route_request_async = Callable()
	_write_http_response = Callable()
	_write_sse_stream_open = Callable()
	_write_sse_heartbeat = Callable()
	_write_sse_events = Callable()
	_get_sse_events_since_index = Callable()
	_tick_loader = Callable()
