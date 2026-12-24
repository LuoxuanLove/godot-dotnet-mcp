@tool
extends EditorPlugin


func _enter_tree() -> void:
	var entry = load("res://addons/godot_dotnet_mcp/plugin.gd")
	if entry == null or not entry.can_instantiate() or entry.get_instance_base_type() != &"EditorPlugin":
		push_error("Could not load the MCP EditorPlugin entry point.")
		return
	print("MCP_GODOT48_ENTRY_OK")
