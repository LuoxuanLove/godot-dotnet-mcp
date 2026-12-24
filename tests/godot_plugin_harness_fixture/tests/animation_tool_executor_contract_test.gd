extends RefCounted

const AnimationExecutorScript = preload("res://addons/godot_dotnet_mcp/tools/animation/executor.gd")

var _scene_root: Node2D = null


func run_case(tree: SceneTree) -> Dictionary:
	var executor = AnimationExecutorScript.new()
	_scene_root = _build_scene_fixture(tree)
	executor.configure_context({"scene_root": _scene_root})

	var executor_tools: Array[Dictionary] = executor.get_tools()
	if executor_tools.size() != 8:
		return _failure("Animation executor should expose 8 tool definitions after the split.")
	if ResourceLoader.exists("res://addons/godot_dotnet_mcp/tools/animation_tools.gd"):
		return _failure("animation_tools.gd should be removed once the split executor becomes the only stable entry.")
	if FileAccess.file_exists("res://addons/godot_dotnet_mcp/tools/animation_tools.gd.uid"):
		return _failure("animation_tools.gd.uid should be removed with the legacy animation monolith.")

	var expected_names := ["player", "animation", "track", "tween", "animation_tree", "state_machine", "blend_space", "blend_tree"]
	var actual_names: Array[String] = []
	for tool_def in executor_tools:
		actual_names.append(str(tool_def.get("name", "")))
		if tool_def.get("name") == "track":
			var fields: Dictionary = tool_def.inputSchema.properties
			if fields.get("key", {}).get("type") != "integer" or fields.get("args", {}).get("type") != "array":
				return _failure("Track schema must expose key indices and method arguments.")
	for expected_name in expected_names:
		if not actual_names.has(expected_name):
			return _failure("Animation executor is missing tool definition '%s'." % expected_name)

	var list_result: Dictionary = executor.execute("player", {"action": "list", "path": "Player"})
	if not bool(list_result.get("success", false)):
		return _failure("Animation player list failed through the split player service.")

	var create_anim_result: Dictionary = executor.execute("animation", {
		"action": "create",
		"path": "Player",
		"name": "run",
		"length": 0.5
	})
	if not bool(create_anim_result.get("success", false)):
		return _failure("Animation create failed through the split animation service.")

	var player := _scene_root.get_node("Player") as AnimationPlayer
	var idle_animation := player.get_animation("idle")
	var initial_count := idle_animation.get_track_count()
	for valid in [":position", "Sprite:position:x"]:
		var added: Dictionary = executor.execute("track", {
			"action": "add_property_track", "path": "Player", "animation": "idle", "node_path": valid
		})
		if not added.get("success", false) or idle_animation.get_track_count() != initial_count + 1:
			return _failure("Expected a valid property track for " + valid)
		if idle_animation.track_get_path(initial_count) != NodePath(valid):
			return _failure("Stored property path differs from " + valid)
		idle_animation.remove_track(initial_count)
	for invalid in ["Sprite", "Sprite:", "Sprite:  ", "Sprite::x", "Sprite:position:"]:
		var rejected: Dictionary = executor.execute("track", {
			"action": "add_property_track", "path": "Player", "animation": "idle", "node_path": invalid
		})
		if rejected.get("success", true) or idle_animation.get_track_count() != initial_count:
			return _failure("Malformed property paths must leave the animation intact.")
	var add_track_result: Dictionary = executor.execute("track", {
		"action": "add_property_track",
		"path": "Player",
		"animation": "idle",
		"node_path": "Sprite:position"
	})
	if not bool(add_track_result.get("success", false)):
		return _failure("Animation track creation failed through the split track service.")
	var property_track_index := int(add_track_result.get("data", {}).get("track", -1))

	var add_key_result: Dictionary = executor.execute("track", {
		"action": "add_key",
		"path": "Player",
		"animation": "idle",
		"track": property_track_index,
		"time": 0.25,
		"value": {"x": 8.0, "y": 16.0}
	})
	if not bool(add_key_result.get("success", false)):
		return _failure("Animation track add_key failed through the split track service.")
	var property_key_index := int(add_key_result.get("data", {}).get("key", -1))
	var property_key_value = idle_animation.track_get_key_value(property_track_index, property_key_index)
	if not property_key_value is Vector2:
		return _failure("Animation property track JSON key should be converted to Vector2.")

	var remove_key_result: Dictionary = executor.execute("track", {
		"action": "remove_key",
		"path": "Player",
		"animation": "idle",
		"track": property_track_index,
		"key": property_key_index
	})
	if not bool(remove_key_result.get("success", false)):
		return _failure("Animation track remove_key failed through the split track service.")

	var add_method_track_result: Dictionary = executor.execute("track", {
		"action": "add_method_track",
		"path": "Player",
		"animation": "idle",
		"node_path": "Sprite"
	})
	if not bool(add_method_track_result.get("success", false)):
		return _failure("Animation method track creation failed through the split track service.")
	var method_track_index := int(add_method_track_result.get("data", {}).get("track", -1))
	var add_method_key_result: Dictionary = executor.execute("track", {
		"action": "add_key",
		"path": "Player",
		"animation": "idle",
		"track": method_track_index,
		"time": 0.5,
		"method": "set_visible",
		"args": [true]
	})
	if not bool(add_method_key_result.get("success", false)):
		return _failure("Animation method track add_key failed through the split track service.")
	var method_key_value = idle_animation.track_get_key_value(
		method_track_index,
		int(add_method_key_result.get("data", {}).get("key", -1))
	)
	if not method_key_value is Dictionary or str(method_key_value.get("method", "")) != "set_visible" or method_key_value.get("args") != [true]:
		return _failure("Animation method track key should preserve method call data.")
	var invalid_call := {"method": "set_visible", "args": "bad"}
	var bad_name: Dictionary = executor.execute("track", {
		"action": "add_key", "path": "Player", "animation": "idle", "track": method_track_index,
		"time": idle_animation.track_get_key_time(method_track_index, 0), "method": 123, "args": []
	})
	if bad_name.get("success", true) or idle_animation.track_get_key_count(method_track_index) != 1 or idle_animation.track_get_key_value(method_track_index, 0) != method_key_value:
		return _failure("Numeric method names must not overwrite an existing key.")
	for payload in [invalid_call, JSON.stringify(invalid_call), {"method": "", "args": []}]:
		var rejected_call: Dictionary = executor.execute("track", {
			"action": "add_key", "path": "Player", "animation": "idle", "track": method_track_index,
			"time": idle_animation.track_get_key_time(method_track_index, 0), "value": payload
		})
		if rejected_call.get("success", true) or idle_animation.track_get_key_count(method_track_index) != 1:
			return _failure("Malformed method keys must be rejected before insertion.")
		if idle_animation.track_get_key_value(method_track_index, 0) != method_key_value:
			return _failure("Rejected input must preserve the existing method key.")

	var list_tracks_result: Dictionary = executor.execute("track", {
		"action": "list",
		"path": "Player",
		"animation": "idle"
	})
	if not bool(list_tracks_result.get("success", false)):
		return _failure("Animation track list failed through the split track service.")
	if int(list_tracks_result.get("data", {}).get("count", 0)) < 2:
		return _failure("Animation track list should include property and method tracks.")

	var remove_method_track_result: Dictionary = executor.execute("track", {
		"action": "remove_track",
		"path": "Player",
		"animation": "idle",
		"track": method_track_index
	})
	if not bool(remove_method_track_result.get("success", false)):
		return _failure("Animation method track removal failed through the split track service.")

	var tween_info_result: Dictionary = executor.execute("tween", {"action": "info"})
	if not bool(tween_info_result.get("success", false)):
		return _failure("Tween info failed through the split tween service.")

	var state_tree_result: Dictionary = executor.execute("animation_tree", {
		"action": "create",
		"path": ".",
		"name": "StateTree",
		"root_type": "state_machine"
	})
	if not bool(state_tree_result.get("success", false)):
		return _failure("AnimationTree create failed through the split animation_tree service.")

	var set_player_result: Dictionary = executor.execute("animation_tree", {
		"action": "set_player",
		"path": "StateTree",
		"player": "Player"
	})
	if not bool(set_player_result.get("success", false)):
		return _failure("AnimationTree set_player failed through the split animation_tree service.")

	var add_state_result: Dictionary = executor.execute("state_machine", {
		"action": "add_state",
		"path": "StateTree",
		"state": "idle",
		"animation": "idle"
	})
	if not bool(add_state_result.get("success", false)):
		return _failure("State machine add_state failed through the split state_machine service.")

	var blend_space_tree_result: Dictionary = executor.execute("animation_tree", {
		"action": "create",
		"path": ".",
		"name": "BlendSpaceTree",
		"root_type": "blend_space_1d"
	})
	if not bool(blend_space_tree_result.get("success", false)):
		return _failure("Blend space tree creation failed.")

	var add_point_result: Dictionary = executor.execute("blend_space", {
		"action": "add_point",
		"path": "BlendSpaceTree",
		"animation": "idle",
		"position": 0.0
	})
	if not bool(add_point_result.get("success", false)):
		return _failure("Blend space add_point failed through the split blend_space service.")

	var blend_tree_result: Dictionary = executor.execute("animation_tree", {
		"action": "create",
		"path": ".",
		"name": "BlendTreeGraph",
		"root_type": "blend_tree"
	})
	if not bool(blend_tree_result.get("success", false)):
		return _failure("Blend tree AnimationTree creation failed.")

	var add_node_result: Dictionary = executor.execute("blend_tree", {
		"action": "add_node",
		"path": "BlendTreeGraph",
		"name": "idle_node",
		"type": "animation",
		"animation": "idle"
	})
	if not bool(add_node_result.get("success", false)):
		return _failure("Blend tree add_node failed through the split blend_tree service.")

	return {
		"name": "animation_tool_executor_contracts",
		"success": true,
		"error": "",
		"details": {
			"tool_count": executor_tools.size(),
			"animation_count": int(list_result.get("data", {}).get("count", 0)),
			"state_tree_path": str(state_tree_result.get("data", {}).get("path", "")),
			"blend_tree_path": str(blend_tree_result.get("data", {}).get("path", ""))
		}
	}


func cleanup_case(tree: SceneTree) -> void:
	if _scene_root != null:
		if _scene_root.get_parent() != null:
			_scene_root.get_parent().remove_child(_scene_root)
		_scene_root.queue_free()
		_scene_root = null
		await tree.process_frame


func _build_scene_fixture(tree: SceneTree) -> Node2D:
	var root := Node2D.new()
	root.name = "AnimationToolExecutorContracts"

	var sprite := Node2D.new()
	sprite.name = "Sprite"
	root.add_child(sprite)
	sprite.owner = root

	var player := AnimationPlayer.new()
	player.name = "Player"
	root.add_child(player)
	player.owner = root

	var library := AnimationLibrary.new()
	var idle := Animation.new()
	idle.length = 1.0
	library.add_animation("idle", idle)
	player.add_animation_library("", library)

	tree.root.add_child(root)
	return root


func _failure(message: String) -> Dictionary:
	return {
		"name": "animation_tool_executor_contracts",
		"success": false,
		"error": message
	}
