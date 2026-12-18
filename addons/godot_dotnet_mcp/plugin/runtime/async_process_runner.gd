@tool
extends RefCounted

const MAX_TIMEOUT_MSEC := 120000
const MAX_READ_BYTES_PER_FRAME := 64 * 1024
const MAX_OUTPUT_BYTES := 256 * 1024
const EXIT_CONFIRMATION_MSEC := 1000
const MAX_ACTIVE_PROCESSES := 4

var _active_processes: Dictionary = {}
var _generation := 0


func run_async(executable: String, arguments: PackedStringArray, timeout_msec: int = 30000) -> Dictionary:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return {"success": false, "error": "Process execution requires an active SceneTree."}
	if _active_processes.size() >= MAX_ACTIVE_PROCESSES:
		return {"success": false, "error": "Too many active subprocesses."}
	var process := OS.execute_with_pipe(executable, arguments, false)
	var pid := int(process.get("pid", -1))
	if pid <= 0:
		return {"success": false, "error": "Failed to start process.", "data": {"pid": pid}}
	var generation := _generation
	_active_processes[pid] = true
	var started := Time.get_ticks_msec()
	var deadline := started + clampi(timeout_msec, 1, MAX_TIMEOUT_MSEC)
	var stdout := PackedByteArray()
	var stderr := PackedByteArray()
	var truncated := false
	var timed_out := false
	var cancelled := false
	while OS.is_process_running(pid):
		if Time.get_ticks_msec() >= deadline or generation != _generation:
			timed_out = generation == _generation
			cancelled = not timed_out
			break
		truncated = _read_output(process.get("stdio"), stdout) or truncated
		truncated = _read_output(process.get("stderr"), stderr) or truncated
		await tree.process_frame
	var kill_error := OK
	cancelled = generation != _generation
	if OS.is_process_running(pid):
		kill_error = OS.kill(pid)
		var exit_deadline := Time.get_ticks_msec() + EXIT_CONFIRMATION_MSEC
		while OS.is_process_running(pid) and Time.get_ticks_msec() < exit_deadline:
			await tree.process_frame
	var still_running := OS.is_process_running(pid)
	truncated = _read_output(process.get("stdio"), stdout) or truncated
	truncated = _read_output(process.get("stderr"), stderr) or truncated
	for key in ["stdio", "stderr"]:
		var pipe = process.get(key)
		if pipe is FileAccess:
			pipe.close()
	if not still_running:
		_active_processes.erase(pid)
	var output_text := _decode_output(stdout)
	if not stderr.is_empty():
		if not output_text.is_empty():
			output_text += "\n"
		output_text += _decode_output(stderr)
	return {
		"success": not still_running,
		"error": "Process did not exit after termination." if still_running else "",
		"data": {
			"pid": pid,
			"exit_code": OS.get_process_exit_code(pid) if not still_running and not timed_out and not cancelled else -1,
			"timed_out": timed_out,
			"cancelled": cancelled,
			"termination_error": kill_error,
			"still_running": still_running,
			"duration_ms": Time.get_ticks_msec() - started,
			"output_truncated": truncated,
			"output_text": output_text
		}
	}


func cancel_all() -> void:
	_generation += 1
	for pid in _active_processes:
		if OS.is_process_running(pid):
			OS.kill(pid)


func _decode_output(data: PackedByteArray) -> String:
	if data.size() == MAX_OUTPUT_BYTES:
		var start := data.size() - 1
		while start > 0 and (data[start] & 0xc0) == 0x80:
			start -= 1
		var lead := data[start]
		var width := 1
		if lead >= 0xf0:
			width = 4
		elif lead >= 0xe0:
			width = 3
		elif lead >= 0xc0:
			width = 2
		if data.size() - start < width:
			data = data.slice(0, start)
	return data.get_string_from_utf8()


func _read_output(pipe, output: PackedByteArray) -> bool:
	if not (pipe is FileAccess):
		return false
	var read_bytes := 0
	var truncated := false
	while read_bytes < MAX_READ_BYTES_PER_FRAME:
		var chunk: PackedByteArray = pipe.get_buffer(mini(4096, MAX_READ_BYTES_PER_FRAME - read_bytes))
		if chunk.is_empty():
			break
		read_bytes += chunk.size()
		var remaining := MAX_OUTPUT_BYTES - output.size()
		if chunk.size() > remaining:
			truncated = true
		if remaining > 0:
			output.append_array(chunk.slice(0, remaining))
		if chunk.size() < 4096:
			break
	return truncated
