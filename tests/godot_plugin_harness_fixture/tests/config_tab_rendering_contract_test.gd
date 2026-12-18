extends RefCounted

const ConfigPanelScene = preload("res://addons/godot_dotnet_mcp/ui/config_panel.tscn")

var _instance: VBoxContainer = null


class FakeLocalization extends RefCounted:
	var _texts := {
		"config_header": "Config",
		"config_header_desc": "Manage client configuration",
		"config_platform": "Platform",
		"config_scope_claude": "Scope",
		"config_section_desktop": "Desktop Clients",
		"config_section_desktop_desc": "Desktop client integrations",
		"cli_config": "CLI Clients",
		"cli_config_desc": "CLI client integrations",
		"scope_user": "User",
		"scope_project": "Project",
		"config_platform_desktop": "Desktop",
		"config_client_cursor": "Cursor",
		"config_client_install_status_label": "Install Status",
		"config_client_runtime_status_label": "Runtime Status",
		"config_client_entry_status_label": "Entry Status",
		"config_client_path_source_label": "Path Source",
		"config_file_path": "Config File",
		"config_client_action_apply": "Apply",
		"config_client_action_running": "Running...",
		"config_client_action_open_project": "Open Project",
		"config_client_action_choose_program_path": "Choose Program",
		"config_client_action_clear_custom_path": "Clear Path",
		"config_client_action_open_config_dir": "Open Config Dir",
		"config_client_action_open_config_file": "Open Config File",
		"btn_write_config": "Write Config",
		"btn_remove_plugin_config": "Remove Config",
		"btn_copy": "Copy"
	}

	func get_text(key: String) -> String:
		return str(_texts.get(key, key))


class Recorder extends RefCounted:
	var action_client_id := ""
	var write_client_id := ""
	var remove_client_id := ""
	var copied_text := ""

	func on_client_action(client_id: String) -> void:
		action_client_id = client_id

	func on_write(config_type: String, _filepath: String, _config: String, _client_name: String) -> void:
		write_client_id = config_type

	func on_remove(config_type: String, _filepath: String, _client_name: String) -> void:
		remove_client_id = config_type

	func on_copy(text: String, _source: String) -> void:
		copied_text = text


func run_case(tree: SceneTree) -> Dictionary:
	var source_guard := _verify_config_tab_uses_lightweight_client_card_signatures()
	if not source_guard.is_empty():
		return _failure(source_guard)

	_instance = ConfigPanelScene.instantiate() as VBoxContainer
	if _instance == null:
		return _failure("Config tab rendering test could not instantiate the config panel scene.")
	tree.root.add_child(_instance)
	await tree.process_frame

	var recorder = Recorder.new()
	_instance.config_client_action_requested.connect(Callable(recorder, "on_client_action"))
	_instance.config_write_requested.connect(Callable(recorder, "on_write"))
	_instance.config_remove_requested.connect(Callable(recorder, "on_remove"))
	_instance.copy_requested.connect(Callable(recorder, "on_copy"))

	var base_model := {
		"localization": FakeLocalization.new(),
		"editor_scale": 1.0,
		"current_config_platform": "cursor",
		"config_platforms": [
			{
				"id": "cursor",
				"group": "desktop",
				"name_key": "config_client_cursor",
				"display_name_key": "config_platform_desktop"
			}
		],
		"current_cli_scope": "user",
		"desktop_clients": [
			{
				"id": "cursor",
				"name_key": "config_client_cursor",
				"summary_text": "Desktop client summary",
				"install_status_text": "Installed to\nC:/Users/Test/AppData/Roaming/Cursor/User/mcp.json",
				"path": "C:/Users/Test/AppData/Roaming/Cursor/User/mcp.json",
				"content": "{\"mcpServers\":{}}",
				"guidance_text": "Capability: Full one-click config write and remove are available.",
				"primary_action_label_key": "config_client_action_apply",
				"primary_action_enabled": true,
				"writeable": true,
				"remove_supported": true,
				"remove_enabled": true
			}
		],
		"cli_clients": []
	}
	_instance.size = Vector2(0.0, 900.0)
	_instance.apply_model(base_model)
	await tree.process_frame

	var desktop_clients = _instance.get_node("Scroll/Margin/Content/DesktopCard/DesktopCardMargin/DesktopCardBody/DesktopClients") as VBoxContainer
	var cli_clients = _instance.get_node("Scroll/Margin/Content/CliCard/CliCardMargin/CliCardBody/CliClients") as VBoxContainer
	if desktop_clients == null or desktop_clients.get_child_count() != 1:
		return _failure("Config tab should render exactly one desktop client card for the selected platform.")
	if cli_clients == null or cli_clients.get_child_count() != 0:
		return _failure("Config tab should not create CLI client cards when the selected platform belongs to the desktop group.")

	var desktop_card = desktop_clients.get_child(0)
	var labels = desktop_card.find_children("*", "Label", true, false)
	if _find_label_containing(labels, "Installed to") == null or _find_label_containing(labels, "C:/Users/Test/AppData/Roaming/Cursor/User/mcp.json") == null:
		return _failure("Config tab should visibly render the concrete 'Installed to <path>' status for installed clients.")
	if _find_label_containing(labels, "Capability: Full one-click") == null:
		return _failure("Config tab should render presenter-provided capability guidance through the generic guidance text slot.")
	var action_grid = desktop_card.find_child("ClientActionGrid", true, false) as GridContainer
	if action_grid == null:
		return _failure("Config tab client card should expose the generated action button grid for responsive layout updates.")
	if action_grid.columns != 1:
		return _failure("Config tab action grid should start with one column while the initial layout width is zero.")
	_instance.call("_refresh_action_grid_columns", 720.0)
	action_grid = _find_action_grid(desktop_card)
	if action_grid == null:
		return _failure("Config tab client card should keep an action grid after refreshing responsive action columns.")
	if action_grid.columns != 2:
		return _failure("Config tab action grid should refresh to two columns after initial zero-width layout resolves.")
	_instance.call("_refresh_action_grid_columns", 320.0)
	action_grid = _find_action_grid(desktop_card)
	if action_grid == null or action_grid.columns != 1:
		return _failure("Config tab action grid should refresh back to one column when the resolved layout is narrow.")
	_instance.call("_refresh_action_grid_columns", 720.0)
	action_grid = _find_action_grid(desktop_card)

	var buttons = desktop_card.find_children("*", "Button", true, false)
	if buttons.size() < 4:
		return _failure("Config tab client card should render action buttons for apply/write/remove/copy.")

	var apply_button = _find_button(buttons, "Apply")
	var write_button = _find_button(buttons, "Write Config")
	var remove_button = _find_button(buttons, "Remove Config")
	var copy_button = _find_button(buttons, "Copy")
	if apply_button == null or write_button == null or remove_button == null or copy_button == null:
		return _failure("Config tab client card should expose stable action button labels after rendering.")

	apply_button.emit_signal("pressed")
	write_button.emit_signal("pressed")
	remove_button.emit_signal("pressed")
	copy_button.emit_signal("pressed")

	if recorder.action_client_id != "cursor":
		return _failure("Config tab should forward the primary client action through the original signal.")
	if recorder.write_client_id != "cursor":
		return _failure("Config tab should forward write actions through the original signal.")
	if recorder.remove_client_id != "cursor":
		return _failure("Config tab should forward remove actions through the original signal.")
	if recorder.copied_text != "{\"mcpServers\":{}}":
		return _failure("Config tab should forward copy actions through the original signal.")

	var content_panel := _find_content_panel_for_copy_button(copy_button)
	if content_panel == null:
		return _failure("Config tab copy button should be anchored inside the generated content panel.")
	var content_panel_ref: WeakRef = weakref(content_panel)
	var copy_button_ref: WeakRef = weakref(copy_button)
	_instance.call("_hide_content_copy_button_if_outside", content_panel_ref, copy_button_ref, true)
	if not copy_button.visible or copy_button.focus_mode != Control.FOCUS_ALL:
		return _failure("Config copy must remain visible and keyboard focusable outside the content panel.")
	_instance.call("_show_content_copy_button", copy_button_ref)
	if not copy_button.visible:
		return _failure("Config tab content copy button should become visible while the mouse hovers inside the content panel.")
	_instance.call("_show_content_copy_button", copy_button_ref)
	if not copy_button.visible:
		return _failure("Config tab content copy button should remain visible while hover state is refreshed.")
	_instance.call("_hide_content_copy_button_if_outside", content_panel_ref, copy_button_ref, true)
	if not copy_button.visible:
		return _failure("Config copy must remain discoverable after the pointer leaves.")
	if copy_button.mouse_filter != Control.MOUSE_FILTER_PASS:
		return _failure("Config tab content copy button should receive clicks without breaking parent hover state.")
	_instance.apply_model(base_model)
	await tree.process_frame
	await tree.process_frame
	var same_model_desktop_clients = _instance.get_node("Scroll/Margin/Content/DesktopCard/DesktopCardMargin/DesktopCardBody/DesktopClients") as VBoxContainer
	var same_model_copy_button = _find_button(same_model_desktop_clients.get_child(0).find_children("*", "Button", true, false), "Copy")
	if same_model_copy_button != copy_button:
		return _failure("Config tab should not rebuild client cards when the rendered model signature is unchanged.")
	_instance.call("_show_content_copy_button", copy_button_ref)
	var changed_model: Dictionary = base_model.duplicate(true)
	changed_model["desktop_clients"][0]["install_status_text"] = "Installed to\nC:/Users/Test/AppData/Roaming/Cursor/User/changed-mcp.json"
	_instance.apply_model(changed_model)
	await tree.process_frame
	await tree.process_frame
	var rebuilt_desktop_clients = _instance.get_node("Scroll/Margin/Content/DesktopCard/DesktopCardMargin/DesktopCardBody/DesktopClients") as VBoxContainer
	var rebuilt_copy_button = _find_button(rebuilt_desktop_clients.get_child(0).find_children("*", "Button", true, false), "Copy")
	if rebuilt_copy_button == null or rebuilt_copy_button == copy_button:
		return _failure("Config tab content copy button should be recreated only after a rendered model change.")
	var rebuilt_content_panel := _find_content_panel_for_copy_button(rebuilt_copy_button)
	if rebuilt_content_panel == null:
		return _failure("Config tab rebuilt copy button should stay anchored inside the generated content panel.")
	if not rebuilt_copy_button.visible:
		return _failure("Config tab content copy button should preserve hover visibility across a rendered model rebuild.")

	_instance.apply_model(base_model)
	await tree.process_frame
	await tree.process_frame
	var install_message_model: Dictionary = base_model.duplicate(true)
	install_message_model["desktop_clients"][0]["install_message_text"] = "Config installed by the MCP plugin."
	_instance.apply_model(install_message_model)
	await tree.process_frame
	await tree.process_frame
	var install_message_desktop_clients = _instance.get_node("Scroll/Margin/Content/DesktopCard/DesktopCardMargin/DesktopCardBody/DesktopClients") as VBoxContainer
	var install_message_labels = install_message_desktop_clients.get_child(0).find_children("*", "Label", true, false)
	if _find_label_containing(install_message_labels, "Config installed by the MCP plugin.") == null:
		return _failure("Config tab client-card signature should include install_message_text so visible install messages refresh.")

	var layout_model: Dictionary = base_model.duplicate(true)
	layout_model["desktop_clients"] = [
		{
			"id": "cursor",
			"name_key": "config_client_cursor",
			"summary_text": "Desktop layout summary",
			"primary_action_label_key": "config_client_action_apply",
			"primary_action_enabled": true,
			"launch_supported": true,
			"launch_action_label_key": "config_client_action_open_project",
			"launch_enabled": true,
			"path_pick_supported": true,
			"path_pick_action_label_key": "config_client_action_choose_program_path",
			"path_pick_enabled": true,
			"path_clear_supported": true,
			"path_clear_enabled": true,
			"open_config_dir_supported": true,
			"open_config_dir_enabled": true,
			"open_config_file_supported": true,
			"open_config_file_enabled": true
		}
	]
	_instance.apply_model(layout_model)
	await tree.process_frame
	await tree.process_frame
	var layout_desktop_clients = _instance.get_node("Scroll/Margin/Content/DesktopCard/DesktopCardMargin/DesktopCardBody/DesktopClients") as VBoxContainer
	var layout_action_grid := _find_action_grid(layout_desktop_clients.get_child(0))
	if layout_action_grid == null or layout_action_grid.get_child_count() != 6:
		return _failure("Config tab should render the six supported client actions in a tracked action grid.")
	_instance.call("_refresh_action_grid_columns", 520.0)
	layout_action_grid = _find_action_grid(layout_desktop_clients.get_child(0))
	if layout_action_grid == null or layout_action_grid.columns != 2:
		return _failure("Config tab should refresh a six-action grid to two columns after width is known.")
	_instance.call("_refresh_action_grid_columns", 320.0)
	layout_action_grid = _find_action_grid(layout_desktop_clients.get_child(0))
	if layout_action_grid == null or layout_action_grid.columns != 1:
		return _failure("Config tab should refresh client action grids to one column after a narrow resize without changing selection.")

	var busy_model: Dictionary = base_model.duplicate(true)
	busy_model["desktop_clients"] = [
		{
			"id": "cursor",
			"name_key": "config_client_cursor",
			"summary_text": "Desktop busy summary",
			"primary_action_label_key": "config_client_action_running",
			"primary_action_enabled": false,
			"primary_action_busy": true,
			"action_status_text": "Running Cursor setup command..."
		}
	]
	_instance.apply_model(busy_model)
	await tree.process_frame
	await tree.process_frame
	var busy_desktop_clients = _instance.get_node("Scroll/Margin/Content/DesktopCard/DesktopCardMargin/DesktopCardBody/DesktopClients") as VBoxContainer
	var busy_labels = busy_desktop_clients.get_child(0).find_children("*", "Label", true, false)
	if _find_label_containing(busy_labels, "Running Cursor setup command...") == null:
		return _failure("Config tab should show in-progress action status while one-click CLI setup runs asynchronously.")
	var busy_button = _find_button(busy_desktop_clients.get_child(0).find_children("*", "Button", true, false), "Running...")
	if busy_button == null or not busy_button.disabled:
		return _failure("Config tab should disable the primary action button while one-click CLI setup is running.")

	return {
		"name": "config_tab_rendering_contracts",
		"success": true,
		"error": "",
		"details": {
			"desktop_card_count": desktop_clients.get_child_count(),
			"button_count": buttons.size()
		}
	}


func cleanup_case(tree: SceneTree) -> void:
	if _instance != null and is_instance_valid(_instance):
		_instance.queue_free()
	_instance = null
	await tree.process_frame
	await tree.process_frame


func _find_button(buttons: Array, text: String) -> Button:
	for button_variant in buttons:
		var button = button_variant as Button
		if button != null and (button.text == text or button.tooltip_text == text):
			return button
	return null


func _find_content_panel_for_copy_button(button: Button) -> PanelContainer:
	var parent := button.get_parent()
	while parent != null:
		var panel := parent as PanelContainer
		if panel != null:
			return panel
		parent = parent.get_parent()
	return null


func _find_label_containing(labels: Array, text: String) -> Label:
	for label_variant in labels:
		var label = label_variant as Label
		if label != null and label.text.find(text) != -1:
			return label
	return null


func _find_action_grid(root: Node) -> GridContainer:
	for grid_variant in root.find_children("ClientActionGrid", "GridContainer", true, false):
		var grid = grid_variant as GridContainer
		if grid != null and bool(grid.get_meta("is_client_action_grid", false)):
			return grid
	return null


func _verify_config_tab_uses_lightweight_client_card_signatures() -> String:
	var source := FileAccess.get_file_as_string("res://addons/godot_dotnet_mcp/ui/config_tab.gd")
	if source.is_empty():
		return "Config tab source should be readable for rendering contract guards."
	var signature_start := source.find("func _make_client_cards_signature")
	var info_block_start := source.find("func _create_info_block")
	if signature_start == -1 or info_block_start == -1 or info_block_start <= signature_start:
		return "Config tab should keep client-card signature helpers before info-block rendering."
	var signature_section := source.substr(signature_start, info_block_start - signature_start)
	if signature_section.find("JSON.stringify") != -1:
		return "Config tab client-card signatures should avoid JSON serialization on refresh paths."
	for required in [
		"func _signature_value",
		"func _signature_scalar",
		"return \"\\n\".join(parts)",
		"return \"|\".join(parts)"
	]:
		if signature_section.find(required) == -1:
			return "Config tab client-card signatures should use lightweight deterministic string parts: %s" % required
	return ""


func _failure(message: String) -> Dictionary:
	return {
		"name": "config_tab_rendering_contracts",
		"success": false,
		"error": message
	}
