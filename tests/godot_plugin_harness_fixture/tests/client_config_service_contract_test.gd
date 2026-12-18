extends RefCounted

# {"name": "client_config_service_contracts"}

const ClientConfigServiceScript = preload("res://addons/godot_dotnet_mcp/plugin/config/client_config_service.gd")


func run_case(_tree: SceneTree) -> Dictionary:
	var service = ClientConfigServiceScript.new()
	if not service._build_cli_invocation("client.cmd", PackedStringArray(["a&b"])).is_empty():
		return _failure("Batch shims must reject shell control characters before execution.")
	if service._build_cli_invocation("client.cmd", PackedStringArray(["mcp", "add", "http://127.0.0.1:3000/mcp"])).is_empty():
		return _failure("Ordinary MCP registration arguments must work with batch shims.")

	var truncated := str(service.call("_limit_cli_output", "A".repeat(70 * 1024)))
	if str(truncated).length() >= 70 * 1024:
		return _failure("Client config service should cap captured CLI output.")
	if not str(truncated).contains("output truncated after"):
		return _failure("Client config service should explain when CLI output is truncated.")

	var source := FileAccess.get_file_as_string("res://addons/godot_dotnet_mcp/plugin/config/client_config_service.gd")
	for required in [
		"CLI_COMMAND_TIMEOUT_MSEC",
		"CLI_COMMAND_OUTPUT_LIMIT_BYTES",
		"AsyncProcessRunner",
		"timed_out",
		"_limit_cli_output"
	]:
		if source.find(required) == -1:
			return _failure("Client config service process guard missing required marker: %s" % required)
	if source.contains("OS.execute(") or source.contains("OS.delay_msec("):
		return _failure("Client configuration must not synchronously wait for subprocesses on the editor thread.")
	if source.find("await _process_runner.run_async") == -1:
		return _failure("Client configuration subprocesses must use the bounded asynchronous runner.")

	return {
		"name": "client_config_service_contracts",
		"success": true,
		"error": "",
		"details": {
			"truncated_length": str(truncated).length()
		}
	}


func _failure(message: String) -> Dictionary:
	return {
		"name": "client_config_service_contracts",
		"success": false,
		"error": message
	}
