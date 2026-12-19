extends RefCounted

# {"name": "editor_tool_executor_contracts"}

const EditorExecutorScript = preload("res://addons/godot_dotnet_mcp/tools/editor/executor.gd")
const EditorCompatibilityScript = preload("res://addons/godot_dotnet_mcp/tools/editor_tools.gd")


class FakeMainScreen:
	extends RefCounted

	var name := "MainScreenContainer"


class FakeEditorSettings:
	extends RefCounted

	var _settings := {
		"interface/editor/main_font_size": 14,
		"interface/editor/code_font_size": 16,
		"filesystem/file_dialog/show_hidden_files": false,
	}

	func has_setting(setting: String) -> bool:
		return _settings.has(setting)

	func get_setting(setting: String):
		return _settings.get(setting)

	func set_setting(setting: String, value) -> void:
		_settings[setting] = value


class FakeUndoRedo:
	extends RefCounted

	var _has_undo := false
	var _has_redo := false
	var _is_committing := false
	var _actions: Array[String] = []

	func has_undo() -> bool:
		return _has_undo

	func has_redo() -> bool:
		return _has_redo

	func is_committing_action() -> bool:
		return _is_committing

	func create_action(name: String, _merge_mode: int, _context_obj = null) -> void:
		_actions.append(name)
		_is_committing = false

	func commit_action() -> void:
		_has_undo = true
		_has_redo = false
		_is_committing = false

	func add_do_property(_node, _property, _value) -> void:
		pass

	func add_undo_property(_node, _property, _value) -> void:
		pass

	func add_do_method(_node, _method, _arg0 = null, _arg1 = null, _arg2 = null, _arg3 = null) -> void:
		pass

	func add_undo_method(_node, _method, _arg0 = null, _arg1 = null, _arg2 = null, _arg3 = null) -> void:
		pass

	func undo() -> void:
		_has_undo = false
		_has_redo = true

	func redo() -> void:
		_has_undo = true
		_has_redo = false


class FakeInspector:
	extends RefCounted

	var edited_object = null
	var selected_path := "speed"

	func get_edited_object():
		return edited_object

	func get_selected_path() -> String:
		return selected_path


class FakeFileSystem:
	extends RefCounted

	var scan_calls := 0
	var last_reimport_paths: PackedStringArray = PackedStringArray()

	func scan() -> void:
		scan_calls += 1

	func reimport_files(paths: PackedStringArray) -> void:
		last_reimport_paths = paths


class FakeScreenshotImage:
	extends RefCounted

	var width := 320
	var height := 180

	func is_empty() -> bool:
		return false

	func get_width() -> int:
		return width

	func get_height() -> int:
		return height

	func get_region(rect: Rect2i):
		var image := FakeScreenshotImage.new()
		image.width = rect.size.x
		image.height = rect.size.y
		return image

	func save_png(path: String) -> int:
		var file := FileAccess.open(path, FileAccess.WRITE)
		if file == null:
			return ERR_CANT_CREATE
		file.store_buffer(PackedByteArray([137, 80, 78, 71, 13, 10, 26, 10]))
		file.close()
		return OK


class FakeScreenshotTexture:
	extends RefCounted

	var _image := FakeScreenshotImage.new()
	var get_image_call_count := 0
	var image_available := true

	func get_width() -> int:
		return _image.width

	func get_height() -> int:
		return _image.height

	func get_image():
		get_image_call_count += 1
		return _image if image_available else null


class FakeEditorViewport:
	extends RefCounted

	var _texture := FakeScreenshotTexture.new()
	var focus_owner = null
	var pushed_events: Array = []
	var signal_dispatch_target = null
	var signal_dispatch_emits_activation := true

	func get_texture():
		return _texture

	func gui_get_focus_owner():
		return focus_owner

	func get_visible_rect() -> Rect2:
		return Rect2(0, 0, 320, 180)

	func push_input(event, _in_local_coords: bool = false) -> void:
		pushed_events.append(event)
		if signal_dispatch_target == null or not (event is InputEventMouseButton):
			return
		signal_dispatch_target.emit_signal("gui_input", event)
		if int(event.button_index) != MOUSE_BUTTON_LEFT:
			return
		if bool(event.pressed):
			signal_dispatch_target.emit_signal("button_down")
		else:
			signal_dispatch_target.emit_signal("button_up")
			if signal_dispatch_emits_activation:
				signal_dispatch_target.button_pressed = true
				signal_dispatch_target.emit_signal("pressed")


class FakeEditorBaseControl:
	extends RefCounted

	var _viewport := FakeEditorViewport.new()
	var _children: Array = []

	func get_viewport():
		return _viewport

	func add_popup_child(child) -> void:
		_children.append(child)
		if child != null and child.has_method("set_parent"):
			child.set_parent(self)

	func get_children() -> Array:
		return _children

	func get_parent():
		return null

	func get_path() -> NodePath:
		return NodePath("/root/Editor")


class FakePopupNode:
	extends RefCounted

	var name := ""
	var title := ""
	var text := ""
	var visible := true
	var disabled := false
	var _popup_class := "Control"
	var _parent_ref: WeakRef = null
	var _children: Array = []
	var pressed := false
	var _rect := Rect2(0, 0, 100, 24)
	var _items: Array[Dictionary] = []
	var selected_index := -1
	var selected_id := -1

	func _init(node_name: String = "", popup_class: String = "Control") -> void:
		name = node_name
		_popup_class = popup_class

	func set_parent(parent) -> void:
		_parent_ref = weakref(parent)

	func add_child(child) -> void:
		_children.append(child)
		if child != null and child.has_method("set_parent"):
			child.set_parent(self)

	func get_children() -> Array:
		return _children

	func get_parent():
		return _parent_ref.get_ref() if _parent_ref != null else null

	func get_popup_class() -> String:
		return _popup_class

	func get_path() -> NodePath:
		var parent = get_parent()
		if parent == null or not parent.has_method("get_path"):
			return NodePath("/" + name)
		return NodePath(str(parent.get_path()) + "/" + name)

	func is_visible_in_tree() -> bool:
		return visible

	func get_global_rect() -> Rect2:
		return _rect

	func hide() -> void:
		visible = false

	func press() -> void:
		pressed = true

	func add_menu_item(text_value: String, id_value: int, disabled_value: bool = false, separator_value: bool = false, submenu_value: String = "") -> void:
		_items.append({
			"text": text_value,
			"id": id_value,
			"disabled": disabled_value,
			"separator": separator_value,
			"submenu": submenu_value
		})

	func get_item_count() -> int:
		return _items.size()

	func get_item_id(index: int) -> int:
		return int(_items[index].get("id", index))

	func get_item_text(index: int) -> String:
		return str(_items[index].get("text", ""))

	func is_item_disabled(index: int) -> bool:
		return bool(_items[index].get("disabled", false))

	func is_item_separator(index: int) -> bool:
		return bool(_items[index].get("separator", false))

	func get_item_submenu(index: int) -> String:
		return str(_items[index].get("submenu", ""))

	func activate_item(index: int) -> void:
		selected_index = index
		selected_id = get_item_id(index)


class FakeLegacyPopupMenu:
	extends RefCounted

	signal index_pressed(index: int)
	signal id_pressed(id: int)

	var emitted_index := -1
	var emitted_id := -1

	func _init() -> void:
		index_pressed.connect(_record_index_pressed)
		id_pressed.connect(_record_id_pressed)

	func dispose() -> void:
		if index_pressed.is_connected(_record_index_pressed):
			index_pressed.disconnect(_record_index_pressed)
		if id_pressed.is_connected(_record_id_pressed):
			id_pressed.disconnect(_record_id_pressed)

	func _record_index_pressed(index: int) -> void:
		emitted_index = index

	func _record_id_pressed(id: int) -> void:
		emitted_id = id


class FakeUiControl:
	extends RefCounted

	signal pressed
	signal button_down
	signal button_up
	signal toggled(pressed: bool)
	signal gui_input(event)
	signal mouse_entered
	signal mouse_exited

	var name := ""
	var text := ""
	var title := ""
	var visible := true
	var disabled := false
	var read_only := false
	var focused := false
	var button_pressed := false
	var _ui_class := "Control"
	var rect_read_count := 0
	var _parent_ref: WeakRef = null
	var _children: Array = []
	var _rect := Rect2(0, 0, 100, 24)
	var _button_group = null

	func _init(node_name: String = "", ui_class: String = "Control", rect: Rect2 = Rect2(0, 0, 100, 24)) -> void:
		name = node_name
		_ui_class = ui_class
		_rect = rect

	func set_parent(parent) -> void:
		_parent_ref = weakref(parent)

	func add_child(child) -> void:
		_children.append(child)
		if child != null and child.has_method("set_parent"):
			child.set_parent(self)

	func get_children() -> Array:
		return _children

	func get_child_count() -> int:
		return _children.size()

	func get_parent():
		return _parent_ref.get_ref() if _parent_ref != null else null

	func get_path() -> NodePath:
		var parent = get_parent()
		if parent == null or not parent.has_method("get_path"):
			return NodePath("/" + name)
		return NodePath(str(parent.get_path()) + "/" + name)

	func is_visible_in_tree() -> bool:
		return visible

	func get_global_rect() -> Rect2:
		rect_read_count += 1
		return _rect

	func get_ui_class() -> String:
		return _ui_class

	func get_button_group():
		return _button_group

	func set_button_group(group) -> void:
		_button_group = group

	func grab_focus() -> void:
		focused = true

	func press() -> void:
		button_pressed = true

	func set_text(value: String) -> void:
		text = value


class FakeNumericUiControl:
	extends FakeUiControl

	var value := 0.0
	var editable := true

	func _init(node_name: String = "", ui_class: String = "SpinBox", rect: Rect2 = Rect2(0, 0, 100, 24)) -> void:
		super(node_name, ui_class, rect)


class FakePopupMenuControl:
	extends FakeUiControl

	var activated_index := -1
	var _items: Array[Dictionary] = []

	func _init(node_name: String = "", rect: Rect2 = Rect2(0, 0, 160, 120)) -> void:
		super(node_name, "PopupMenu", rect)
		visible = false

	func add_item(label: String, id: int = -1, disabled: bool = false, separator: bool = false, submenu: String = "", submenu_node = null) -> void:
		_items.append({
			"text": label,
			"id": id if id >= 0 else _items.size(),
			"disabled": disabled,
			"separator": separator,
			"submenu": submenu,
			"submenu_node": submenu_node
		})

	func get_item_count() -> int:
		return _items.size()

	func get_item_text(index: int) -> String:
		return str(_items[index].get("text", ""))

	func get_item_id(index: int) -> int:
		return int(_items[index].get("id", index))

	func is_item_disabled(index: int) -> bool:
		return bool(_items[index].get("disabled", false))

	func is_item_separator(index: int) -> bool:
		return bool(_items[index].get("separator", false))

	func get_item_submenu(index: int) -> String:
		return str(_items[index].get("submenu", ""))

	func get_item_submenu_node(index: int):
		return _items[index].get("submenu_node", null)

	func popup() -> void:
		visible = true

	func activate_item(index: int) -> void:
		activated_index = index


class FakeMenuButton:
	extends FakeUiControl

	var _popup := FakePopupMenuControl.new("ProjectPopup")

	func _init(node_name: String = "", label: String = "", rect: Rect2 = Rect2(0, 0, 80, 24)) -> void:
		super(node_name, "MenuButton", rect)
		text = label
		add_child(_popup)

	func get_popup():
		return _popup

	func show_popup() -> void:
		_popup.popup()


class FakeTabContainer:
	extends FakeUiControl

	var current_tab := 0
	var _tab_titles: Array[String] = []

	func _init(node_name: String = "", rect: Rect2 = Rect2(0, 0, 100, 24)) -> void:
		super(node_name, "TabContainer", rect)

	func add_tab(child, title: String) -> void:
		_tab_titles.append(title)
		add_child(child)
		_update_tab_visibility()

	func get_tab_count() -> int:
		return _children.size()

	func get_tab_control(index: int):
		if index < 0 or index >= _children.size():
			return null
		return _children[index]

	func get_tab_title(index: int) -> String:
		if index < 0 or index >= _tab_titles.size():
			return ""
		return _tab_titles[index]

	func set_current_tab(index: int) -> void:
		current_tab = index
		_update_tab_visibility()

	func _update_tab_visibility() -> void:
		for index in range(_children.size()):
			var child = _children[index]
			if child != null:
				child.visible = index == current_tab


class FakeFocusOwner:
	extends RefCounted

	var name := "InspectorSearch"

	func get_focus_class() -> String:
		return "LineEdit"

	func get_path() -> NodePath:
		return NodePath("/root/Editor/InspectorSearch")


class FakeSelection:
	extends RefCounted

	var _nodes: Array = []

	func get_selected_nodes() -> Array:
		return _nodes


class FakeDockWindow:
	extends RefCounted

	var focused := false
	var requested := false

	func has_focus() -> bool:
		return focused

	func grab_focus() -> void:
		requested = true


class FakeScreenDock:
	extends RefCounted

	var title := "Timeline"
	var name := "Timeline"
	var default_slot := 0
	var window = null
	var parent = null
	var children: Array = []

	func get_child_count() -> int:
		return children.size()

	func get_child(index: int):
		return children[index]

	func get_parent():
		return parent

	func get_window():
		return window

	var visible := false
	var ignore_activation := false

	func make_visible() -> void:
		if not ignore_activation:
			visible = true

	func is_visible_in_tree() -> bool:
		return visible


class FakeDockInterface:
	extends RefCounted

	var docks := {"2D": FakeScreenDock.new(), "Script": FakeScreenDock.new()}

	func get_dock_by_name(label: String):
		return docks.get(label)


class FakeFloatingInterface:
	extends FakeDockInterface

	func get_base_control():
		return self

	func get_window():
		return null

	func find_children(_pattern, _type, _recursive, _owned):
		return docks.values()


class FakeMainScreenDockInterface:
	extends FakeDockInterface

	var requested := ""

	func set_main_screen_editor(label: String) -> void:
		requested = label
		docks[label].visible = true


class FakeEditorInterface:
	extends RefCounted

	var _main_screen := FakeMainScreen.new()
	var _distraction_free := false
	var _editor_settings := FakeEditorSettings.new()
	var _undo_redo := FakeUndoRedo.new()
	var _inspector := FakeInspector.new()
	var _filesystem := FakeFileSystem.new()
	var _base_control := FakeEditorBaseControl.new()
	var _selection := FakeSelection.new()
	var _edited_scene_root: Node = null
	var _selected_paths: PackedStringArray = PackedStringArray()
	var _plugin_states := {}
	var _main_screen_buttons := {}
	var last_edit_node = null
	var last_inspected_resource = null

	func get_editor_scale() -> float:
		return 1.5

	func get_editor_main_screen():
		return _main_screen

	func set_main_screen_editor(screen: String) -> void:
		for button_name in _main_screen_buttons.keys():
			var button = _main_screen_buttons.get(button_name, null)
			if button != null and button is Object:
				button.button_pressed = str(button_name).to_lower() == screen.to_lower()

	func register_main_screen_button(screen: String, button) -> void:
		_main_screen_buttons[screen] = button

	func is_distraction_free_mode_enabled() -> bool:
		return _distraction_free

	func set_distraction_free_mode(enabled: bool) -> void:
		_distraction_free = enabled

	func get_editor_settings():
		return _editor_settings

	func get_editor_undo_redo():
		return _undo_redo

	func get_base_control():
		return _base_control

	func get_selection():
		return _selection

	func get_edited_scene_root() -> Node:
		return _edited_scene_root

	func get_inspector():
		return _inspector

	func edit_node(node: Node) -> void:
		last_edit_node = node

	func inspect_object(object) -> void:
		_inspector.edited_object = object

	func edit_resource(resource) -> void:
		last_inspected_resource = resource

	func select_file(path: String) -> void:
		_selected_paths = PackedStringArray([path])

	func get_selected_paths() -> PackedStringArray:
		return _selected_paths

	func get_current_path() -> String:
		return "res://scenes/main.tscn"

	func get_current_directory() -> String:
		return "res://scenes"

	func get_resource_filesystem():
		return _filesystem

	func is_plugin_enabled(plugin_name: String) -> bool:
		return bool(_plugin_states.get(plugin_name, false))

	func set_plugin_enabled(plugin_name: String, enabled: bool) -> void:
		_plugin_states[plugin_name] = enabled
		var enabled_plugins = ProjectSettings.get_setting("editor_plugins/enabled", PackedStringArray())
		var updated := PackedStringArray()
		if enabled_plugins is PackedStringArray:
			updated = enabled_plugins
		elif enabled_plugins is Array:
			for item in enabled_plugins:
				updated.append(str(item))
		var plugin_cfg := "res://addons/%s/plugin.cfg" % plugin_name
		if enabled:
			if not updated.has(plugin_cfg):
				updated.append(plugin_cfg)
		elif updated.has(plugin_cfg):
			updated.remove_at(updated.find(plugin_cfg))
		ProjectSettings.set_setting("editor_plugins/enabled", updated)


class FakeEditorPlugin:
	extends RefCounted

	var _editor_interface = null
	var visible_bottom_panel = null

	func _init(editor_interface = null) -> void:
		_editor_interface = editor_interface

	func get_editor_interface():
		return _editor_interface

	func make_bottom_panel_item_visible(control) -> void:
		visible_bottom_panel = control
		if control != null:
			control.visible = true


var _scene_root: Node = null


func run_case(tree: SceneTree) -> Dictionary:
	var executor = EditorExecutorScript.new()
	var dock_interface := FakeDockInterface.new()
	executor.configure_context({"editor_interface": dock_interface})
	var dock_list: Dictionary = executor.execute("status", {"action": "list_main_screens"})
	if dock_list.get("data", {}).get("available", []) != ["2D", "Script"]:
		return _failure("Dock discovery must only expose registered screens.")
	var request := {"action": "set_main_screen", "screen": "script"}
	dock_interface.docks.Script.ignore_activation = true
	var rejected: Dictionary = executor.execute("status", request)
	if rejected.get("success", true) or rejected.get("data", {}).get("switch_verified", true):
		return _failure("A hidden dock must fail switch verification.")
	dock_interface.docks.Script.ignore_activation = false
	var activated: Dictionary = executor.execute("status", request)
	if not activated.get("success", false) or not activated.data.switch_verified or activated.data.visible_button_found or activated.data.current_screen != "Script":
		return _failure("A hidden Script dock must open with verified visibility and no button.")
	dock_interface.docks["2D"].visible = true
	var split: Dictionary = executor.execute("status", {"action": "get_main_screen"})
	if split.data.current_screen != "" or split.data.current_screen_source != "unavailable":
		return _failure("Split docks cannot identify a single current screen from visibility.")
	var main_screen_interface := FakeMainScreenDockInterface.new()
	var floating := FakeFloatingInterface.new()
	var window := FakeDockWindow.new()
	floating.docks.Script.window = window
	floating.docks.Script.visible = true
	executor.configure_context({"editor_interface": floating})
	var unfocused: Dictionary = executor.execute("status", request)
	if not window.requested or unfocused.data.switch_verified or unfocused.success:
		return _failure("A visible floating window must acquire focus before reporting success.")
	window.focused = true
	var focused_result: Dictionary = executor.execute("status", request)
	if not focused_result.data.switch_verified or focused_result.data.verification_source != "dock_window_focus":
		return _failure("Floating dock verification should read window focus.")
	var group := RefCounted.new()
	floating.docks["2D"].parent = group
	floating.docks["Timeline"] = FakeScreenDock.new()
	floating.docks.Timeline.parent = group
	floating.docks.Timeline.default_slot = ClassDB.class_get_integer_constant("EditorDock", "DOCK_SLOT_MAIN_SCREEN") if ClassDB.class_has_integer_constant("EditorDock", "DOCK_SLOT_MAIN_SCREEN") else -2
	var custom: Dictionary = executor.execute("status", {"action": "set_main_screen", "screen": "timeline"})
	if not custom.success or not custom.data.switch_verified or not custom.data.available.has("Timeline"):
		return _failure("Registered main screen plugins must be discoverable and activatable.")
	floating.docks.Timeline.title = ""
	var unnamed: Dictionary = executor.execute("status", {"action": "set_main_screen", "screen": "timeline"})
	if not unnamed.success:
		return _failure("Main docks without a custom title must use the node name.")
	floating.docks.Timeline.name = "@EditorDock@1"
	floating.docks.Timeline.children = [FakeScreenDock.new()]
	var automatic: Dictionary = executor.execute("status", {"action": "set_main_screen", "screen": "timeline"})
	if not automatic.success:
		return _failure("Autogenerated dock names should use the first content node name.")
	var storage := RefCounted.new()
	floating.docks["2D"].parent = storage
	floating.docks.Timeline.parent = storage
	floating.docks["Audio"] = FakeScreenDock.new()
	floating.docks.Audio.title = "Audio"
	floating.docks.Audio.name = "Audio"
	floating.docks.Audio.parent = storage
	var closed: Dictionary = executor.execute("status", {"action": "list_main_screens"})
	if closed.data.available.has("Audio") or not closed.data.available.has("Timeline"):
		return _failure("Shared closed-dock storage must not imply main-screen membership.")
	main_screen_interface.docks["2D"].ignore_activation = true
	executor.configure_context({"editor_interface": main_screen_interface})
	var main_switch: Dictionary = executor.execute("status", {"action": "set_main_screen", "screen": "2d"})
	if main_screen_interface.requested != "2D" or not main_switch.data.switch_verified:
		return _failure("A hidden workspace dock should retry with the canonical main screen name.")
	executor.configure_context({"editor_interface": RefCounted.new()})
	var unsupported: Dictionary = executor.execute("status", request)
	if unsupported.get("success", true) or unsupported.get("data", {}).get("switch_requested", true):
		return _failure("Missing editor activation APIs must return a structured failure.")
	var executor_base_script = executor.get_script().get_base_script()
	if executor_base_script == null or str(executor_base_script.resource_path) != "res://addons/godot_dotnet_mcp/tools/base_tools.gd":
		return _failure("editor/executor.gd should own the editor implementation and extend base_tools.gd directly.")
	var compatibility_executor = EditorCompatibilityScript.new()
	var compatibility_base_script = compatibility_executor.get_script().get_base_script()
	if compatibility_base_script == null or str(compatibility_base_script.resource_path) != "res://addons/godot_dotnet_mcp/tools/editor/executor.gd":
		return _failure("editor_tools.gd should remain only as a compatibility wrapper around editor/executor.gd.")

	var editor_interface := FakeEditorInterface.new()
	var editor_plugin := FakeEditorPlugin.new(editor_interface)
	_ensure_editor_plugin_fixture()
	_scene_root = _build_scene_fixture(tree)
	var popup_root := FakePopupNode.new("SearchDialog", "PopupMenu")
	popup_root.title = "Search"
	popup_root.add_menu_item("Rename", 101)
	popup_root.add_menu_item("Disabled", 102, true)
	popup_root.add_menu_item("", 103, false, true)
	popup_root.add_menu_item("Delete", 104)
	popup_root.add_menu_item("More", 105, false, false, "MoreMenu")
	var popup_button := FakePopupNode.new("ConfirmButton", "Button")
	popup_button.text = "Confirm"
	var popup_input := FakePopupNode.new("SearchInput", "LineEdit")
	popup_input.text = "OldValue"
	var hidden_popup_root := FakePopupNode.new("HiddenDialog", "PopupMenu")
	hidden_popup_root.visible = false
	hidden_popup_root.add_menu_item("Hidden Rename", 201)
	var hidden_popup_button := FakePopupNode.new("HiddenButton", "Button")
	hidden_popup_root.add_child(hidden_popup_button)
	var non_popup_button := FakePopupNode.new("ToolbarButton", "Button")
	var non_popup_input := FakePopupNode.new("ToolbarInput", "LineEdit")
	non_popup_input.text = "ToolbarOld"
	var search_panel := FakeUiControl.new("SearchPanel", "PanelContainer", Rect2(16, 16, 200, 72))
	var search_field := FakeUiControl.new("SearchField", "LineEdit", Rect2(24, 24, 160, 24))
	search_field.text = "InitialQuery"
	var hidden_search_field := FakeUiControl.new("HiddenSearchField", "LineEdit", Rect2(24, 24, 160, 24))
	hidden_search_field.visible = false
	var disabled_search_field := FakeUiControl.new("DisabledSearchField", "LineEdit", Rect2(24, 24, 160, 24))
	disabled_search_field.disabled = true
	var readonly_search_field := FakeUiControl.new("ReadonlySearchField", "LineEdit", Rect2(24, 24, 160, 24))
	readonly_search_field.read_only = true
	var display_label := FakeUiControl.new("DisplayLabel", "Label", Rect2(24, 24, 160, 24))
	display_label.text = "Read only"
	var refresh_button := FakeUiControl.new("RefreshButton", "Button", Rect2(24, 56, 96, 24))
	refresh_button.text = "Refresh"
	var numeric_value := FakeNumericUiControl.new("NumericValue", "SpinBox", Rect2(24, 88, 96, 24))
	numeric_value.value = 5.0
	var hidden_numeric_value := FakeNumericUiControl.new("HiddenNumericValue", "SpinBox", Rect2(24, 88, 96, 24))
	hidden_numeric_value.visible = false
	var disabled_numeric_value := FakeNumericUiControl.new("DisabledNumericValue", "SpinBox", Rect2(24, 88, 96, 24))
	disabled_numeric_value.disabled = true
	var readonly_numeric_value := FakeNumericUiControl.new("ReadonlyNumericValue", "SpinBox", Rect2(24, 88, 96, 24))
	readonly_numeric_value.read_only = true
	var immutable_numeric_value := FakeNumericUiControl.new("ImmutableNumericValue", "SpinBox", Rect2(24, 88, 96, 24))
	immutable_numeric_value.editable = false
	var display_numeric_value := FakeNumericUiControl.new("DisplayNumericValue", "ProgressBar", Rect2(24, 88, 96, 24))
	display_numeric_value.value = 50.0
	var observed_button := FakeUiControl.new("ObservedButton", "Button", Rect2(128, 56, 96, 24))
	observed_button.text = "Observed"
	var input_only_button := FakeUiControl.new("InputOnlyButton", "Button", Rect2(128, 84, 96, 24))
	input_only_button.text = "InputOnly"
	var project_menu := FakeMenuButton.new("ProjectMenu", "Project", Rect2(0, 0, 96, 24))
	project_menu.get_popup().add_item("Project Settings...", 101)
	project_menu.get_popup().add_item("Export...", 102)
	project_menu.get_popup().add_item("Disabled Item", 103, true)
	project_menu.get_popup().add_item("---", 104, false, true)
	project_menu.get_popup().add_item("More Tools", 105, false, false, "MoreTools")
	var node_backed_submenu := FakePopupMenuControl.new("NodeBackedTools", Rect2(0, 0, 160, 120))
	project_menu.get_popup().add_item("Node Backed Tools", 106, false, false, "", node_backed_submenu)
	var editor_top_bar := FakeUiControl.new("EditorTopBar", "HBoxContainer", Rect2(16, 88, 220, 28))
	var ordinary_top_bar_button := FakeUiControl.new("OrdinaryTopBarButton", "Button", Rect2(24, 92, 128, 24))
	ordinary_top_bar_button.text = "Ordinary Action"
	editor_top_bar.add_child(ordinary_top_bar_button)
	var ordinary_script_button := FakeUiControl.new("OrdinaryScriptButton", "Button", Rect2(24, 124, 128, 24))
	ordinary_script_button.text = "Script"
	ordinary_script_button.button_pressed = true
	editor_top_bar.add_child(ordinary_script_button)
	var main_screen_bar := FakeUiControl.new("MainScreenBar", "HBoxContainer", Rect2(360, 8, 320, 40))
	var main_screen_group := RefCounted.new()
	for builtin_screen in ["2D", "3D", "Script", "AssetLib"]:
		var builtin_button := FakeUiControl.new("%sButton" % builtin_screen, "Button", Rect2(360, 8, 56, 24))
		builtin_button.text = builtin_screen
		builtin_button.set_button_group(main_screen_group)
		builtin_button.button_pressed = builtin_screen == "2D"
		editor_interface.register_main_screen_button(builtin_screen, builtin_button)
		main_screen_bar.add_child(builtin_button)
	var stray_toolbar_button := FakeUiControl.new("RunProjectButton", "Button", Rect2(584, 8, 72, 24))
	stray_toolbar_button.text = "Run Project"
	main_screen_bar.add_child(stray_toolbar_button)
	var godex_button := FakeUiControl.new("GodexButton", "Button", Rect2(520, 96, 72, 24))
	godex_button.text = "Godex"
	godex_button.set_button_group(main_screen_group)
	editor_interface.register_main_screen_button("Godex", godex_button)
	main_screen_bar.add_child(godex_button)
	var mcp_dock := FakeUiControl.new("MCP", "VBoxContainer", Rect2(220, 16, 200, 160))
	var diagnostic_plugin_button := FakeUiControl.new("DiagnosticPluginButton", "Button", Rect2(460, 16, 160, 24))
	diagnostic_plugin_button.text = "Diagnostic Plugin"
	var mcp_tabs := FakeTabContainer.new("TabContainer", Rect2(220, 16, 200, 160))
	var server_tab := FakeUiControl.new("ServerTab", "VBoxContainer", Rect2(220, 48, 200, 128))
	var tools_tab := FakeUiControl.new("ToolsTab", "VBoxContainer", Rect2(220, 48, 200, 128))
	var config_tab := FakeUiControl.new("ConfigTab", "VBoxContainer", Rect2(220, 48, 200, 128))
	var output_panel := FakeUiControl.new("Output", "PanelContainer", Rect2(16, 120, 240, 80))
	output_panel.title = "Output"
	output_panel.visible = false
	mcp_tabs.add_tab(server_tab, "主页")
	mcp_tabs.add_tab(tools_tab, "工具")
	mcp_tabs.add_tab(config_tab, "配置")
	mcp_dock.add_child(mcp_tabs)
	search_panel.add_child(search_field)
	search_panel.add_child(hidden_search_field)
	search_panel.add_child(disabled_search_field)
	search_panel.add_child(readonly_search_field)
	search_panel.add_child(display_label)
	search_panel.add_child(refresh_button)
	search_panel.add_child(numeric_value)
	search_panel.add_child(hidden_numeric_value)
	search_panel.add_child(disabled_numeric_value)
	search_panel.add_child(readonly_numeric_value)
	search_panel.add_child(immutable_numeric_value)
	search_panel.add_child(display_numeric_value)
	search_panel.add_child(observed_button)
	search_panel.add_child(input_only_button)
	popup_root.add_child(popup_button)
	popup_root.add_child(popup_input)
	editor_interface.get_base_control().add_popup_child(popup_root)
	editor_interface.get_base_control().add_popup_child(hidden_popup_root)
	editor_interface.get_base_control().add_popup_child(non_popup_button)
	editor_interface.get_base_control().add_popup_child(non_popup_input)
	editor_interface.get_base_control().add_popup_child(project_menu)
	editor_interface.get_base_control().add_popup_child(editor_top_bar)
	editor_interface.get_base_control().add_popup_child(main_screen_bar)
	editor_interface.get_base_control().add_popup_child(search_panel)
	editor_interface.get_base_control().add_popup_child(mcp_dock)
	editor_interface.get_base_control().add_popup_child(diagnostic_plugin_button)
	editor_interface.get_base_control().add_popup_child(output_panel)
	editor_interface._edited_scene_root = _scene_root
	editor_interface.get_base_control().get_viewport().focus_owner = FakeFocusOwner.new()
	editor_interface.get_selection()._nodes = [_scene_root.get_node("Target")]
	editor_interface.get_inspector().edited_object = _scene_root.get_node("Target")
	executor.configure_context({
		"editor_interface": editor_interface,
		"plugin_host": editor_plugin,
		"undo_redo": editor_interface.get_editor_undo_redo(),
		"scene_root": _scene_root,
	})

	var tool_defs: Array[Dictionary] = executor.get_tools()
	if tool_defs.size() != 10:
		return _failure("Editor executor should expose 10 tool definitions after UI control is added.")

	var expected_names := ["status", "screenshot", "settings", "undo_redo", "notification", "ui_control", "popup", "inspector", "filesystem", "plugin"]
	var actual_names: Array[String] = []
	var popup_tool_schema: Dictionary = {}
	for tool_def in tool_defs:
		var tool_name := str(tool_def.get("name", ""))
		actual_names.append(tool_name)
		if tool_name == "popup":
			popup_tool_schema = tool_def.get("inputSchema", {})
	for expected_name in expected_names:
		if not actual_names.has(expected_name):
			return _failure("Editor executor is missing tool definition '%s'." % expected_name)
	var popup_actions: Array = popup_tool_schema.get("properties", {}).get("action", {}).get("enum", [])
	for expected_popup_action in ["get_popup", "capture_popup"]:
		if not popup_actions.has(expected_popup_action):
			return _failure("Editor popup schema should expose %s." % expected_popup_action)

	var set_screen_result: Dictionary = executor.execute("status", {"action": "set_main_screen", "screen": "Godex"})
	if not bool(set_screen_result.get("success", false)):
		return _failure("Editor status set_main_screen failed through the split service path.")
	if str(set_screen_result.get("data", {}).get("matched_main_screen", {}).get("name", "")) != "Godex":
		return _failure("Editor status set_main_screen should report the matched plugin main screen button.")
	if str(set_screen_result.get("data", {}).get("main_screen_container", "")) == "Godex":
		return _failure("Editor status set_main_screen should not depend on get_editor_main_screen() returning the selected screen name.")
	var get_screen_result: Dictionary = executor.execute("status", {"action": "get_main_screen"})
	if str(get_screen_result.get("data", {}).get("current_screen", "")) != "Godex":
		return _failure("Editor status get_main_screen did not reflect the updated screen.")
	if str(get_screen_result.get("data", {}).get("main_screen_container", "")) != "MainScreenContainer":
		return _failure("Editor status get_main_screen should report the stable editor main-screen container separately.")
	if not (get_screen_result.get("data", {}).get("available", []) as Array).has("Godex"):
		return _failure("Editor status get_main_screen should include discovered plugin main screens.")
	var lowercase_screen_result: Dictionary = executor.execute("status", {"action": "set_main_screen", "screen": "script"})
	if not bool(lowercase_screen_result.get("success", false)):
		return _failure("Editor status set_main_screen should match screen names case-insensitively.")
	if str(lowercase_screen_result.get("data", {}).get("after_screen", "")) != "Script":
		return _failure("Editor status set_main_screen should switch using the discovered screen label, not the raw input.")
	if str(lowercase_screen_result.get("data", {}).get("verification_source", "")) != "active_button_state":
		return _failure("Editor status set_main_screen should verify observable active button state when available.")
	var missing_screen_result: Dictionary = executor.execute("status", {"action": "set_main_screen", "screen": "NotARegisteredScreen"})
	if bool(missing_screen_result.get("success", false)):
		return _failure("Editor status set_main_screen should reject undiscovered screen names instead of using raw input.")
	var list_screens_result: Dictionary = executor.execute("status", {"action": "list_main_screens"})
	if not bool(list_screens_result.get("success", false)):
		return _failure("Editor status list_main_screens failed through the split service path.")
	if int(list_screens_result.get("data", {}).get("count", 0)) < 5:
		return _failure("Editor status list_main_screens should include builtin and plugin screens.")
	if (list_screens_result.get("data", {}).get("available", []) as Array).has("RunProjectButton"):
		return _failure("Editor status list_main_screens should not treat a toolbar control name as a main screen label.")
	if (list_screens_result.get("data", {}).get("available", []) as Array).has("Run Project"):
		return _failure("Editor status list_main_screens should not treat a toolbar control text as a main screen label.")
	if (list_screens_result.get("data", {}).get("available", []) as Array).has("Ordinary Action"):
		return _failure("Editor status list_main_screens should not treat ordinary top bar buttons as main screen labels.")
	var listed_main_screens: Array = list_screens_result.get("data", {}).get("main_screens", [])
	for listed_screen in listed_main_screens:
		if listed_screen is Dictionary and str((listed_screen as Dictionary).get("control_path", "")).find("OrdinaryScriptButton") != -1:
			return _failure("Editor status list_main_screens should ignore ordinary buttons whose text matches a built-in screen name.")

	var path_result: Dictionary = executor.execute("status", {"action": "get_godot_path"})
	if not bool(path_result.get("success", false)):
		return _failure("Editor status get_godot_path failed through the split service path.")
	var executable_path := str(path_result.get("data", {}).get("godot_executable_path", ""))
	var project_root := str(path_result.get("data", {}).get("project_root_path", ""))
	if executable_path.is_empty() or project_root.is_empty():
		return _failure("Editor status get_godot_path returned empty paths.")
	var executable_name := executable_path.get_file().to_lower()
	if executable_name.find("godot") == -1 or not executable_name.ends_with(".exe"):
		return _failure("Editor status get_godot_path returned an unexpected executable path.")
	var session_identity: Dictionary = path_result.get("data", {}).get("editor_session_identity", {})
	if str(session_identity.get("session_id", "")).is_empty():
		return _failure("Editor status get_godot_path should include a stable editor session id.")
	if int(session_identity.get("pid", 0)) <= 0:
		return _failure("Editor status get_godot_path should include the current editor process id.")
	if bool(session_identity.get("safe_to_terminate", true)) or bool(session_identity.get("external_validation_process", true)):
		return _failure("Editor session identity must mark the current MCP editor process as non-terminable and non-external.")

	var focus_context_result: Dictionary = executor.execute("status", {"action": "get_focus_context"})
	if not bool(focus_context_result.get("success", false)):
		return _failure("Editor status get_focus_context failed through the split service path.")
	if str(focus_context_result.get("data", {}).get("focus_owner_name", "")) != "InspectorSearch":
		return _failure("Editor status get_focus_context returned an unexpected focus owner.")
	if int(focus_context_result.get("data", {}).get("selected_node_count", 0)) != 1:
		return _failure("Editor status get_focus_context should report one selected scene node.")

	var set_setting_result: Dictionary = executor.execute("settings", {
		"action": "set",
		"setting": "interface/editor/code_font_size",
		"value": 18
	})
	if not bool(set_setting_result.get("success", false)):
		return _failure("Editor settings set failed through the split service path.")
	var get_setting_result: Dictionary = executor.execute("settings", {
		"action": "get",
		"setting": "interface/editor/code_font_size"
	})
	if int(get_setting_result.get("data", {}).get("value", 0)) != 18:
		return _failure("Editor settings get did not return the updated value.")

	var create_action_result: Dictionary = executor.execute("undo_redo", {
		"action": "create_action",
		"name": "Rename Target",
		"context": "local"
	})
	if not bool(create_action_result.get("success", false)):
		return _failure("Editor undo_redo create_action failed through the split service path.")
	var add_do_property_result: Dictionary = executor.execute("undo_redo", {
		"action": "add_do_property",
		"path": "Target",
		"property": "process_priority",
		"value": 3
	})
	if not bool(add_do_property_result.get("success", false)):
		return _failure("Editor undo_redo add_do_property failed through the split service path.")
	var commit_action_result: Dictionary = executor.execute("undo_redo", {"action": "commit_action"})
	if not bool(commit_action_result.get("success", false)):
		return _failure("Editor undo_redo commit_action failed through the split service path.")

	var notification_result: Dictionary = executor.execute("notification", {
		"action": "toast",
		"message": "Editor executor contract",
		"severity": "info"
	})
	if not bool(notification_result.get("success", false)):
		return _failure("Editor notification toast failed through the split service path.")

	var search_field_path := str(search_field.get_path())
	var hidden_search_field_path := str(hidden_search_field.get_path())
	var disabled_search_field_path := str(disabled_search_field.get_path())
	var readonly_search_field_path := str(readonly_search_field.get_path())
	var display_label_path := str(display_label.get_path())
	var refresh_button_path := str(refresh_button.get_path())
	var numeric_value_path := str(numeric_value.get_path())
	var hidden_numeric_value_path := str(hidden_numeric_value.get_path())
	var disabled_numeric_value_path := str(disabled_numeric_value.get_path())
	var readonly_numeric_value_path := str(readonly_numeric_value.get_path())
	var immutable_numeric_value_path := str(immutable_numeric_value.get_path())
	var display_numeric_value_path := str(display_numeric_value.get_path())
	var observed_button_path := str(observed_button.get_path())
	var input_only_button_path := str(input_only_button.get_path())
	var viewport_texture = editor_interface.get_base_control().get_viewport().get_texture()
	var image_reads_before: int = viewport_texture.get_image_call_count
	var rejected_rect_reads: int = refresh_button.rect_read_count
	viewport_texture.image_available = false
	var list_controls_result: Dictionary = executor.execute("ui_control", {
		"action": "list_visible",
		"class_name": "LineEdit",
		"include_hidden": true
	})
	if not bool(list_controls_result.get("success", false)):
		return _failure("Editor ui_control list_visible failed through the split service path.")
	if int(list_controls_result.get("data", {}).get("count", 0)) < 1:
		return _failure("Editor ui_control list_visible should return at least one visible LineEdit.")
	if refresh_button.rect_read_count != rejected_rect_reads:
		return _failure("Class filtering must reject controls before reading geometry or coordinate metadata.")
	var nonmatching_rect_reads: int = search_field.rect_read_count
	var no_match_result: Dictionary = executor.execute("ui_control", {"action": "list_visible", "text_query": "unmatched-control-query", "include_hidden": true})
	if int(no_match_result.get("data", {}).get("count", -1)) != 0 or search_field.rect_read_count != nonmatching_rect_reads:
		return _failure("Text filtering must preserve empty results without describing nonmatching controls.")

	var get_control_result: Dictionary = executor.execute("ui_control", {
		"action": "get_control",
		"target_path": search_field_path
	})
	if not bool(get_control_result.get("success", false)):
		return _failure("Editor ui_control get_control failed through the split service path.")
	if str(get_control_result.get("data", {}).get("control", {}).get("class", "")) != "LineEdit":
		return _failure("Editor ui_control get_control should preserve the control class.")
	if viewport_texture.get_image_call_count != image_reads_before:
		return _failure("Control enumeration and inspection must not read viewport pixels, including unavailable images.")
	viewport_texture._image.width = 640
	viewport_texture._image.height = 360
	var scaled_control: Dictionary = executor.execute("ui_control", {"action": "get_control", "target_path": search_field_path})
	var scaled_mapping: Dictionary = scaled_control.get("data", {}).get("control", {}).get("coordinate_mapping", {})
	if scaled_mapping.get("screenshot_size", {}) != {"x": 640, "y": 360} or scaled_mapping.get("viewport_to_screenshot_scale", {}) != {"x": 2.0, "y": 2.0}:
		return _failure("Control coordinate metadata must derive screenshot dimensions and scale from texture size.")
	viewport_texture._image.width = 320
	viewport_texture._image.height = 180
	viewport_texture.image_available = true

	var focus_control_result: Dictionary = executor.execute("ui_control", {
		"action": "focus_control",
		"target_path": search_field_path
	})
	if not bool(focus_control_result.get("success", false)):
		return _failure("Editor ui_control focus_control failed through the split service path.")
	if not bool(search_field.focused):
		return _failure("Editor ui_control focus_control should grab focus on the target control.")

	var set_text_result: Dictionary = executor.execute("ui_control", {
		"action": "set_text",
		"target_path": search_field_path,
		"text": "Player"
	})
	if not bool(set_text_result.get("success", false)):
		return _failure("Editor ui_control set_text failed through the split service path.")
	if search_field.text != "Player":
		return _failure("Editor ui_control set_text should update the target control text.")
	for blocked_text_path in [hidden_search_field_path, disabled_search_field_path, readonly_search_field_path, display_label_path]:
		var blocked_text_result: Dictionary = executor.execute("ui_control", {
			"action": "set_text",
			"target_path": blocked_text_path,
			"text": "Unsafe"
		})
		if bool(blocked_text_result.get("success", false)):
			return _failure("Editor ui_control set_text should reject hidden, disabled, or display-only controls.")
	var numeric_control_result: Dictionary = executor.execute("ui_control", {
		"action": "get_control",
		"target_path": numeric_value_path
	})
	if not bool(numeric_control_result.get("success", false)):
		return _failure("Editor ui_control get_control should inspect numeric controls.")
	if not (numeric_control_result.get("data", {}).get("control", {}).get("actionable", []) as Array).has("set_value"):
		return _failure("Editor ui_control actionable metadata should expose set_value for value controls.")
	var set_value_result: Dictionary = executor.execute("ui_control", {
		"action": "set_value",
		"target_path": numeric_value_path,
		"value": 12
	})
	if not bool(set_value_result.get("success", false)):
		return _failure("Editor ui_control set_value failed through the split service path.")
	if float(numeric_value.value) != 12.0:
		return _failure("Editor ui_control set_value should update the target control value.")
	for blocked_value_path in [hidden_numeric_value_path, disabled_numeric_value_path, readonly_numeric_value_path, immutable_numeric_value_path, display_numeric_value_path]:
		var blocked_value_result: Dictionary = executor.execute("ui_control", {
			"action": "set_value",
			"target_path": blocked_value_path,
			"value": 99
		})
		if bool(blocked_value_result.get("success", false)):
			return _failure("Editor ui_control set_value should reject hidden, disabled, read-only, immutable, or display-only value controls.")
		var blocked_value_metadata_result: Dictionary = executor.execute("ui_control", {
			"action": "get_control",
			"target_path": blocked_value_path
		})
		if bool(blocked_value_metadata_result.get("success", false)) and (blocked_value_metadata_result.get("data", {}).get("control", {}).get("actionable", []) as Array).has("set_value"):
			return _failure("Editor ui_control actionable metadata should not expose set_value for blocked value controls.")

	var wait_exists_result: Dictionary = executor.execute("ui_control", {
		"action": "wait_for_ui",
		"target_path": search_field_path,
		"condition": "exists",
		"timeout_ms": 0
	})
	if not bool(wait_exists_result.get("success", false)):
		return _failure("Editor ui_control wait_for_ui should satisfy exists for a known control path.")
	if not bool(wait_exists_result.get("data", {}).get("condition_met", false)):
		return _failure("Editor ui_control wait_for_ui should mark the satisfied condition.")
	if str(wait_exists_result.get("data", {}).get("matched", {}).get("path", "")) != search_field_path:
		return _failure("Editor ui_control wait_for_ui should return the matched control summary.")
	var wait_text_result: Dictionary = executor.execute("ui_control", {
		"action": "wait_for_ui",
		"class_name": "LineEdit",
		"text_query": "Player",
		"condition": "text_contains",
		"text": "Player",
		"timeout_ms": 0
	})
	if not bool(wait_text_result.get("success", false)):
		return _failure("Editor ui_control wait_for_ui should satisfy text_contains against observed controls.")
	var wait_empty_text_result: Dictionary = executor.execute("ui_control", {
		"action": "wait_for_ui",
		"class_name": "LineEdit",
		"condition": "text_contains",
		"text": "",
		"timeout_ms": 0
	})
	if bool(wait_empty_text_result.get("success", false)):
		return _failure("Editor ui_control wait_for_ui should reject empty expected text for text conditions.")
	var wait_not_exists_result: Dictionary = executor.execute("ui_control", {
		"action": "wait_for_ui",
		"target_path": "/root/Editor/MissingDialog",
		"condition": "not_exists",
		"timeout_ms": 0
	})
	if not bool(wait_not_exists_result.get("success", false)):
		return _failure("Editor ui_control wait_for_ui should satisfy not_exists for a missing control.")
	var wait_timeout_result: Dictionary = executor.execute("ui_control", {
		"action": "wait_for_ui",
		"target_path": "/root/Editor/MissingDialog",
		"condition": "exists",
		"timeout_ms": 0
	})
	if bool(wait_timeout_result.get("success", false)):
		return _failure("Editor ui_control wait_for_ui should fail when the condition is not satisfied before timeout.")
	if not wait_timeout_result.has("data") or str(wait_timeout_result.get("data", {}).get("condition", "")) != "exists":
		return _failure("Editor ui_control wait_for_ui timeout should return the final observed condition payload.")
	var delayed_field := FakeUiControl.new("DeferredSearchField", "LineEdit", Rect2(24, 152, 160, 24))
	delayed_field.text = "DeferredReady"
	editor_interface.get_base_control().call_deferred("add_popup_child", delayed_field)
	var wait_deferred_result: Dictionary = await executor.execute_async("ui_control", {
		"action": "wait_for_ui",
		"class_name": "LineEdit",
		"text_query": "DeferredReady",
		"condition": "text_contains",
		"text": "DeferredReady",
		"timeout_ms": 500,
		"poll_interval_ms": 10
	})
	if not bool(wait_deferred_result.get("success", false)):
		return _failure("Editor ui_control wait_for_ui should yield between polls and detect controls added on a later frame.")
	if str(wait_deferred_result.get("data", {}).get("matched", {}).get("path", "")).find("DeferredSearchField") == -1:
		return _failure("Editor ui_control wait_for_ui should report the delayed matched control.")

	var activate_control_result: Dictionary = executor.execute("ui_control", {
		"action": "activate_control",
		"target_path": refresh_button_path
	})
	if not bool(activate_control_result.get("success", false)):
		return _failure("Editor ui_control activate_control failed through the split service path.")
	if not bool(refresh_button.button_pressed):
		return _failure("Editor ui_control activate_control should activate the target control.")

	image_reads_before = viewport_texture.get_image_call_count
	var capture_control_result: Dictionary = executor.execute("ui_control", {
		"action": "capture_control",
		"target_path": search_field_path,
		"path": "user://editor_executor_control_capture.png"
	})
	if not bool(capture_control_result.get("success", false)):
		return _failure("Editor ui_control capture_control failed through the split service path.")
	if viewport_texture.get_image_call_count != image_reads_before + 1:
		return _failure("Control capture must read pixels once while its returned metadata avoids another readback.")
	var control_capture_path := ProjectSettings.globalize_path(str(capture_control_result.get("data", {}).get("path", "")))
	if not FileAccess.file_exists(control_capture_path):
		return _failure("Editor ui_control capture_control did not create the cropped PNG file.")
	if not str(capture_control_result.get("data", {}).get("path", "")).begins_with("user://godot_dotnet_mcp/captures/editor_controls/"):
		return _failure("Editor ui_control capture_control should normalize root-level user:// PNG paths into the managed control capture directory.")
	var coordinate_mapping: Dictionary = capture_control_result.get("data", {}).get("control", {}).get("coordinate_mapping", {})
	if coordinate_mapping.is_empty() or not coordinate_mapping.has("os_window_rect"):
		return _failure("Editor ui_control capture_control should expose coordinate mapping with OS window rect information.")

	var click_control_result: Dictionary = executor.execute("ui_control", {
		"action": "click_control",
		"target_path": search_field_path,
		"local_x": 8,
		"local_y": 6
	})
	if not bool(click_control_result.get("success", false)):
		return _failure("Editor ui_control click_control failed through the split service path.")
	var right_click_control_result: Dictionary = executor.execute("ui_control", {
		"action": "right_click_control",
		"target_path": search_field_path,
		"local_x": 9,
		"local_y": 7
	})
	if not bool(right_click_control_result.get("success", false)):
		return _failure("Editor ui_control right_click_control failed through the split service path.")
	var pushed_events: Array = editor_interface.get_base_control().get_viewport().pushed_events
	if pushed_events.size() != 4:
		return _failure("Editor ui_control click actions should dispatch press/release input events.")
	if int(pushed_events[0].button_index) != MOUSE_BUTTON_LEFT or not bool(pushed_events[0].pressed):
		return _failure("Editor ui_control click_control should dispatch a left-button press first.")
	if int(pushed_events[2].button_index) != MOUSE_BUTTON_RIGHT or not bool(pushed_events[2].pressed):
		return _failure("Editor ui_control right_click_control should dispatch a right-button press first.")
	if Vector2(pushed_events[0].position) != Vector2(32, 30):
		return _failure("Editor ui_control click_control should convert local coordinates to viewport coordinates.")
	if int(click_control_result.get("data", {}).get("input_dispatch", {}).get("event_count", 0)) != 2:
		return _failure("Editor ui_control click_control should report the dispatched input event count.")

	var click_button_result: Dictionary = executor.execute("ui_control", {
		"action": "click_control",
		"target_path": refresh_button_path
	})
	if not bool(click_button_result.get("success", false)):
		return _failure("Editor ui_control click_control should support button-like controls.")
	var target_observation: Dictionary = click_button_result.get("data", {}).get("target_observation", {})
	if not bool(target_observation.get("button_like", false)):
		return _failure("Editor ui_control click_control should mark Button targets as button_like.")
	if not bool(target_observation.get("activation_supported", false)):
		return _failure("Editor ui_control click_control should report activation support for Button targets.")
	if not target_observation.has("state_before") or not target_observation.has("state_after"):
		return _failure("Editor ui_control click_control should include before/after target state observations.")
	if not target_observation.has("signal_observation"):
		return _failure("Editor ui_control click_control should include signal observation metadata.")
	if bool(target_observation.get("activation_observed", true)):
		return _failure("Editor ui_control click_control should not report activation_observed without Button activation signals or pressed-state changes.")
	var signal_observation: Dictionary = target_observation.get("signal_observation", {})
	if bool(signal_observation.get("activation_observed", true)):
		return _failure("Editor ui_control click_control should separate activation evidence from generic input signal evidence.")
	if (target_observation.get("hints", []) as Array).is_empty():
		return _failure("Editor ui_control click_control should provide a diagnostic hint when a Button click has no observed activation evidence.")

	editor_interface.get_base_control().get_viewport().signal_dispatch_target = observed_button
	var observed_button_result: Dictionary = executor.execute("ui_control", {
		"action": "click_control",
		"target_path": observed_button_path
	})
	editor_interface.get_base_control().get_viewport().signal_dispatch_target = null
	if not bool(observed_button_result.get("success", false)):
		return _failure("Editor ui_control click_control should support observed Button signals.")
	var observed_target_observation: Dictionary = observed_button_result.get("data", {}).get("target_observation", {})
	if not bool(observed_target_observation.get("activation_observed", false)):
		return _failure("Editor ui_control click_control should report activation_observed when Button activation signals are captured.")
	if not (observed_target_observation.get("hints", []) as Array).is_empty():
		return _failure("Editor ui_control click_control should not add no-activation hints after Button activation signals are captured.")
	var observed_signal_observation: Dictionary = observed_target_observation.get("signal_observation", {})
	if not bool(observed_signal_observation.get("activation_observed", false)):
		return _failure("Editor ui_control click_control should report activation signal evidence separately.")
	if not bool(observed_signal_observation.get("input_observed", false)):
		return _failure("Editor ui_control click_control should treat Button down/up signals as click input evidence.")
	var observed_signals: Dictionary = observed_signal_observation.get("signals", {})
	if int(observed_signals.get("button_down", 0)) != 1:
		return _failure("Editor ui_control click_control should count the observed Button down signal.")
	if int(observed_signals.get("button_up", 0)) != 1:
		return _failure("Editor ui_control click_control should count the observed Button up signal.")
	if int(observed_signals.get("pressed", 0)) != 1:
		return _failure("Editor ui_control click_control should count the observed Button pressed signal.")
	if int(observed_signals.get("gui_input", 0)) != 2:
		return _failure("Editor ui_control click_control should count press and release gui_input events.")

	editor_interface.get_base_control().get_viewport().signal_dispatch_target = input_only_button
	editor_interface.get_base_control().get_viewport().signal_dispatch_emits_activation = false
	var input_only_button_result: Dictionary = executor.execute("ui_control", {
		"action": "click_control",
		"target_path": input_only_button_path
	})
	editor_interface.get_base_control().get_viewport().signal_dispatch_target = null
	editor_interface.get_base_control().get_viewport().signal_dispatch_emits_activation = true
	if not bool(input_only_button_result.get("success", false)):
		return _failure("Editor ui_control click_control should support input-only Button signal observation.")
	var input_only_target_observation: Dictionary = input_only_button_result.get("data", {}).get("target_observation", {})
	if bool(input_only_target_observation.get("activation_observed", true)):
		return _failure("Editor ui_control click_control should not report activation_observed from Button down/up input alone.")
	if (input_only_target_observation.get("hints", []) as Array).is_empty():
		return _failure("Editor ui_control click_control should hint when Button input arrives without observable activation.")
	var input_only_signal_observation: Dictionary = input_only_target_observation.get("signal_observation", {})
	if bool(input_only_signal_observation.get("activation_observed", true)):
		return _failure("Editor ui_control click_control should keep activation evidence false without pressed or toggled signals.")
	if not bool(input_only_signal_observation.get("input_observed", false)):
		return _failure("Editor ui_control click_control should still report input_observed for Button down/up input.")
	var input_only_signals: Dictionary = input_only_signal_observation.get("signals", {})
	if int(input_only_signals.get("button_down", 0)) != 1 or int(input_only_signals.get("button_up", 0)) != 1:
		return _failure("Editor ui_control click_control should count input-only Button down/up signals.")
	if int(input_only_signals.get("pressed", 0)) != 0:
		return _failure("Editor ui_control click_control should not synthesize pressed for input-only Button observation.")

	var motion_start_event_count := pushed_events.size()
	var hover_control_result: Dictionary = executor.execute("ui_control", {
		"action": "hover_control",
		"target_path": search_field_path,
		"local_x": 10,
		"local_y": 8
	})
	if not bool(hover_control_result.get("success", false)):
		return _failure("Editor ui_control hover_control failed through the split service path.")
	var leave_control_result: Dictionary = executor.execute("ui_control", {
		"action": "leave_control",
		"target_path": search_field_path
	})
	if not bool(leave_control_result.get("success", false)):
		return _failure("Editor ui_control leave_control failed through the split service path.")
	if pushed_events.size() != motion_start_event_count + 2:
		return _failure("Editor ui_control hover/leave actions should dispatch mouse motion input events.")
	if not (pushed_events[motion_start_event_count] is InputEventMouseMotion) or Vector2(pushed_events[motion_start_event_count].position) != Vector2(34, 32):
		return _failure("Editor ui_control hover_control should dispatch mouse motion at the requested local point.")
	if not (pushed_events[motion_start_event_count + 1] is InputEventMouseMotion) or Vector2(pushed_events[motion_start_event_count + 1].position) == Vector2(34, 32):
		return _failure("Editor ui_control leave_control should dispatch mouse motion away from the hovered point.")
	var invalid_leave_control_result: Dictionary = executor.execute("ui_control", {
		"action": "leave_control",
		"target_path": search_field_path,
		"local_x": 4,
		"local_y": 4
	})
	if bool(invalid_leave_control_result.get("success", false)):
		return _failure("Editor ui_control leave_control should reject explicit positions inside the control rect.")
	var invalid_hover_edge_result: Dictionary = executor.execute("ui_control", {
		"action": "hover_control",
		"target_path": search_field_path,
		"local_x": 160,
		"local_y": 24
	})
	if bool(invalid_hover_edge_result.get("success", false)):
		return _failure("Editor ui_control hover_control should reject right/bottom edge coordinates outside the control rect.")
	var full_viewport_panel := FakeUiControl.new("FullViewportPanel", "PanelContainer", Rect2(0, 0, 320, 180))
	editor_interface.get_base_control().add_popup_child(full_viewport_panel)
	var full_viewport_leave_result: Dictionary = executor.execute("ui_control", {
		"action": "leave_control",
		"target_path": str(full_viewport_panel.get_path())
	})
	if not bool(full_viewport_leave_result.get("success", false)):
		return _failure("Editor ui_control leave_control should resolve an outside fallback for full-viewport controls.")
	var full_leave_position := Vector2(pushed_events[pushed_events.size() - 1].position)
	if full_viewport_panel.get_global_rect().has_point(full_leave_position):
		return _failure("Editor ui_control leave_control should dispatch outside a full-viewport control rect.")

	var tab_container_path := str(mcp_tabs.get_path())
	var activate_tab_result: Dictionary = executor.execute("ui_control", {
		"action": "activate_ui",
		"target_path": tab_container_path,
		"tab_title": "ConfigTab",
		"path": "user://editor_executor_activate_tab.png"
	})
	if not bool(activate_tab_result.get("success", false)):
		return _failure("Editor ui_control activate_ui should switch a TabContainer by child tab title.")
	if mcp_tabs.current_tab != 2 or not config_tab.visible or server_tab.visible:
		return _failure("Editor ui_control activate_ui should set current_tab and update visible tab content.")
	if str(activate_tab_result.get("data", {}).get("active_path", "")) != str(config_tab.get_path()):
		return _failure("Editor ui_control activate_ui should return the active tab control path.")
	var activate_tab_capture_path := ProjectSettings.globalize_path(str(activate_tab_result.get("data", {}).get("capture", {}).get("path", "")))
	if not FileAccess.file_exists(activate_tab_capture_path):
		return _failure("Editor ui_control activate_ui should capture the activated tab when path is provided.")
	if not str(activate_tab_result.get("data", {}).get("capture", {}).get("path", "")).begins_with("user://godot_dotnet_mcp/captures/editor_controls/"):
		return _failure("Editor ui_control activate_ui should normalize root-level user:// PNG paths into the managed control capture directory.")
	var tab_summary_result: Dictionary = executor.execute("ui_control", {
		"action": "list_visible",
		"class_name": "TabContainer",
		"include_hidden": true
	})
	if not bool(tab_summary_result.get("success", false)):
		return _failure("Editor ui_control list_visible should enumerate TabContainer controls.")
	var tab_summary := _find_control_summary(tab_summary_result.get("data", {}).get("controls", []), tab_container_path)
	if tab_summary.is_empty():
		return _failure("Editor ui_control list_visible should include the MCP TabContainer.")
	if int(tab_summary.get("tab_count", 0)) != 3 or int(tab_summary.get("current_tab_index", -1)) != 2:
		return _failure("Editor ui_control list_visible should expose TabContainer count and current index metadata.")
	var tab_entries: Array = tab_summary.get("tabs", [])
	if tab_entries.size() != 3 or not bool((tab_entries[2] as Dictionary).get("current", false)) or str((tab_entries[2] as Dictionary).get("title", "")) != "配置":
		return _failure("Editor ui_control list_visible should expose TabContainer tab title/current metadata.")

	var activate_semantic_result: Dictionary = executor.execute("ui_control", {
		"action": "activate_ui",
		"semantic_path": "MCPDock/tools"
	})
	if not bool(activate_semantic_result.get("success", false)):
		return _failure("Editor ui_control activate_ui should support MCPDock/tools semantic path.")
	if mcp_tabs.current_tab != 1 or not tools_tab.visible or config_tab.visible:
		return _failure("Editor ui_control activate_ui semantic path should switch to the requested MCPDock tab.")
	if str(activate_semantic_result.get("data", {}).get("semantic_path", "")) != "MCPDock/tools":
		return _failure("Editor ui_control activate_ui should return the semantic path it activated.")
	var activate_short_semantic_result: Dictionary = executor.execute("ui_control", {
		"action": "activate_ui",
		"semantic_path": "MCP/config"
	})
	if not bool(activate_short_semantic_result.get("success", false)):
		return _failure("Editor ui_control activate_ui should support MCP/config semantic path.")
	if mcp_tabs.current_tab != 2 or not config_tab.visible or tools_tab.visible:
		return _failure("Editor ui_control activate_ui MCP semantic path should switch to the requested tab.")

	var list_menus_result: Dictionary = executor.execute("ui_control", {
		"action": "list_menus",
		"text_query": "Project"
	})
	if not bool(list_menus_result.get("success", false)):
		return _failure("Editor ui_control list_menus failed through the split service path.")
	if int(list_menus_result.get("data", {}).get("count", 0)) != 1:
		return _failure("Editor ui_control list_menus should return the visible Project menu.")
	var listed_menu: Dictionary = list_menus_result.get("data", {}).get("menus", [{}])[0]
	if int(listed_menu.get("item_count", 0)) != 6:
		return _failure("Editor ui_control list_menus should expose PopupMenu item metadata.")
	var listed_menu_items: Array = listed_menu.get("items", [])
	if listed_menu_items.size() < 6 or not bool((listed_menu_items[4] as Dictionary).get("has_submenu", false)) or not bool((listed_menu_items[5] as Dictionary).get("has_submenu", false)):
		return _failure("Editor ui_control list_menus should expose submenu item metadata.")

	var open_menu_result: Dictionary = executor.execute("ui_control", {
		"action": "open_menu",
		"menu_title": "Project"
	})
	if not bool(open_menu_result.get("success", false)):
		return _failure("Editor ui_control open_menu should open a MenuButton by title.")
	if not bool(project_menu.get_popup().visible):
		return _failure("Editor ui_control open_menu should make the MenuButton popup visible.")

	var select_menu_result: Dictionary = executor.execute("ui_control", {
		"action": "select_menu_item",
		"target_path": str(project_menu.get_path()),
		"item_text": "Project Settings..."
	})
	if not bool(select_menu_result.get("success", false)):
		return _failure("Editor ui_control select_menu_item should select a PopupMenu item by text.")
	if int(project_menu.get_popup().activated_index) != 0:
		return _failure("Editor ui_control select_menu_item should activate the matched PopupMenu item index.")
	var disabled_menu_result: Dictionary = executor.execute("ui_control", {
		"action": "select_menu_item",
		"menu_title": "Project",
		"item_text": "Disabled Item"
	})
	if bool(disabled_menu_result.get("success", false)):
		return _failure("Editor ui_control select_menu_item should reject disabled PopupMenu items.")
	var separator_menu_result: Dictionary = executor.execute("ui_control", {
		"action": "select_menu_item",
		"menu_title": "Project",
		"item_text": "---"
	})
	if bool(separator_menu_result.get("success", false)):
		return _failure("Editor ui_control select_menu_item should reject separator PopupMenu items.")
	var submenu_menu_result: Dictionary = executor.execute("ui_control", {
		"action": "select_menu_item",
		"menu_title": "Project",
		"item_text": "More Tools"
	})
	if bool(submenu_menu_result.get("success", false)) or int(project_menu.get_popup().activated_index) != 0:
		return _failure("Editor ui_control select_menu_item should reject submenu PopupMenu items without activating them.")
	var node_submenu_menu_result: Dictionary = executor.execute("ui_control", {
		"action": "select_menu_item",
		"menu_title": "Project",
		"item_text": "Node Backed Tools"
	})
	if bool(node_submenu_menu_result.get("success", false)) or int(project_menu.get_popup().activated_index) != 0:
		return _failure("Editor ui_control select_menu_item should reject node-backed submenu PopupMenu items without activating them.")

	var activate_bottom_result: Dictionary = executor.execute("ui_control", {
		"action": "activate_ui",
		"bottom_panel_title": "Output",
		"path": "user://editor_executor_bottom_panel.png"
	})
	if not bool(activate_bottom_result.get("success", false)):
		return _failure("Editor ui_control activate_ui should support bottom panel activation by title.")
	if editor_plugin.visible_bottom_panel != output_panel or not output_panel.visible:
		return _failure("Editor ui_control activate_ui should call make_bottom_panel_item_visible on the requested panel.")
	if str(activate_bottom_result.get("data", {}).get("active_path", "")) != str(output_panel.get_path()):
		return _failure("Editor ui_control activate_ui should return the active bottom panel path.")
	var bottom_capture_path := ProjectSettings.globalize_path(str(activate_bottom_result.get("data", {}).get("capture", {}).get("path", "")))
	if not FileAccess.file_exists(bottom_capture_path):
		return _failure("Editor ui_control activate_ui should capture the activated bottom panel when path is provided.")
	if not str(activate_bottom_result.get("data", {}).get("capture", {}).get("path", "")).begins_with("user://godot_dotnet_mcp/captures/editor_controls/"):
		return _failure("Editor ui_control activate_ui should normalize bottom panel captures into the managed control capture directory.")

	var popup_list_result: Dictionary = executor.execute("popup", {"action": "list_visible"})
	if not bool(popup_list_result.get("success", false)):
		return _failure("Editor popup list_visible failed through the split service path.")
	if int(popup_list_result.get("data", {}).get("count", 0)) != 1:
		return _failure("Editor popup list_visible should report one visible popup root.")
	var popup_summary: Dictionary = popup_list_result.get("data", {}).get("popups", [{}])[0]
	if str(popup_summary.get("parent_path", "")).is_empty() or not popup_summary.has("rect"):
		return _failure("Editor popup list_visible should expose popup parent_path and rect metadata.")
	if str(popup_summary.get("text", "")) != "":
		return _failure("Editor popup list_visible should expose popup text separately from title.")
	var popup_items: Array = popup_summary.get("items", [])
	if popup_items.size() != 5 or str(popup_items[0].get("text", "")) != "Rename":
		return _failure("Editor popup list_visible should expose PopupMenu item metadata.")
	if not bool((popup_items[4] as Dictionary).get("has_submenu", false)) or str((popup_items[4] as Dictionary).get("submenu", "")) != "MoreMenu":
		return _failure("Editor popup list_visible should mark PopupMenu submenu rows.")
	var popup_root_path := str(popup_list_result.get("data", {}).get("popups", [{}])[0].get("node_path", ""))
	var popup_button_path := "%s/ConfirmButton" % popup_root_path
	var popup_input_path := "%s/SearchInput" % popup_root_path

	var get_popup_result: Dictionary = executor.execute("popup", {
		"action": "get_popup",
		"target_path": popup_input_path
	})
	if not bool(get_popup_result.get("success", false)):
		return _failure("Editor popup get_popup should fetch a visible popup root from a child target path.")
	if str(get_popup_result.get("data", {}).get("popup_path", "")) != popup_root_path:
		return _failure("Editor popup get_popup should resolve the visible popup root path.")
	if str(get_popup_result.get("data", {}).get("popup", {}).get("node_path", "")) != popup_root_path:
		return _failure("Editor popup get_popup should return the popup root summary.")

	var capture_popup_result: Dictionary = executor.execute("popup", {
		"action": "capture_popup",
		"target_path": popup_input_path,
		"path": "user://editor_executor_contract_popup.png"
	})
	if not bool(capture_popup_result.get("success", false)):
		return _failure("Editor popup capture_popup should capture a visible popup root from a child target path.")
	var capture_popup_data: Dictionary = capture_popup_result.get("data", {})
	var capture_popup_path := ProjectSettings.globalize_path(str(capture_popup_data.get("path", "")))
	if not FileAccess.file_exists(capture_popup_path):
		return _failure("Editor popup capture_popup did not create the PNG file.")
	if not str(capture_popup_data.get("path", "")).begins_with("user://godot_dotnet_mcp/captures/editor_controls/"):
		return _failure("Editor popup capture_popup should normalize root-level user:// PNG paths into the managed control capture directory.")
	if str(capture_popup_data.get("capture_mode", "")) != "popup":
		return _failure("Editor popup capture_popup should report capture_mode=popup.")
	if int(capture_popup_data.get("width", 0)) != 100 or int(capture_popup_data.get("height", 0)) != 24:
		return _failure("Editor popup capture_popup should crop to the visible popup root rect.")

	var popup_select_by_text_result: Dictionary = executor.execute("popup", {
		"action": "select_item",
		"target_path": popup_root_path,
		"text": "Rename"
	})
	if not bool(popup_select_by_text_result.get("success", false)):
		return _failure("Editor popup select_item should select a visible PopupMenu item by exact text.")
	if popup_root.selected_index != 0 or int(popup_select_by_text_result.get("data", {}).get("selected_item", {}).get("id", -1)) != 101:
		return _failure("Editor popup select_item should activate and return the selected item metadata.")

	var popup_select_by_id_result: Dictionary = executor.execute("popup", {
		"action": "select_item",
		"target_path": popup_root_path,
		"id": 104
	})
	if not bool(popup_select_by_id_result.get("success", false)) or popup_root.selected_index != 3:
		return _failure("Editor popup select_item should select a visible PopupMenu item by id.")

	var popup_select_conflict_result: Dictionary = executor.execute("popup", {
		"action": "select_item",
		"target_path": popup_root_path,
		"index": 0,
		"id": 104
	})
	if bool(popup_select_conflict_result.get("success", false)) or popup_root.selected_index != 3:
		return _failure("Editor popup select_item should reject conflicting item selectors without activating a new item.")
	var popup_select_empty_text_conflict_result: Dictionary = executor.execute("popup", {
		"action": "select_item",
		"target_path": popup_root_path,
		"index": 0,
		"text": ""
	})
	if bool(popup_select_empty_text_conflict_result.get("success", false)) or popup_root.selected_index != 3:
		return _failure("Editor popup select_item should treat an empty text field as a conflicting selector when index is also provided.")
	var popup_select_id_text_conflict_result: Dictionary = executor.execute("popup", {
		"action": "select_item",
		"target_path": popup_root_path,
		"id": 104,
		"text": "Rename"
	})
	if bool(popup_select_id_text_conflict_result.get("success", false)) or popup_root.selected_index != 3:
		return _failure("Editor popup select_item should reject id and text selectors when both are provided.")
	var popup_select_all_conflict_result: Dictionary = executor.execute("popup", {
		"action": "select_item",
		"target_path": popup_root_path,
		"index": 0,
		"id": 104,
		"text": "Rename"
	})
	if bool(popup_select_all_conflict_result.get("success", false)) or popup_root.selected_index != 3:
		return _failure("Editor popup select_item should reject index, id, and text selectors when all are provided.")
	var popup_select_invalid_index_result: Dictionary = executor.execute("popup", {
		"action": "select_item",
		"target_path": popup_root_path,
		"index": "0"
	})
	if bool(popup_select_invalid_index_result.get("success", false)) or popup_root.selected_index != 3:
		return _failure("Editor popup select_item should reject string index selectors instead of coercing them.")
	var popup_select_invalid_id_result: Dictionary = executor.execute("popup", {
		"action": "select_item",
		"target_path": popup_root_path,
		"id": 104.5
	})
	if bool(popup_select_invalid_id_result.get("success", false)) or popup_root.selected_index != 3:
		return _failure("Editor popup select_item should reject fractional id selectors instead of coercing them.")

	var legacy_popup := FakeLegacyPopupMenu.new()
	executor._notification_tools._activate_popup_menu_item(legacy_popup, 2, {"id": -1})
	if legacy_popup.emitted_index != 2 or legacy_popup.emitted_id != 2:
		legacy_popup.dispose()
		return _failure("Editor popup select_item fallback should emit the item index for negative PopupMenu ids.")
	legacy_popup.dispose()

	var popup_select_disabled_result: Dictionary = executor.execute("popup", {
		"action": "select_item",
		"target_path": popup_root_path,
		"index": 1
	})
	if bool(popup_select_disabled_result.get("success", false)):
		return _failure("Editor popup select_item should reject disabled PopupMenu items.")

	var popup_select_separator_result: Dictionary = executor.execute("popup", {
		"action": "select_item",
		"target_path": popup_root_path,
		"index": 2
	})
	if bool(popup_select_separator_result.get("success", false)):
		return _failure("Editor popup select_item should reject PopupMenu separators.")

	var popup_select_submenu_result: Dictionary = executor.execute("popup", {
		"action": "select_item",
		"target_path": popup_root_path,
		"index": 4
	})
	if bool(popup_select_submenu_result.get("success", false)) or popup_root.selected_index != 3 or not bool(popup_root.visible):
		return _failure("Editor popup select_item should reject submenu rows without activating or hiding the parent menu.")

	var hidden_popup_select_result: Dictionary = executor.execute("popup", {
		"action": "select_item",
		"target_path": str(hidden_popup_root.get_path()),
		"index": 0
	})
	if bool(hidden_popup_select_result.get("success", false)):
		return _failure("Editor popup select_item should reject hidden PopupMenu roots.")

	var popup_press_result: Dictionary = executor.execute("popup", {
		"action": "press_button",
		"target_path": popup_button_path
	})
	if not bool(popup_press_result.get("success", false)):
		return _failure("Editor popup press_button failed through the split service path.")
	if not bool(popup_button.pressed):
		return _failure("Editor popup press_button should activate the target button.")

	var popup_text_result: Dictionary = executor.execute("popup", {
		"action": "set_text",
		"target_path": popup_input_path,
		"text": "NewValue"
	})
	if not bool(popup_text_result.get("success", false)):
		return _failure("Editor popup set_text failed through the split service path.")
	if popup_input.text != "NewValue":
		return _failure("Editor popup set_text should update the popup input value.")

	var popup_close_result: Dictionary = executor.execute("popup", {
		"action": "close_popup",
		"target_path": popup_root_path
	})
	if not bool(popup_close_result.get("success", false)):
		return _failure("Editor popup close_popup failed through the split service path.")
	if popup_root.visible:
		return _failure("Editor popup close_popup should hide the popup root.")

	var hidden_popup_result: Dictionary = executor.execute("popup", {
		"action": "press_button",
		"target_path": str(hidden_popup_button.get_path())
	})
	if bool(hidden_popup_result.get("success", false)):
		return _failure("Editor popup press_button should reject targets inside hidden popup roots.")

	var non_popup_button_result: Dictionary = executor.execute("popup", {
		"action": "press_button",
		"target_path": str(non_popup_button.get_path())
	})
	if bool(non_popup_button_result.get("success", false)):
		return _failure("Editor popup press_button should reject targets outside popup roots.")

	var non_popup_input_result: Dictionary = executor.execute("popup", {
		"action": "set_text",
		"target_path": str(non_popup_input.get_path()),
		"text": "ToolbarNew"
	})
	if bool(non_popup_input_result.get("success", false)):
		return _failure("Editor popup set_text should reject targets outside popup roots.")

	var edit_object_result: Dictionary = executor.execute("inspector", {
		"action": "edit_object",
		"path": "Target"
	})
	if not bool(edit_object_result.get("success", false)):
		return _failure("Editor inspector edit_object failed through the split service path.")
	var selected_property_result: Dictionary = executor.execute("inspector", {"action": "get_selected_property"})
	if str(selected_property_result.get("data", {}).get("selected_path", "")) != "speed":
		return _failure("Editor inspector get_selected_property returned an unexpected value.")

	var select_file_result: Dictionary = executor.execute("filesystem", {
		"action": "select_file",
		"path": "res://scenes/main.tscn"
	})
	if not bool(select_file_result.get("success", false)):
		return _failure("Editor filesystem select_file failed through the split service path.")
	var selected_files_result: Dictionary = executor.execute("filesystem", {"action": "get_selected"})
	if int(selected_files_result.get("data", {}).get("count", 0)) != 1:
		return _failure("Editor filesystem get_selected should report one selected file.")
	var reimport_result: Dictionary = executor.execute("filesystem", {
		"action": "reimport",
		"paths": ["res://art/icon.png"]
	})
	if not bool(reimport_result.get("success", false)):
		return _failure("Editor filesystem reimport should accept common importable resource paths.")
	if editor_interface.get_resource_filesystem().last_reimport_paths.size() != 1 or editor_interface.get_resource_filesystem().last_reimport_paths[0] != "res://art/icon.png":
		return _failure("Editor filesystem reimport should pass normalized importable paths to EditorFileSystem.")
	var reimport_call_count: int = editor_interface.get_resource_filesystem().last_reimport_paths.size()
	var project_settings_reimport: Dictionary = executor.execute("filesystem", {
		"action": "reimport",
		"paths": ["res://project.godot"]
	})
	if bool(project_settings_reimport.get("success", false)):
		return _failure("Editor filesystem reimport should reject project.godot as not importable.")
	if str(project_settings_reimport.get("data", {}).get("error_code", "")) != "not_importable_resource":
		return _failure("Editor filesystem reimport should expose not_importable_resource for project.godot.")
	if str(project_settings_reimport.get("data", {}).get("reason", "")) != "project_settings_file":
		return _failure("Editor filesystem reimport should explain that project.godot is project settings.")
	if editor_interface.get_resource_filesystem().last_reimport_paths.size() != reimport_call_count:
		return _failure("Editor filesystem reimport should not call EditorFileSystem for project.godot.")
	var text_reimport: Dictionary = executor.execute("filesystem", {
		"action": "reimport",
		"paths": ["notes.txt"]
	})
	if bool(text_reimport.get("success", false)):
		return _failure("Editor filesystem reimport should reject text files as not importable.")
	if str(text_reimport.get("data", {}).get("reason", "")) != "text_file":
		return _failure("Editor filesystem reimport should report a stable reason for text files.")
	if editor_interface.get_resource_filesystem().last_reimport_paths.size() != reimport_call_count:
		return _failure("Editor filesystem reimport should not call EditorFileSystem for rejected text files.")
	var outside_project_reimport: Dictionary = executor.execute("filesystem", {
		"action": "reimport",
		"paths": ["user://cache/icon.png"]
	})
	if bool(outside_project_reimport.get("success", false)):
		return _failure("Editor filesystem reimport should reject paths outside res://.")
	if str(outside_project_reimport.get("data", {}).get("reason", "")) != "outside_project":
		return _failure("Editor filesystem reimport should preserve outside_project for non-res schemes.")
	if editor_interface.get_resource_filesystem().last_reimport_paths.size() != reimport_call_count:
		return _failure("Editor filesystem reimport should not call EditorFileSystem for paths outside res://.")

	var screenshot_result: Dictionary = executor.execute("screenshot", {
		"action": "capture",
		"path": "user://editor_executor_contract_screenshot.png"
	})
	if not bool(screenshot_result.get("success", false)):
		return _failure("Editor screenshot capture failed through the split service path.")
	var screenshot_data: Dictionary = screenshot_result.get("data", {})
	var screenshot_path := ProjectSettings.globalize_path(str(screenshot_data.get("path", "")))
	if not FileAccess.file_exists(screenshot_path):
		return _failure("Editor screenshot capture did not create the PNG file.")
	if not str(screenshot_data.get("path", "")).begins_with("user://godot_dotnet_mcp/captures/editor/"):
		return _failure("Editor screenshot capture should normalize root-level user:// PNG paths into the managed editor capture directory.")
	if int(screenshot_data.get("width", 0)) != 320 or int(screenshot_data.get("height", 0)) != 180:
		return _failure("Editor screenshot capture returned unexpected dimensions.")

	var region_screenshot_result: Dictionary = executor.execute("screenshot", {
		"action": "capture",
		"path": "user://editor_executor_contract_region.png",
		"x": 10,
		"y": 20,
		"width": 64,
		"height": 48
	})
	if not bool(region_screenshot_result.get("success", false)):
		return _failure("Editor screenshot region capture failed through the split service path.")
	var region_screenshot_data: Dictionary = region_screenshot_result.get("data", {})
	if str(region_screenshot_data.get("capture_mode", "")) != "region":
		return _failure("Editor screenshot region capture should report capture_mode=region.")
	if int(region_screenshot_data.get("width", 0)) != 64 or int(region_screenshot_data.get("height", 0)) != 48:
		return _failure("Editor screenshot region capture returned unexpected cropped dimensions.")

	var plugin_list_result: Dictionary = executor.execute("plugin", {"action": "list"})
	if not bool(plugin_list_result.get("success", false)):
		return _failure("Editor plugin list failed through the split service path.")
	var listed_plugins: Array = plugin_list_result.get("data", {}).get("plugins", [])
	if not _has_plugin_summary(listed_plugins, "diagnostic_plugin"):
		return _failure("Editor plugin list should include plugin.cfg metadata and diagnostics for fixture plugins.")

	var enable_plugin_result: Dictionary = executor.execute("plugin", {
		"action": "enable",
		"plugin": "diagnostic_plugin"
	})
	if not bool(enable_plugin_result.get("success", false)):
		return _failure("Editor plugin enable failed through the split service path.")
	var enable_plugin_data: Dictionary = enable_plugin_result.get("data", {})
	if not bool(enable_plugin_data.get("editor_enabled", false)) or not bool(enable_plugin_data.get("setting_enabled", false)):
		return _failure("Editor plugin enable should return editor-session and project-setting diagnostics.")
	if not bool(enable_plugin_data.get("main_screen_visible", false)):
		return _failure("Editor plugin diagnostics should detect visible plugin UI labels when present.")
	var plugin_state_result: Dictionary = executor.execute("plugin", {
		"action": "is_enabled",
		"plugin": "diagnostic_plugin"
	})
	if not bool(plugin_state_result.get("data", {}).get("enabled", false)):
		return _failure("Editor plugin is_enabled should report the enabled state after enable.")
	var missing_plugin_result: Dictionary = executor.execute("plugin", {
		"action": "inspect",
		"plugin": "missing_plugin"
	})
	if bool(missing_plugin_result.get("success", false)) or str(missing_plugin_result.get("data", {}).get("error_type", "")) != "plugin_not_found":
		return _failure("Editor plugin inspect should return a structured plugin_not_found error.")
	var self_disable_result: Dictionary = executor.execute("plugin", {
		"action": "disable",
		"plugin": "godot_dotnet_mcp"
	})
	if bool(self_disable_result.get("success", false)) or not bool(self_disable_result.get("data", {}).get("self_plugin", false)):
		return _failure("Editor plugin disable should refuse to toggle the active MCP plugin by default.")

	return {
		"name": "editor_tool_executor_contracts",
		"success": true,
		"error": "",
		"details": {
			"tool_count": tool_defs.size(),
			"godot_executable_path": executable_path,
			"project_root_path": project_root,
			"screenshot_path": screenshot_path,
			"control_capture_path": control_capture_path,
			"current_screen": str(get_screen_result.get("data", {}).get("current_screen", "")),
			"selected_property": str(selected_property_result.get("data", {}).get("selected_path", "")),
			"selected_file_count": int(selected_files_result.get("data", {}).get("count", 0))
		}
	}


func cleanup_case(tree: SceneTree) -> void:
	if _scene_root != null:
		if _scene_root.get_parent() != null:
			_scene_root.get_parent().remove_child(_scene_root)
		_scene_root.queue_free()
		_scene_root = null
		await tree.process_frame


func _build_scene_fixture(tree: SceneTree) -> Node:
	var root := Node.new()
	root.name = "EditorExecutorContracts"
	tree.root.add_child(root)

	var target := Node.new()
	target.name = "Target"
	root.add_child(target)
	target.owner = root

	return root


func _ensure_editor_plugin_fixture() -> void:
	var root_dir := DirAccess.open("res://")
	if root_dir != null:
		root_dir.make_dir_recursive("addons/diagnostic_plugin")
	var file := FileAccess.open("res://addons/diagnostic_plugin/plugin.cfg", FileAccess.WRITE)
	if file != null:
		file.store_string("[plugin]\nname=\"Diagnostic Plugin\"\ndescription=\"Fixture plugin for editor diagnostics.\"\nauthor=\"Harness\"\nversion=\"1.0.0\"\nscript=\"res://addons/diagnostic_plugin/plugin.gd\"\n")
		file.close()


func _has_plugin_summary(plugins: Array, plugin_name: String) -> bool:
	for plugin in plugins:
		if plugin is Dictionary and str((plugin as Dictionary).get("plugin", (plugin as Dictionary).get("name", ""))) == plugin_name:
			return (plugin as Dictionary).has("editor_enabled") and (plugin as Dictionary).has("setting_enabled")
	return false


func _find_control_summary(controls: Array, path: String) -> Dictionary:
	for control in controls:
		if control is Dictionary and str((control as Dictionary).get("path", "")) == path:
			return control as Dictionary
	return {}


func _failure(message: String) -> Dictionary:
	return {
		"name": "editor_tool_executor_contracts",
		"success": false,
		"error": message
	}
