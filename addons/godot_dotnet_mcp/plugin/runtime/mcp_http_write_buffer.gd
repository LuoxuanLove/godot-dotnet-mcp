@tool
extends RefCounted

# The socket owns at most one unfinished response. Reconfiguring the transport
# cannot detach it, and disposing the socket releases the remaining bytes.
const PENDING := &"_godot_dotnet_mcp_pending_write"
const SLICE_BYTES := 64 * 1024
const STALL_TIMEOUT_MS := 30000


static func pending(client: StreamPeerTCP) -> bool:
	return client.has_meta(PENDING)


static func send(client: StreamPeerTCP, bytes: PackedByteArray) -> bool:
	if pending(client):
		return false
	if bytes.is_empty():
		return true
	client.set_meta(PENDING, {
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


static func flush(client: StreamPeerTCP) -> bool:
	var state: Dictionary = client.get_meta(PENDING)
	var bytes: PackedByteArray = state.bytes
	var start: int = state.offset
	var now := Time.get_ticks_msec()
	if now - int(state.last_progress) >= STALL_TIMEOUT_MS:
		client.remove_meta(PENDING)
		return false
	var end := mini(start + SLICE_BYTES, bytes.size())
	var result := client.put_partial_data(bytes.slice(start, end))
	if result[0] != OK:
		client.remove_meta(PENDING)
		return false
	var written := int(result[1])
	if written > 0:
		state.offset = start + written
		state.last_progress = now
	if state.offset == bytes.size():
		client.remove_meta(PENDING)
		if state.close_after:
			client.disconnect_from_host()
	return true
