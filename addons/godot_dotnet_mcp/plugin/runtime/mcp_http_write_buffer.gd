@tool
extends RefCounted

# The socket owns at most one unfinished response. Reconfiguring the transport
# cannot detach it, and disposing the socket releases the remaining bytes.
const PENDING := &"_godot_dotnet_mcp_pending_write"
const SLICE_BYTES := 64 * 1024
const STALL_TIMEOUT_MS := 30000
const MAX_RETAINED_BYTES := 64 * 1024 * 1024
const MAX_PACKET_BYTES := 32 * 1024 * 1024

# Weak entries let the socket own the payload even on abrupt server teardown.
static var _writers: Dictionary = {}
static var _reload_id := ""
static var _acknowledgement: WeakRef


static func retained_bytes() -> int:
	var total := 0
	for id in _writers.keys():
		var peer: StreamPeerTCP = _writers[id].get_ref()
		if peer == null or not pending(peer):
			_writers.erase(id)
			continue
		total += peer.get_meta(PENDING).bytes.size()
	return total


static func cancel(client: StreamPeerTCP) -> void:
	_writers.erase(client.get_instance_id())
	if pending(client):
		client.remove_meta(PENDING)


static func expect_reload(request_id: String) -> void:
	_reload_id = request_id
	_acknowledgement = null


static func identify_response(client: StreamPeerTCP, body: String) -> void:
	if _reload_id.is_empty() or _acknowledgement != null or not pending(client):
		return
	if body.contains(_reload_id) and body.contains("plugin_lifecycle_reload"):
		_acknowledgement = _writers.get(client.get_instance_id())


static func reload_pending(request_id: String) -> bool:
	if request_id.is_empty() or request_id != _reload_id or _acknowledgement == null:
		return false
	var peer: StreamPeerTCP = _acknowledgement.get_ref()
	return peer != null and is_same(_writers.get(peer.get_instance_id()), _acknowledgement)


static func pending(client: StreamPeerTCP) -> bool:
	return client.has_meta(PENDING)


static func can_admit(byte_count: int, total_limit: int = MAX_RETAINED_BYTES) -> bool:
	return byte_count <= MAX_PACKET_BYTES and byte_count <= total_limit - retained_bytes()


static func send(client: StreamPeerTCP, bytes: PackedByteArray, kind: String) -> Error:
	if pending(client):
		return ERR_BUSY
	if bytes.is_empty():
		return OK
	if not can_admit(bytes.size()):
		return ERR_OUT_OF_MEMORY
	_writers[client.get_instance_id()] = weakref(client)
	client.set_meta(PENDING, {
		"kind": kind,
		"bytes": bytes,
		"offset": 0,
		"last_progress": Time.get_ticks_msec(),
		"close_after": false,
	})
	return flush(client)


static func close_after_write(client: StreamPeerTCP) -> void:
	if pending(client):
		var state: Dictionary = client.get_meta(PENDING)
		state.close_after = true
	else:
		client.disconnect_from_host()


static func flush(client: StreamPeerTCP) -> Error:
	var state: Dictionary = client.get_meta(PENDING)
	var bytes: PackedByteArray = state.bytes
	var start: int = state.offset
	var end := mini(start + SLICE_BYTES, bytes.size())
	var result := client.put_partial_data(bytes.slice(start, end))
	return _record_progress(client, result[0], int(result[1]))


static func _record_progress(client: StreamPeerTCP, error: Error, written: int) -> Error:
	var state: Dictionary = client.get_meta(PENDING)
	var now := Time.get_ticks_msec()
	if error != OK:
		cancel(client)
		return error
	if written == 0:
		if now - int(state.last_progress) >= STALL_TIMEOUT_MS:
			cancel(client)
			return ERR_TIMEOUT
		return OK
	state.offset += written
	state.last_progress = now
	if state.offset == state.bytes.size():
		cancel(client)
		if state.close_after:
			client.disconnect_from_host()
	return OK
