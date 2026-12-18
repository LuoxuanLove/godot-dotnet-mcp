extends RefCounted

const MCPDockScene = preload("res://addons/godot_dotnet_mcp/ui/mcp_dock.tscn")
const LocaleDe = preload("res://addons/godot_dotnet_mcp/localization/locale_de.gd")

var _instance: VBoxContainer = null


class FakeLocalization extends RefCounted:
	var overrides: Dictionary = {}

	const TEXTS := {
		"title": "Godot .NET MCP",
		"status_running": "Running",
		"status_stopped": "Stopped",
		"tab_server": "Home",
		"tab_tools": "Tools",
		"tab_resources": "Resources",
		"tab_prompts": "Prompts",
		"tab_config": "Config",
		"tab_settings": "Settings",
		"mcp_resources_title": "Resources",
		"mcp_resources_description": "Browse context resources.",
		"mcp_resources_counts": "Resources: %d | Templates: %d",
		"mcp_prompts_title": "Prompts",
		"mcp_prompts_description": "Browse workflows.",
		"mcp_prompts_counts": "Prompts: %d",
		"mcp_catalog_resources": "Resources",
		"mcp_catalog_resource_templates": "Resource Templates",
		"mcp_catalog_prompts": "Prompts",
		"mcp_catalog_empty": "No entries",
		"mcp_catalog_copy_id": "Copy ID",
		"mcp_catalog_kind": "Kind",
		"mcp_catalog_mime_type": "MIME",
		"mcp_catalog_arguments": "Arguments",
		"tools_enabled": "Tools: %d/%d enabled",
		"settings_general_title": "General",
		"settings_updates_title": "Updates",
		"settings_updates_description": "Discover safe update refs",
		"settings_update_source_label": "Update Source:",
		"settings_update_custom_branch": "Branch:",
		"settings_update_release_tag": "Tag:",
		"settings_update_check": "Check",
		"settings_update_prepare": "Prepare",
		"settings_update_apply": "Sync",
		"settings_update_refresh_list": "Refresh List",
		"settings_update_one_click": "One-click Update",
		"settings_update_remote_url": "Remote URL:",
		"settings_update_current_branch": "Current Branch:",
		"settings_update_current_version": "Current Version:",
		"settings_update_channel_stable": "Release",
		"settings_update_channel_development": "Development",
		"settings_update_col_version": "Version ID",
		"settings_update_col_message": "Update",
		"settings_update_col_date": "Date",
		"settings_update_col_current": "Current",
		"settings_update_col_action": "Action",
		"settings_update_current_marker": "Current",
		"settings_update_switch": "Switch",
		"settings_update_last_trigger": "Last trigger:",
		"settings_update_last_refresh": "Last refresh:",
		"settings_update_rate_limit_reset": "Rate limit resets:",
		"settings_update_sync_loading": "Syncing",
		"settings_update_sync_refreshing_editor": "Refreshing editor",
		"settings_update_sync_success": "Synced",
		"settings_update_sync_error": "Sync failed",
		"settings_update_source_latest_dev": "Latest dev",
		"settings_update_source_custom_branch": "Custom branch",
		"settings_update_source_latest_stable": "Latest stable release",
		"settings_update_source_latest_release": "Latest release",
		"settings_update_source_release_tag": "Release tag",
		"settings_current_version": "Current version:",
		"settings_current_source": "Plugin Path:",
		"settings_current_commit": "Commit:",
		"settings_update_unavailable": "Unavailable",
		"settings_update_commit_unrecorded": "unrecorded",
		"settings_update_branch_unavailable": "No branches",
		"settings_update_release_unavailable": "No releases",
		"settings_update_refs_idle": "Select an update mode to discover branches, releases, and tags.",
		"settings_update_refs_loading": "Loading refs",
		"settings_update_refs_success": "Refs loaded",
		"settings_update_refs_error": "Refs failed",
		"settings_update_selected_target": "Selected target:",
		"settings_update_compare_summary": "Current plugin %s [%s] -> selected target %s [%s], commit difference: %s.",
		"settings_update_compare_difference": "current ahead %d / target ahead %d",
		"settings_update_compare_loading": "checking...",
		"settings_update_compare_deferred": "verified on update",
		"port": "Port:",
		"log_level": "Log Level:",
		"language": "Language:",
		"log_level_debug": "Debug",
		"log_level_info": "Info"
	}

	func get_text(key: String) -> String:
		return str(overrides.get(key, TEXTS.get(key, key)))

	func get_available_language_codes() -> Array:
		return ["en"]

	func get_language_display_name(language_code: String, _current_language: String) -> String:
		return language_code


class Recorder extends RefCounted:
	var port := 0
	var update_source := ""
	var update_custom_branch := ""
	var update_interaction_refresh_count := 0
	var update_check_count := 0
	var update_apply_count := 0
	var update_compare_kind := ""
	var update_compare_ref := ""
	var update_compare_commit := ""
	var update_switch_kind := ""
	var update_switch_ref := ""
	var update_switch_commit := ""

	func on_port_changed(value: int) -> void:
		port = value

	func on_update_source_changed(value: String) -> void:
		update_source = value

	func on_update_custom_branch_changed(value: String) -> void:
		update_custom_branch = value

	func on_update_interaction_refresh_requested() -> void:
		update_interaction_refresh_count += 1

	func on_update_check_requested() -> void:
		update_check_count += 1

	func on_update_apply_requested() -> void:
		update_apply_count += 1

	func on_update_compare_target_selected(kind: String, target_ref: String, target_commit: String) -> void:
		update_compare_kind = kind
		update_compare_ref = target_ref
		update_compare_commit = target_commit

	func on_update_switch_requested(kind: String, target_ref: String, target_commit: String) -> void:
		update_switch_kind = kind
		update_switch_ref = target_ref
		update_switch_commit = target_commit


func run_case(tree: SceneTree) -> Dictionary:
	var source_guard := _assert_dock_applies_visible_tabs_only()
	if not source_guard.is_empty():
		return _failure(source_guard)
	_instance = MCPDockScene.instantiate() as VBoxContainer
	if _instance == null:
		return _failure("MCP Dock scene should instantiate for Settings tab contract.")
	tree.root.add_child(_instance)
	await tree.process_frame

	var tab_container := _instance.get_node("TabContainer") as TabContainer
	if tab_container == null or tab_container.get_tab_count() != 6:
		return _failure("MCP Dock should create Home, Tools, Resources, Prompts, Config, and Settings tabs.")
	if tab_container.get_tab_control(2).name != "ResourcesTab" or tab_container.get_tab_control(3).name != "PromptsTab" or tab_container.get_tab_control(4).name != "ConfigTab" or tab_container.get_tab_control(5).name != "SettingsTab":
		return _failure("MCP Dock should preserve Resources/Prompts before Config and Settings before localization applies.")
	var server_tab := tab_container.get_tab_control(0)
	if server_tab == null or server_tab.find_child("SettingsCard", true, false) != null:
		return _failure("Home tab should not keep persistent SettingsCard controls.")
	_instance.size = Vector2(280, 700)
	_instance.call("_apply_tab_titles", {"localization": FakeLocalization.new()})
	await tree.process_frame
	await tree.process_frame
	_instance.call("_update_navigation_layout")
	var selector := _instance.get_node("PageSelector") as OptionButton
	if not selector.visible or tab_container.tabs_visible or selector.item_count != 6:
		return _failure("A narrow Dock must expose all six pages through its native selector.")
	var page_popup := selector.get_popup()
	page_popup.popup(Rect2i(0, 0, 200, 180))
	page_popup.set_focused_item(3)
	_instance.apply_model({"localization": FakeLocalization.new(), "editor_scale": 1.0, "current_tab": 0, "stats": {"requests_total": 1}})
	if not page_popup.visible or page_popup.get_focused_item() != 3:
		return _failure("A same-title model refresh must preserve keyboard focus in the open page selector.")
	page_popup.hide()
	selector.grab_focus()
	_instance.size = Vector2(1200, 700)
	await tree.process_frame
	await tree.process_frame
	_instance.call("_update_navigation_layout")
	if selector.visible or not tab_container.tabs_visible:
		return _failure("Wide Docks must restore the ordinary native tab bar.")
	if not tab_container.get_tab_bar().has_focus():
		return _failure("Expanding compact navigation must transfer its keyboard focus to the tab bar.")
	var tab_background := StyleBoxEmpty.new()
	tab_background.content_margin_left = 35
	tab_background.content_margin_right = 55
	tab_container.add_theme_stylebox_override("tabbar_background", tab_background)
	tab_container.add_theme_constant_override("side_margin", 30)
	var tab_bar := tab_container.get_tab_bar()
	tab_bar.add_theme_constant_override("tab_separation", 7)
	for navigation_width in [280, 420, 560, 700, 900, 1200]:
		_instance.size = Vector2(navigation_width, 700)
		await tree.process_frame
		await tree.process_frame
		if tab_container.tabs_visible and (tab_bar.get_offset_buttons_visible() or tab_bar.get_tab_offset() != 0):
			return _failure("Expanded navigation must display every tab under themed margins and separation.")
		if selector.visible == tab_container.tabs_visible:
			return _failure("Exactly one native page navigation control must be visible after resizing.")
	tab_container.remove_theme_stylebox_override("tabbar_background")
	tab_container.remove_theme_constant_override("side_margin")
	tab_bar.remove_theme_constant_override("tab_separation")
	tab_bar.grab_focus()
	_instance.size = Vector2(280, 700)
	await tree.process_frame
	await tree.process_frame
	_instance.call("_update_navigation_layout")
	if not selector.has_focus():
		return _failure("Shrinking expanded navigation must transfer its keyboard focus to the selector.")
	selector.item_selected.emit(2)
	if tab_container.current_tab != 2:
		return _failure("The compact page selector must activate the selected tab.")
	tab_container.current_tab = 0
	if selector.selected != 0:
		return _failure("Tab changes must update the compact page selector.")
	if tab_container.get_tab_control(1).has_method("apply_model") or tab_container.get_tab_control(5).has_method("apply_model"):
		return _failure("MCP Dock should lazy-load heavy non-Home tabs instead of instantiating them during startup.")
	tab_container.current_tab = 2
	await tree.process_frame
	if tab_container.get_tab_control(2) == null or not tab_container.get_tab_control(2).has_method("apply_model"):
		return _failure("MCP Dock should instantiate Resources only when the Resources tab becomes visible.")
	if tab_container.get_tab_control(1).has_method("apply_model") or tab_container.get_tab_control(3).has_method("apply_model"):
		return _failure("MCP Dock should not instantiate sibling heavy tabs when Resources becomes visible.")
	tab_container.current_tab = 3
	await tree.process_frame
	if tab_container.get_tab_control(3) == null or not tab_container.get_tab_control(3).has_method("apply_model"):
		return _failure("MCP Dock should instantiate Prompts only when the Prompts tab becomes visible.")
	tab_container.current_tab = 1
	await tree.process_frame
	if tab_container.get_tab_control(1) == null or not tab_container.get_tab_control(1).has_method("apply_model"):
		return _failure("MCP Dock should instantiate Tools only when the Tools tab becomes visible.")
	if tab_container.get_tab_control(4).has_method("apply_model") or tab_container.get_tab_control(5).has_method("apply_model"):
		return _failure("MCP Dock should keep Config and Settings unloaded until those tabs are visible or targeted.")

	var recorder := Recorder.new()
	_instance.port_changed.connect(Callable(recorder, "on_port_changed"))
	_instance.update_source_changed.connect(Callable(recorder, "on_update_source_changed"))
	_instance.update_custom_branch_changed.connect(Callable(recorder, "on_update_custom_branch_changed"))
	_instance.update_interaction_refresh_requested.connect(Callable(recorder, "on_update_interaction_refresh_requested"))
	_instance.update_check_requested.connect(Callable(recorder, "on_update_check_requested"))
	_instance.update_apply_requested.connect(Callable(recorder, "on_update_apply_requested"))
	_instance.update_compare_target_selected.connect(Callable(recorder, "on_update_compare_target_selected"))
	_instance.update_switch_requested.connect(Callable(recorder, "on_update_switch_requested"))
	_instance.apply_model({
		"localization": FakeLocalization.new(),
		"editor_scale": 1.0,
		"current_tab": 5,
		"is_running": false,
		"settings": {"port": 3100, "update_source": "custom_branch", "update_custom_branch": "dev", "update_release_tag": "v1.0.0"},
		"current_log_level": "info",
		"current_language": "en",
		"log_levels": ["debug", "info"],
		"update_refs_branches": ["dev", "feature/dock"],
		"update_refs_releases": ["v1.0.0", "v2.0.0"],
		"update_refs_state": "success",
		"update_refs_commits": {"dev": "1234567890abcdef"},
		"update_refs_versions": {"dev": "1.4.0"},
		"update_refs_branch_commit_rows": {
			"dev": [
				{"kind": "branch", "ref": "dev", "commit": "1234567890abcdef", "title": "Dock update", "date": "2026-07-04T12:00:00Z"},
				{"kind": "branch", "ref": "dev", "commit": "fedcba9876543210", "title": "Older dock update", "date": "2026-07-03T12:00:00Z"}
			]
		},
		"update_compare_state": "success",
		"update_compare_ahead_by": 1,
		"update_compare_behind_by": 0,
		"update_sync_state": "success",
		"update_sync_status": "Synced dev.",
		"plugin_version": "1.0.1",
		"plugin_freshness": {"sync": {"source_git_commit": "abcdef123456"}}
	})
	await tree.process_frame
	if tab_container.get_tab_title(0) != "Home" or tab_container.get_tab_title(2) != "Resources" or tab_container.get_tab_title(3) != "Prompts" or tab_container.get_tab_title(4) != "Config" or tab_container.get_tab_title(5) != "Settings":
		return _failure("MCP Dock should localize all six tab titles, including Resources and Prompts.")
	if tab_container.current_tab != 5:
		return _failure("MCP Dock should apply Settings tab model at tab index 5.")
	if tab_container.get_tab_control(5) == null or not tab_container.get_tab_control(5).has_method("apply_model"):
		return _failure("MCP Dock should instantiate the Settings tab when it becomes the active model target.")

	var port_spin := tab_container.get_tab_control(5).find_child("PortSpin", true, false) as SpinBox
	if port_spin == null or int(port_spin.value) != 3100:
		return _failure("Settings tab should receive the Dock model at index 5.")
	port_spin.value = 3200
	if recorder.port != 3200:
		return _failure("Settings tab port changes should route through the existing Dock port_changed signal.")
	var stable_channel_button := tab_container.get_tab_control(5).find_child("StableChannelButton", true, false) as Button
	var development_channel_button := tab_container.get_tab_control(5).find_child("DevelopmentChannelButton", true, false) as Button
	var custom_branch_row := tab_container.get_tab_control(5).find_child("CustomBranchRow", true, false) as GridContainer
	var custom_branch_value := tab_container.get_tab_control(5).find_child("CustomBranchValue", true, false) as OptionButton
	var stable_version_tree := tab_container.get_tab_control(5).find_child("StableVersionTree", true, false) as Tree
	var development_version_tree := tab_container.get_tab_control(5).find_child("DevelopmentVersionTree", true, false) as Tree
	var check_button := tab_container.get_tab_control(5).find_child("CheckButton", true, false) as Button
	var prepare_button := tab_container.get_tab_control(5).find_child("PrepareButton", true, false) as Button
	var apply_button := tab_container.get_tab_control(5).find_child("ApplyButton", true, false) as Button
	if stable_channel_button == null or development_channel_button == null or custom_branch_value == null or stable_version_tree == null or development_version_tree == null or check_button == null or prepare_button == null or apply_button == null:
		return _failure("Settings tab update controls should exist in the Settings tab.")
	if stable_channel_button.text != "Release" or development_channel_button.text != "Development" or not development_channel_button.button_pressed or stable_channel_button.button_pressed:
		return _failure("Settings tab should expose independent Release and Development source controls.")
	if tab_container.get_tab_control(5).find_child("SourceOption", true, false) != null:
		return _failure("Settings tab should not expose the removed update source selector.")
	if custom_branch_value.get_item_count() < 2 or str(custom_branch_value.get_item_metadata(0)) != "dev" or str(custom_branch_value.get_item_metadata(custom_branch_value.selected)) != "dev":
		return _failure("Settings tab should keep dev first in the custom branch selector after Dock projection.")
	if custom_branch_row == null or not custom_branch_row.visible or tab_container.get_tab_control(5).find_child("ReleaseTagRow", true, false) != null:
		return _failure("Settings tab should show only the branch target row for custom branch update sources.")
	if tab_container.get_tab_control(5).find_child("ReleaseTagValue", true, false) != null or tab_container.get_tab_control(5).find_child("CustomBranchValue", true, false) is LineEdit:
		return _failure("Settings tab update refs should not use manual LineEdit controls.")
	if not stable_version_tree.visible or stable_version_tree.get_root() == null or stable_version_tree.get_root().get_first_child() == null or not development_version_tree.visible or development_version_tree.get_root() == null or development_version_tree.get_root().get_first_child() == null:
		return _failure("Settings tab should show stable and development rows simultaneously.")
	if stable_version_tree.select_mode != Tree.SELECT_ROW or development_version_tree.select_mode != Tree.SELECT_ROW:
		return _failure("Settings tab should highlight selected version rows instead of individual cells.")
	if not check_button.visible or check_button.disabled or check_button.text != "Refresh List":
		return _failure("Settings tab Refresh List should be visible and enabled because refs refresh is manual.")
	if prepare_button.visible or not prepare_button.disabled or not prepare_button.text.is_empty():
		return _failure("Settings tab Prepare should remain hidden, disabled, and label-free after Dock projection.")
	if apply_button.text != "One-click Update":
		return _failure("Settings tab should render the one-click update action after Dock projection.")
	if apply_button.disabled:
		return _failure("Settings tab Sync should be enabled for selected branch targets.")
	var labels := tab_container.get_tab_control(5).find_children("*", "Label", true, false)
	if _find_label_containing(labels, "Select an update mode") != null:
		return _failure("Settings tab should normalize stale automatic discovery status copy after Dock projection.")
	if _find_label_containing(labels, "Current Version:") == null or _find_label_containing(labels, "1.0.1 (abcdef1)") == null:
		return _failure("Settings tab should display the compact update summary after Dock projection.")
	if _find_label_containing(labels, "Synced dev.") == null or tab_container.get_tab_control(5).find_child("DetailsButton", true, false) != null or tab_container.get_tab_control(5).find_child("DetailsPanel", true, false) != null:
		return _failure("Settings tab should keep completed sync status in one place without the removed update-details disclosure.")
	var second_row := development_version_tree.get_root().get_first_child().get_next()
	second_row.select(1)
	development_version_tree.emit_signal("cell_selected")
	if recorder.update_compare_kind != "branch" or recorder.update_compare_ref != "dev" or recorder.update_compare_commit != "fedcba9876543210" or not recorder.update_switch_ref.is_empty():
		return _failure("Selecting any cell in a version row should set the comparison target without switching versions.")
	custom_branch_value.emit_signal("pressed")
	if recorder.update_interaction_refresh_count != 0 or recorder.update_source != "" or recorder.update_custom_branch != "":
		return _failure("MCP Dock should not request update refresh when Settings selectors are opened.")
	prepare_button.text = "准备"
	prepare_button.visible = true
	prepare_button.disabled = false
	check_button.text = "检查"
	check_button.visible = true
	check_button.disabled = false
	apply_button.text = "应用"
	_instance.apply_model({
		"localization": FakeLocalization.new(),
		"editor_scale": 1.0,
		"current_tab": 5,
		"is_running": false,
		"settings": {"port": 3100, "update_source": "custom_branch", "update_custom_branch": "dev", "update_release_tag": "v1.0.0"},
		"current_log_level": "info",
		"current_language": "en",
		"log_levels": ["debug", "info"],
		"update_refs_branches": ["dev", "feature/dock"],
		"update_refs_releases": ["v1.0.0", "v2.0.0"],
		"update_refs_state": "success",
		"update_refs_commits": {"dev": "1234567890abcdef", "feature/dock": "fedcba9876543210"},
		"update_refs_branch_commit_rows": {
			"dev": [
				{"kind": "branch", "ref": "dev", "commit": "1234567890abcdef", "title": "Dock update", "date": "2026-07-04T12:00:00Z"}
			],
			"feature/dock": [
				{"kind": "branch", "ref": "feature/dock", "commit": "fedcba9876543210", "title": "Feature dock update", "date": "2026-07-05T12:00:00Z"}
			]
		},
		"plugin_version": "1.0.1",
		"plugin_freshness": {}
	})
	await tree.process_frame
	if not check_button.visible or check_button.disabled or check_button.text != "Refresh List" or prepare_button.visible or not prepare_button.disabled or not prepare_button.text.is_empty() or apply_button.text != "One-click Update":
		return _failure("MCP Dock should preserve visible manual Check while normalizing stale hidden update controls.")
	stable_channel_button.emit_signal("pressed")
	if recorder.update_source != "latest_stable" or not stable_channel_button.button_pressed or development_channel_button.button_pressed:
		return _failure("Settings tab should route the stable source control without hiding either version panel.")
	development_channel_button.emit_signal("pressed")
	if recorder.update_source != "custom_branch" or stable_channel_button.button_pressed or not development_channel_button.button_pressed:
		return _failure("Settings tab should route the development source control without hiding either version panel.")
	custom_branch_value.select(1)
	custom_branch_value.emit_signal("item_selected", 1)
	var first_row := development_version_tree.get_root().get_first_child()
	development_version_tree.emit_signal("button_clicked", first_row, 2, 1, MOUSE_BUTTON_LEFT)
	if not recorder.update_switch_ref.is_empty():
		return _failure("Settings tab Switch should defer through MCP Dock until after Tree mouse selection events complete.")
	await tree.process_frame
	check_button.emit_signal("pressed")
	apply_button.emit_signal("pressed")
	if recorder.update_source != "custom_branch" or recorder.update_custom_branch != "feature/dock" or recorder.update_interaction_refresh_count != 0 or recorder.update_check_count != 1 or recorder.update_apply_count != 1 or recorder.update_switch_kind.is_empty() or recorder.update_switch_ref.is_empty():
		return _failure("Settings tab Check should route through MCP Dock only when the explicit button is pressed, while Switch routes from table rows.")

	var german_localization := FakeLocalization.new()
	german_localization.overrides = LocaleDe.TRANSLATIONS
	for scale in [1.0, 1.5, 2.0]:
		for width in [560.0, 360.0, 280.0]:
			var home_model: Dictionary = _instance.get("_last_model").duplicate()
			home_model.current_tab = 0
			home_model.editor_scale = scale
			home_model.localization = german_localization
			home_model.self_diagnostics = {"status": "warning", "active_incident_count": 1, "summary": "Test warning"}
			_instance.apply_model(home_model)
			_instance.size = Vector2(width * scale, 900 * scale)
			await tree.process_frame
			await tree.process_frame
			server_tab.call("_apply_responsive_layout")
			await tree.process_frame
			await tree.process_frame
			if _instance.size.x > width * scale + 1:
				return _failure("Home must shrink to the requested Dock width after a wide-to-narrow transition.")
			var status_row := server_tab.find_child("ServerStateRow", true, false) as BoxContainer
			var actions := server_tab.find_child("OverviewButtons", true, false) as BoxContainer
			var diagnostics := server_tab.find_child("SelfDiagnosticsHeader", true, false) as BoxContainer
			var narrow: bool = width < 360
			if status_row.vertical != narrow or (narrow and (not actions.vertical or not diagnostics.vertical)):
				return _failure("Home forms and actions must stack at ultra-narrow widths at every editor scale.")
			if narrow and (server_tab.find_child("ServerStateTitle", true, false) as Label).custom_minimum_size.x != 0:
				return _failure("Stacked Home values must not reserve a horizontal label column.")
			if server_tab.get("_content").size.x > server_tab.size.x + 1:
				return _failure("Stacked Home content must fit the viewport with a long localized warning header.")
			for action_button in actions.get_children():
				if action_button.get_global_rect().end.x > server_tab.get_global_rect().end.x + 1:
					return _failure("Every localized Home action must remain within the viewport at all matrix widths.")

	return {"name": "mcp_dock_settings_tab_contracts", "success": true, "error": ""}


func cleanup_case(tree: SceneTree) -> void:
	if _instance != null and is_instance_valid(_instance):
		_instance.queue_free()
	_instance = null
	await tree.process_frame


func _failure(message: String) -> Dictionary:
	return {"name": "mcp_dock_settings_tab_contracts", "success": false, "error": message}


func _find_label_containing(labels: Array, text: String) -> Label:
	for label in labels:
		if label is Label and (label as Label).text.contains(text):
			return label as Label
	return null


func _has_option_value(option_button: OptionButton, value: String) -> bool:
	for item_index in range(option_button.get_item_count()):
		if str(option_button.get_item_metadata(item_index)) == value:
			return true
	return false


func _assert_dock_applies_visible_tabs_only() -> String:
	var source := FileAccess.get_file_as_string("res://addons/godot_dotnet_mcp/ui/mcp_dock.gd")
	if source.find("func _apply_visible_tab_models(model: Dictionary) -> void:") == -1:
		return "MCP Dock should route model updates through visible-tab application."
	if source.find("_apply_tab_model(_server_tab, model)") == -1:
		return "MCP Dock should keep the lightweight Server tab updated during status refreshes."
	if source.find("var current_tab := _get_tab_for_index(current_index, true)") == -1 or source.find("_apply_tab_model(current_tab, model)") == -1:
		return "MCP Dock should update only the active tab besides the Server tab."
	if source.find("_apply_all_tab_models(model)") != -1:
		return "MCP Dock should not apply every model update to all heavy tabs."
	if source.find("_apply_tab_model(_get_tab_for_index(index), _last_model)") == -1:
		return "MCP Dock should apply the cached model when a tab becomes visible."
	if source.find("func _connect_signal_once(source: Object, signal_name: StringName, callback: Callable) -> void:") == -1:
		return "MCP Dock should connect lazy tab signals through an idempotent helper."
	if source.find("_tools_tab.tool_toggled.connect(") != -1 or source.find("_config_tab.cli_scope_changed.connect(") != -1 or source.find("_settings_tab.port_changed.connect(") != -1:
		return "MCP Dock should not use unguarded signal connections for lazily instantiated heavy tabs."
	return ""
