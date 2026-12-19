extends RefCounted

# {"name": "tool_loader_supervisor_contracts"}

const ToolLoaderSupervisorScript = preload("res://addons/godot_dotnet_mcp/plugin/runtime/mcp_tool_loader_supervisor.gd")
const ToolLoaderScript = preload("res://addons/godot_dotnet_mcp/tools/core/tool_loader.gd")


class CountingSupervisor:
	extends ToolLoaderSupervisorScript

	var register_calls: Array = []

	func _replace_tool_loader() -> void:
		pass

	func register_tools(reason: String = "initialize", force_reload_scripts: bool = false) -> Dictionary:
		register_calls.append({
			"reason": reason,
			"force_reload_scripts": force_reload_scripts
		})
		return {}


class FakeActivityRegistry:
	extends RefCounted

	var sweep_calls := 0

	func sweep_stale(max_age_seconds: int = 300, now_unix: int = 0) -> Dictionary:
		sweep_calls += 1
		return {
			"swept_count": 0,
			"max_age_seconds": max_age_seconds,
			"now_unix": now_unix
		}


func run_case(_tree: SceneTree) -> Dictionary:
	var http = preload("res://addons/godot_dotnet_mcp/plugin/runtime/mcp_http_server.gd").new()
	var stdio = preload("res://addons/godot_dotnet_mcp/plugin/runtime/mcp_stdio_server.gd").new()
	var controller = preload("res://addons/godot_dotnet_mcp/plugin/runtime/server_runtime_controller.gd").new()
	controller.set("_server", http)
	controller.set("_stdio_server", stdio)
	http.initialize(0, "127.0.0.1", false)
	var shared = http.get_initialized_tool_loader()
	if shared == null or not shared.is_tool_exposed("system_editor_state"):
		controller.detach()
		return _failure("The first transport lookup must initialize tool definitions.")
	stdio.initialize(shared, false)
	stdio.set_loader_provider(Callable(http, "get_initialized_tool_loader"))
	stdio.set_stdout_writes_suppressed_for_testing(true)
	controller.set_disabled_tools(["system_editor_state"])
	var disabled: bool = stdio._is_stdio_tool_disabled("system_editor_state")
	controller.set_disabled_tools([])
	var enabled: bool = not stdio._is_stdio_tool_disabled("system_editor_state") and shared.is_tool_exposed("system_editor_state")
	http.reinitialize(0, "127.0.0.1", false, [], "tool_soft_reload")
	await stdio._handle_request(JSON.stringify({"jsonrpc": "2.0", "id": 1, "method": "ping"}))
	var refreshed = stdio.get("_tool_loader")
	var follows_reload: bool = refreshed != shared and refreshed == http.get_initialized_tool_loader()
	stdio.start()
	controller.reinitialize({"transport_mode": "http"})
	var stdio_stopped: bool = not stdio.is_running()
	controller.detach()
	if not disabled or not enabled or not follows_reload or not stdio_stopped:
		return _failure("Stdio must follow enablement and reloads, then stop when switching to HTTP.")

	var supervisor = CountingSupervisor.new()
	supervisor.set("_tool_loader_initialized", true)
	supervisor.set("_tool_loader_status", "no_visible_tools")
	supervisor.ensure_initialized()
	if not supervisor.register_calls.is_empty():
		return _failure("Tool loader supervisor should not force lazy recovery for legitimate no_visible_tools state.")

	supervisor.set("_tool_loader_status", "empty_registry")
	supervisor.ensure_initialized()
	if supervisor.register_calls.size() != 1:
		return _failure("Tool loader supervisor should force one lazy recovery for empty_registry state.")
	var recovery_call: Dictionary = supervisor.register_calls[0]
	if str(recovery_call.get("reason", "")) != "lazy_recover" or not bool(recovery_call.get("force_reload_scripts", false)):
		return _failure("Tool loader supervisor empty_registry recovery should use lazy_recover with force reload.")

	var fresh_supervisor = CountingSupervisor.new()
	fresh_supervisor.set("_tool_loader_initialized", false)
	fresh_supervisor.ensure_initialized()
	if fresh_supervisor.register_calls.size() != 1:
		return _failure("Tool loader supervisor should lazily initialize an uninitialized loader once.")
	var init_call: Dictionary = fresh_supervisor.register_calls[0]
	if str(init_call.get("reason", "")) != "lazy_initialize" or bool(init_call.get("force_reload_scripts", false)):
		return _failure("Tool loader supervisor lazy initialization should not force reload scripts.")

	var activity_registry := FakeActivityRegistry.new()
	var loader = ToolLoaderScript.new()
	loader.set_tool_activity_registry(activity_registry)
	supervisor.set("_tool_loader", loader)
	supervisor.tick(0.016)
	loader.tick_transport(0.016)
	if activity_registry.sweep_calls != 1:
		return _failure("HTTP and stdio must advance their shared loader only once per editor frame.")
	await _tree.process_frame
	var stopped = preload("res://addons/godot_dotnet_mcp/plugin/runtime/mcp_stdio_server.gd").new()
	stopped.initialize(loader, false)
	stopped.stop()
	await stopped._process(0.016)
	stopped.free()
	if activity_registry.sweep_calls != 1:
		return _failure("Stopped stdio must not tick the loader.")
	loader.tick_transport(0.016)
	if activity_registry.sweep_calls != 2:
		return _failure("Transport ticking must resume on the next frame.")
	loader.shutdown()
	var stdio_loader = ToolLoaderScript.new()
	stdio_loader.set_tool_activity_registry(activity_registry)
	stdio_loader.tick(0.016)
	if activity_registry.sweep_calls != 3:
		return _failure("Direct shared tool loader ticks should sweep stale tool activity records for stdio callers.")
	stdio_loader.shutdown()

	return {
		"name": "tool_loader_supervisor_contracts",
		"success": true,
		"error": "",
		"details": {
			"empty_registry_recovered": true,
			"no_visible_tools_preserved": true
		}
	}


func _failure(message: String) -> Dictionary:
	return {
		"name": "tool_loader_supervisor_contracts",
		"success": false,
		"error": message
	}
