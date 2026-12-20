@tool
extends RefCounted

const MAX_TIMEOUT_MSEC := 120000
const MAX_READ_BYTES_PER_FRAME := 64 * 1024
const MAX_OUTPUT_BYTES := 256 * 1024
const FINAL_DRAIN_MSEC := 250
const FINAL_DRAIN_FRAMES := 8
const EXIT_CONFIRMATION_MSEC := 1000
const MAX_ACTIVE_PROCESSES := 4

class Request:
	extends RefCounted

	var cancelled := false
	var retired := false
	var deadline := 0

	func expired() -> bool:
		return cancelled or retired or (deadline > 0 and Time.get_ticks_msec() >= deadline)


var _active_processes: Dictionary = {}
var _generation := 0


func is_busy() -> bool:
	return not _active_processes.is_empty()


func run_async(executable: String, arguments: PackedStringArray, timeout_msec: int = 30000, request: Request = null, on_started: Callable = Callable()) -> Dictionary:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return {"success": false, "error": tr("Process execution requires an active SceneTree.")}
	if request != null and request.expired():
		return {"success": false, "error": tr("Process request cancelled.")}
	for tracked_pid in _active_processes.keys():
		if _active_processes[tracked_pid].get("unconfirmed", false) and not OS.is_process_running(tracked_pid):
			_active_processes.erase(tracked_pid)
	if _active_processes.size() >= MAX_ACTIVE_PROCESSES:
		return {"success": false, "error": tr("Too many active subprocesses.")}
	var process := OS.execute_with_pipe(executable, arguments, false)
	var pid := int(process.get("pid", -1))
	if pid <= 0:
		return {"success": false, "error": tr("Failed to start process."), "data": {"pid": pid}}
	var generation := _generation
	var image := executable.get_file().to_lower()
	var terminate_tree := OS.get_name() != "Windows" or image in ["cmd.exe", "dotnet", "dotnet.exe"]
	var job := {"tree": terminate_tree, "stopping": false, "terminator": -1, "error": OK}
	_active_processes[pid] = job
	if on_started.is_valid():
		on_started.call()
	var started := Time.get_ticks_msec()
	var deadline := started + clampi(timeout_msec, 1, MAX_TIMEOUT_MSEC)
	var stdout := PackedByteArray()
	var stderr := PackedByteArray()
	var truncated := false
	var timed_out := false
	var cancelled := false
	while OS.is_process_running(pid):
		cancelled = generation != _generation or (request != null and request.expired())
		if Time.get_ticks_msec() >= deadline or cancelled:
			timed_out = not cancelled
			break
		truncated = _read_output(process.get("stdio"), stdout) or truncated
		truncated = _read_output(process.get("stderr"), stderr) or truncated
		await tree.process_frame
	if OS.is_process_running(pid):
		_begin_stop(pid, job)
	if job.stopping:
		var stop_deadline := Time.get_ticks_msec() + EXIT_CONFIRMATION_MSEC
		if job.tree:
			for attempt in range(3):
				var terminator: int = job.terminator
				while terminator > 0 and OS.is_process_running(terminator) and Time.get_ticks_msec() < stop_deadline:
					await tree.process_frame
				if terminator > 0 and OS.get_process_exit_code(terminator) == 0:
					break
				if OS.get_name() != "Windows" and not OS.is_process_running(pid):
					# A group that did not exist yet can fail after the direct PID was signalled.
					break
				if OS.get_name() == "Windows" or attempt == 2 or Time.get_ticks_msec() >= stop_deadline:
					job.error = FAILED
					break
				# The child can still be between fork and setsid at the first attempt.
				await tree.process_frame
				if not OS.is_process_running(pid):
					break
				job.terminator = _signal_unix_group(pid)
		if OS.is_process_running(pid) and job.tree and OS.get_name() == "Windows":
			var fallback_error := OS.kill(pid)
			if job.error == OK:
				job.error = fallback_error
		var exit_deadline := Time.get_ticks_msec() + EXIT_CONFIRMATION_MSEC
		while OS.is_process_running(pid) and Time.get_ticks_msec() < exit_deadline:
			await tree.process_frame
	var kill_error: int = job.error
	var still_running := OS.is_process_running(pid)
	var exit_code := OS.get_process_exit_code(pid) if not still_running else -1
	if not still_running:
		_active_processes.erase(pid)
	else:
		job.unconfirmed = true
	# A descendant may keep an inherited pipe writable after the direct child exits.
	var drain_deadline := mini(deadline, _drain_ticks() + FINAL_DRAIN_MSEC)
	var pending_output := false
	for frame in range(FINAL_DRAIN_FRAMES):
		if generation != _generation or (request != null and request.expired()):
			truncated = true
			break
		if _drain_ticks() >= drain_deadline:
			var closed := _pipe_finished(process.get("stdio")) and _pipe_finished(process.get("stderr"))
			truncated = truncated or (not closed and (frame == 0 or pending_output))
			break
		var before_stdout := stdout.size()
		var before_stderr := stderr.size()
		truncated = _read_output(process.get("stdio"), stdout) or truncated
		truncated = _read_output(process.get("stderr"), stderr) or truncated
		var received := stdout.size() > before_stdout or stderr.size() > before_stderr
		var full_slice := stdout.size() - before_stdout >= MAX_READ_BYTES_PER_FRAME or stderr.size() - before_stderr >= MAX_READ_BYTES_PER_FRAME
		pending_output = pending_output or full_slice or (frame > 0 and received) or _pipe_active(process.get("stdio")) or _pipe_active(process.get("stderr"))
		if not received and _pipe_finished(process.get("stdio")) and _pipe_finished(process.get("stderr")):
			break
		if frame + 1 == FINAL_DRAIN_FRAMES:
			truncated = truncated or pending_output
			break
		await tree.process_frame
	for key in ["stdio", "stderr"]:
		var pipe = process.get(key)
		if pipe is FileAccess:
			pipe.close()
	cancelled = generation != _generation or (request != null and request.expired())
	var output_text := _decode_output(stdout, truncated)
	if not stderr.is_empty():
		if not output_text.is_empty():
			output_text += "\n"
		output_text += _decode_output(stderr, truncated)
	return {
		"success": not still_running and kill_error == OK,
		"error": tr("Process termination could not be confirmed.") if still_running or kill_error != OK else "",
		"data": {
			"pid": pid,
			"exit_code": exit_code if not timed_out and not cancelled else -1,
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
	# Plugin shutdown can be the final frame. Initiate termination immediately.
	for pid in _active_processes:
		if OS.is_process_running(pid):
			_begin_stop(pid, _active_processes[pid])


func _begin_stop(pid: int, job: Dictionary) -> void:
	if job.stopping:
		return
	job.stopping = true
	if OS.get_name() != "Windows":
		job.terminator = _signal_unix_group(pid)
		return
	if job.tree:
		var system_dir := OS.get_environment("SystemRoot").path_join("System32")
		job.terminator = OS.create_process(system_dir.path_join("taskkill.exe"), PackedStringArray(["/PID", str(pid), "/T", "/F"]))
		if job.terminator > 0:
			return
		job.error = FAILED
	var error := OS.kill(pid)
	if error != OK:
		job.error = error


func _signal_unix_group(pid: int) -> int:
	# execute_with_pipe creates a separate Unix session. Signal that group
	# without OS.kill, which synchronously waits for the child on Unix.
	var args := PackedStringArray(["-KILL"])
	if OS.get_name() != "macOS":
		args.append("--")
	# The child may not have called setsid yet. Include its individual PID
	# in the same helper invocation so shutdown does not need another frame.
	args.append(str(pid))
	args.append("-%d" % pid)
	for path in ["/bin/kill", "/usr/bin/kill", "kill"]:
		if path == "kill" or FileAccess.file_exists(path):
			var helper := OS.create_process(path, args)
			if helper > 0:
				return helper
	return -1


func _drain_ticks() -> int:
	return Time.get_ticks_msec()


func _pipe_active(pipe) -> bool:
	# Godot on Windows reports CANT_READ for both a quiet pipe and a closed one.
	return not _pipe_finished(pipe) and pipe.get_error() != ERR_FILE_CANT_READ


func _pipe_finished(pipe) -> bool:
	return not (pipe is FileAccess) or pipe.eof_reached() or pipe.get_error() == ERR_FILE_EOF


func _decode_output(data: PackedByteArray, truncated: bool = false) -> String:
	if not data.is_empty() and (truncated or data.size() == MAX_OUTPUT_BYTES):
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
