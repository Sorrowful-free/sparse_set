@tool
class_name PGDECSEditorDebuggerTab
extends VBoxContainer

const Utils = preload("res://addons/pgdecs_debugger/core/pgdecs_debugger_utils.gd")
const Protocol = preload("res://addons/pgdecs_debugger/core/pgdecs_debugger_protocol.gd")

enum PageSelectionMode {
	PRESERVE,
	FIRST,
	LAST,
}

var _debugger_session: EditorDebuggerSession
var _next_request_id: int = 1

var _world_option: OptionButton
var _refresh_worlds_button: Button
var _schema_summary_label: Label
var _with_list: ItemList
var _without_list: ItemList
var _refresh_entities_button: Button
var _entity_list: ItemList
var _page_spin: SpinBox
var _prev_page_button: Button
var _next_page_button: Button
var _page_info_label: Label
var _status_label: Label

var _entity_title_label: Label
var _copy_handle_button: Button
var _alive_label: Label
var _prev_entity_button: Button
var _next_entity_button: Button
var _poll_check: CheckBox
var _poll_hz_spin: SpinBox
var _poll_timer: Timer
var _inspector_tree: Tree

var _active_world_id: int = 0
var _active_world_path: String = ""
var _schema_entries: Array = []
var _entity_ids: Array[int] = []
var _selected_entity_id: int = 0
var _selected_index_in_page: int = -1
var _total_count: int = 0
var _page: int = 0
var _page_count: int = 0
var _page_size: int = Utils.DEFAULT_PAGE_SIZE
var _pending_page_selection: PageSelectionMode = PageSelectionMode.PRESERVE
var _pending_requests: Dictionary = {}
var _session_active: bool = false


func _ready() -> void:
	if _refresh_worlds_button == null:
		_build_ui()


func set_debugger_session(session: EditorDebuggerSession) -> void:
	_debugger_session = session


func on_session_started() -> void:
	_session_active = true
	_clear_world_state()
	_set_status("Session started. Discovering ECS worlds…")
	_send_request("ping", {})
	_send_request("list_worlds", {})


func on_session_stopped() -> void:
	_session_active = false
	_pending_requests.clear()
	_stop_polling()
	_clear_world_state()
	_set_status("Session stopped")


func handle_response(response: Dictionary) -> void:
	var request_id: int = int(response.get("request_id", 0))
	var op: String = str(response.get("op", ""))
	if request_id <= 0 or not _pending_requests.has(request_id):
		return
	var expected_op: String = str(_pending_requests[request_id])
	_pending_requests.erase(request_id)
	if expected_op != op:
		return
	if not bool(response.get("ok", false)):
		_set_status("PGDECS error: %s" % str(response.get("error", "unknown error")))
		return
	var payload: Dictionary = response.get("payload", {})
	match op:
		"ping":
			pass
		"list_worlds":
			_handle_worlds_response(payload)
		"get_schema":
			_handle_schema_response(payload)
		"refresh_entities", "get_entities_page":
			_handle_entity_page_response(payload)
		"get_entity":
			_handle_entity_response(payload)


func _build_ui() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 6)

	_status_label = Label.new()
	_status_label.text = "No active game session"
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_status_label)

	var split: HSplitContainer = HSplitContainer.new()
	split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(split)

	var left: VBoxContainer = VBoxContainer.new()
	left.custom_minimum_size = Vector2(430, 0)
	left.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_child(left)

	var world_row: HBoxContainer = HBoxContainer.new()
	left.add_child(world_row)
	var world_label: Label = Label.new()
	world_label.text = "World:"
	world_row.add_child(world_label)
	_world_option = OptionButton.new()
	_world_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_world_option.item_selected.connect(_on_world_selected)
	world_row.add_child(_world_option)
	_refresh_worlds_button = Button.new()
	_refresh_worlds_button.text = "Scan"
	_refresh_worlds_button.tooltip_text = "Scan the running SceneTree for ECSWorld nodes"
	_refresh_worlds_button.pressed.connect(_on_scan_worlds_pressed)
	world_row.add_child(_refresh_worlds_button)

	_schema_summary_label = Label.new()
	_schema_summary_label.text = "Schema: not loaded"
	left.add_child(_schema_summary_label)

	var filters_box: HBoxContainer = HBoxContainer.new()
	filters_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_child(filters_box)
	_with_list = _create_filter_list(filters_box, "With component/tag ids")
	_without_list = _create_filter_list(filters_box, "Without component/tag ids")

	_refresh_entities_button = Button.new()
	_refresh_entities_button.text = "Refresh Entity List"
	_refresh_entities_button.tooltip_text = (
		"Runs the query in the game and replaces the cached server-side snapshot"
	)
	_refresh_entities_button.pressed.connect(_on_refresh_entities_pressed)
	left.add_child(_refresh_entities_button)

	var entity_label: Label = Label.new()
	entity_label.text = "Entities (index#generation)"
	left.add_child(entity_label)
	_entity_list = ItemList.new()
	_entity_list.select_mode = ItemList.SELECT_SINGLE
	_entity_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_entity_list.item_selected.connect(_on_entity_item_selected)
	left.add_child(_entity_list)

	var page_row: HBoxContainer = HBoxContainer.new()
	left.add_child(page_row)
	_prev_page_button = Button.new()
	_prev_page_button.text = "< Page"
	_prev_page_button.pressed.connect(_on_prev_page_pressed)
	page_row.add_child(_prev_page_button)
	_page_spin = SpinBox.new()
	_page_spin.min_value = 1
	_page_spin.max_value = 1
	_page_spin.step = 1
	_page_spin.value_changed.connect(_on_page_spin_changed)
	page_row.add_child(_page_spin)
	_next_page_button = Button.new()
	_next_page_button.text = "Page >"
	_next_page_button.pressed.connect(_on_next_page_pressed)
	page_row.add_child(_next_page_button)
	_page_info_label = Label.new()
	_page_info_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_page_info_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_page_info_label.text = "0 entities"
	page_row.add_child(_page_info_label)

	var right: VBoxContainer = VBoxContainer.new()
	right.custom_minimum_size = Vector2(390, 0)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_child(right)

	var inspector_header: HBoxContainer = HBoxContainer.new()
	right.add_child(inspector_header)
	_entity_title_label = Label.new()
	_entity_title_label.text = "No entity selected"
	_entity_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	inspector_header.add_child(_entity_title_label)
	_copy_handle_button = Button.new()
	_copy_handle_button.text = "Copy raw handle"
	_copy_handle_button.disabled = true
	_copy_handle_button.pressed.connect(_on_copy_handle_pressed)
	inspector_header.add_child(_copy_handle_button)

	_alive_label = Label.new()
	_alive_label.text = "Alive: —"
	right.add_child(_alive_label)

	var entity_nav: HBoxContainer = HBoxContainer.new()
	right.add_child(entity_nav)
	_prev_entity_button = Button.new()
	_prev_entity_button.text = "Previous entity"
	_prev_entity_button.pressed.connect(_on_previous_entity_pressed)
	entity_nav.add_child(_prev_entity_button)
	_next_entity_button = Button.new()
	_next_entity_button.text = "Next entity"
	_next_entity_button.pressed.connect(_on_next_entity_pressed)
	entity_nav.add_child(_next_entity_button)
	_poll_check = CheckBox.new()
	_poll_check.text = "Poll selected"
	_poll_check.toggled.connect(_on_poll_toggled)
	entity_nav.add_child(_poll_check)
	_poll_hz_spin = SpinBox.new()
	_poll_hz_spin.min_value = 1
	_poll_hz_spin.max_value = 5
	_poll_hz_spin.step = 1
	_poll_hz_spin.value = 2
	_poll_hz_spin.suffix = "Hz"
	_poll_hz_spin.value_changed.connect(_on_poll_hz_changed)
	entity_nav.add_child(_poll_hz_spin)

	_inspector_tree = Tree.new()
	_inspector_tree.columns = 2
	_inspector_tree.set_column_expand(0, true)
	_inspector_tree.set_column_expand(1, true)
	_inspector_tree.column_titles_visible = false
	_inspector_tree.hide_root = true
	_inspector_tree.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_inspector_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_child(_inspector_tree)

	_poll_timer = Timer.new()
	_poll_timer.wait_time = 0.5
	_poll_timer.timeout.connect(_on_poll_timer_timeout)
	add_child(_poll_timer)
	_update_navigation_enabled()


func _create_filter_list(parent: Control, title: String) -> ItemList:
	var box: VBoxContainer = VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(box)
	var label: Label = Label.new()
	label.text = title
	box.add_child(label)
	var list: ItemList = ItemList.new()
	list.select_mode = ItemList.SELECT_MULTI
	list.custom_minimum_size = Vector2(0, 105)
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(list)
	return list


func _set_status(text: String) -> void:
	if _status_label != null:
		_status_label.text = text


func _send_request(op: String, payload: Dictionary) -> int:
	if _debugger_session == null or not _session_active:
		return 0
	var request: Dictionary = payload.duplicate(true)
	var request_id: int = _next_request_id
	_next_request_id += 1
	request["request_id"] = request_id
	request["op"] = op
	_pending_requests[request_id] = op
	_debugger_session.send_message(Protocol.capture_message(op), [request])
	return request_id


func _clear_world_state() -> void:
	_active_world_id = 0
	_active_world_path = ""
	_schema_entries.clear()
	_entity_ids.clear()
	_selected_entity_id = 0
	_selected_index_in_page = -1
	_total_count = 0
	_page = 0
	_page_count = 0
	_pending_page_selection = PageSelectionMode.PRESERVE
	if _world_option != null:
		_world_option.clear()
	if _with_list != null:
		_with_list.clear()
		_without_list.clear()
		_entity_list.clear()
		_schema_summary_label.text = "Schema: not loaded"
		_inspector_tree.clear()
		_entity_title_label.text = "No entity selected"
		_entity_title_label.tooltip_text = ""
		_copy_handle_button.disabled = true
		_alive_label.text = "Alive: —"
		_update_page_info()
		_update_navigation_enabled()


func _on_scan_worlds_pressed() -> void:
	_send_request("list_worlds", {})


func _handle_worlds_response(payload: Dictionary) -> void:
	var worlds: Array = payload.get("worlds", [])
	var preferred_world_id: int = _active_world_id
	_world_option.clear()
	for world_variant in worlds:
		var world: Dictionary = world_variant
		var display: String = "%s — %s" % [str(world.get("name", "ECSWorld")), str(world.get("path", ""))]
		var index: int = _world_option.item_count
		_world_option.add_item(display)
		_world_option.set_item_metadata(index, int(world.get("id", 0)))
	if worlds.is_empty():
		_set_status("No ECSWorld nodes found in the running SceneTree")
		return
	var selected_index: int = 0
	for i in range(_world_option.item_count):
		if int(_world_option.get_item_metadata(i)) == preferred_world_id:
			selected_index = i
			break
	_world_option.select(selected_index)
	_select_world_by_index(selected_index)
	_set_status("Found %d ECSWorld node(s)" % worlds.size())


func _on_world_selected(index: int) -> void:
	_select_world_by_index(index)


func _select_world_by_index(index: int) -> void:
	if index < 0 or index >= _world_option.item_count:
		return
	_active_world_id = int(_world_option.get_item_metadata(index))
	_active_world_path = _world_option.get_item_text(index)
	_selected_entity_id = 0
	_selected_index_in_page = -1
	_total_count = 0
	_page = 0
	_page_count = 0
	_stop_polling()
	_entity_ids.clear()
	_entity_list.clear()
	_inspector_tree.clear()
	_update_page_info()
	_send_request("get_schema", {"world_id": _active_world_id})


func _handle_schema_response(payload: Dictionary) -> void:
	_schema_entries.clear()
	_with_list.clear()
	_without_list.clear()
	var components: Array = payload.get("components", [])
	var tags: Array = payload.get("tags", [])
	for entry_variant in components:
		_schema_entries.append(entry_variant)
	for entry_variant in tags:
		_schema_entries.append(entry_variant)
	_schema_entries.sort_custom(func(a: Variant, b: Variant) -> bool:
		return int((a as Dictionary).get("id", 0)) < int((b as Dictionary).get("id", 0))
	)
	for entry_variant in _schema_entries:
		var entry: Dictionary = entry_variant
		var id: int = int(entry.get("id", 0))
		var prefix: String = "C" if str(entry.get("kind", "")) == "component" else "T"
		var text: String = "%s %s (%d)" % [prefix, str(entry.get("name", id)), id]
		_add_filter_item(_with_list, text, id)
		_add_filter_item(_without_list, text, id)
	_schema_summary_label.text = "Schema: %d components, %d tags" % [components.size(), tags.size()]
	_set_status("Schema loaded. Press Refresh Entity List to rebuild the query snapshot.")


func _add_filter_item(list: ItemList, text: String, id: int) -> void:
	var index: int = list.item_count
	list.add_item(text)
	list.set_item_metadata(index, id)
	list.set_item_tooltip(index, "%s\nid: %d" % [text, id])


func _selected_filter_ids(list: ItemList) -> Array[int]:
	var result: Array[int] = []
	for item_index in list.get_selected_items():
		result.append(int(list.get_item_metadata(item_index)))
	result.sort()
	return result


func _entity_filter_payload() -> Dictionary:
	return {
		"world_id": _active_world_id,
		"with": _selected_filter_ids(_with_list),
		"without": _selected_filter_ids(_without_list),
		"page_size": _page_size,
	}


func _on_refresh_entities_pressed() -> void:
	_request_refresh_entities()


func _request_refresh_entities() -> void:
	if _active_world_id == 0:
		return
	_pending_page_selection = PageSelectionMode.FIRST
	var payload: Dictionary = _entity_filter_payload()
	payload["page"] = 0
	_send_request("refresh_entities", payload)


func _request_page(
	page: int, selection_mode: PageSelectionMode = PageSelectionMode.PRESERVE
) -> void:
	if _active_world_id == 0:
		return
	_pending_page_selection = selection_mode
	var payload: Dictionary = _entity_filter_payload()
	payload["page"] = page
	_send_request("get_entities_page", payload)


func _handle_entity_page_response(payload: Dictionary) -> void:
	_entity_ids.clear()
	for id_variant in payload.get("ids", []):
		_entity_ids.append(int(id_variant))
	_total_count = int(payload.get("total", 0))
	_page = int(payload.get("page", 0))
	_page_count = int(payload.get("page_count", 0))
	_page_size = int(payload.get("page_size", _page_size))
	_entity_list.clear()
	for entity_id in _entity_ids:
		var label: String = Utils.entity_label(entity_id)
		var index: int = _entity_list.item_count
		_entity_list.add_item(label)
		_entity_list.set_item_metadata(index, entity_id)
		_entity_list.set_item_tooltip(index, "raw handle: %d" % entity_id)
	_update_page_info()
	var selection_index: int = -1
	match _pending_page_selection:
		PageSelectionMode.FIRST:
			selection_index = 0 if not _entity_ids.is_empty() else -1
		PageSelectionMode.LAST:
			selection_index = _entity_ids.size() - 1
		_:
			if _selected_entity_id != 0:
				selection_index = _entity_ids.find(_selected_entity_id)
	_pending_page_selection = PageSelectionMode.PRESERVE
	if selection_index >= 0 and selection_index < _entity_ids.size():
		_entity_list.select(selection_index)
		_select_entity_row(selection_index)
	else:
		_selected_entity_id = 0
		_selected_index_in_page = -1
		_update_navigation_enabled()
		_inspector_tree.clear()
		_entity_title_label.text = "No entity selected"
		_copy_handle_button.disabled = true
		_alive_label.text = "Alive: —"


func _update_page_info() -> void:
	if _page_info_label == null:
		return
	var displayed_page: int = _page + 1 if _total_count > 0 else 0
	_page_info_label.text = "%d entities | page %d/%d" % [
		_total_count, displayed_page, _page_count
	]
	if _page_spin != null:
		_page_spin.max_value = maxi(1, _page_count)
		_page_spin.set_value_no_signal(_page + 1)
	_update_navigation_enabled()


func _update_navigation_enabled() -> void:
	if _prev_page_button == null:
		return
	_prev_page_button.disabled = _page <= 0
	_next_page_button.disabled = _page_count == 0 or _page >= _page_count - 1
	_prev_entity_button.disabled = not (_selected_index_in_page > 0 or _page > 0)
	var has_next_in_page: bool = _selected_index_in_page < _entity_ids.size() - 1
	var has_next_page: bool = _page < _page_count - 1
	var can_go_next: bool = _selected_index_in_page >= 0 and (has_next_in_page or has_next_page)
	_next_entity_button.disabled = not can_go_next


func _on_prev_page_pressed() -> void:
	if _page > 0:
		_request_page(_page - 1)


func _on_next_page_pressed() -> void:
	if _page < _page_count - 1:
		_request_page(_page + 1)


func _on_page_spin_changed(value: float) -> void:
	var requested_page: int = int(value) - 1
	if requested_page != _page:
		_request_page(requested_page)


func _on_entity_item_selected(index: int) -> void:
	_select_entity_row(index)


func _select_entity_row(index: int) -> void:
	if index < 0 or index >= _entity_ids.size():
		return
	_selected_index_in_page = index
	_selected_entity_id = _entity_ids[index]
	_update_navigation_enabled()
	_request_selected_entity_snapshot()


func _request_selected_entity_snapshot() -> void:
	if _selected_entity_id == 0 or _active_world_id == 0:
		return
	_send_request("get_entity", {
		"world_id": _active_world_id,
		"entity_id": _selected_entity_id,
	})


func _on_previous_entity_pressed() -> void:
	if _selected_index_in_page > 0:
		var index: int = _selected_index_in_page - 1
		_entity_list.select(index)
		_select_entity_row(index)
	elif _page > 0:
		_request_page(_page - 1, PageSelectionMode.LAST)


func _on_next_entity_pressed() -> void:
	if _selected_index_in_page >= 0 and _selected_index_in_page < _entity_ids.size() - 1:
		var index: int = _selected_index_in_page + 1
		_entity_list.select(index)
		_select_entity_row(index)
	elif _page < _page_count - 1:
		_request_page(_page + 1, PageSelectionMode.FIRST)


func _handle_entity_response(payload: Dictionary) -> void:
	var entity_id: int = int(payload.get("entity_id", 0))
	if entity_id != _selected_entity_id:
		return
	_render_entity_snapshot(payload)


func _render_entity_snapshot(snapshot: Dictionary) -> void:
	_inspector_tree.clear()
	var root: TreeItem = _inspector_tree.create_item()
	var entity_id: int = int(snapshot.get("entity_id", 0))
	var label: String = str(snapshot.get("label", ""))
	_entity_title_label.text = label
	_entity_title_label.tooltip_text = "raw handle: %d" % entity_id
	_copy_handle_button.disabled = false
	_alive_label.text = "Alive: %s" % str(snapshot.get("alive", false))
	_add_tree_row(root, "Entity", label)
	_add_tree_row(root, "Raw handle", str(snapshot.get("raw_handle", entity_id)))
	_add_tree_row(root, "Alive", str(snapshot.get("alive", false)))
	var index_generation: String = "%d / %d" % [
		int(snapshot.get("index", 0)), int(snapshot.get("generation", 0))
	]
	_add_tree_row(root, "Index / generation", index_generation)
	var composition: String = str(snapshot.get("composition", ""))
	_add_tree_row(root, "Archetype", composition if not composition.is_empty() else "<empty>")

	var tags_root: TreeItem = _inspector_tree.create_item(root)
	tags_root.set_text(0, "Tags")
	for tag_variant in snapshot.get("tags", []):
		var tag: Dictionary = tag_variant
		_add_tree_row(tags_root, str(tag.get("name", tag.get("id", 0))), "member")

	var components_root: TreeItem = _inspector_tree.create_item(root)
	components_root.set_text(0, "Components")
	for component_variant in snapshot.get("components", []):
		var component: Dictionary = component_variant
		var title: String = str(component.get("name", component.get("id", 0)))
		var type_name: String = str(component.get("storage_type_name", ""))
		if not type_name.is_empty():
			title += " : " + type_name
		var value_text: String = str(component.get("text", ""))
		var row: TreeItem = _add_tree_row(components_root, title, value_text)
		row.set_tooltip_text(0, "component id: %d" % int(component.get("id", 0)))
		row.set_tooltip_text(1, value_text)
	_update_navigation_enabled()


func _add_tree_row(parent: TreeItem, key: String, value: String) -> TreeItem:
	var item: TreeItem = _inspector_tree.create_item(parent)
	item.set_text(0, key)
	item.set_text(1, Utils.clip_text(value, 1024))
	item.set_tooltip_text(0, key)
	item.set_tooltip_text(1, value)
	return item


func _on_copy_handle_pressed() -> void:
	if _selected_entity_id == 0:
		return
	DisplayServer.clipboard_set(str(_selected_entity_id))
	_set_status("Copied raw entity handle: %d" % _selected_entity_id)


func _on_poll_toggled(enabled: bool) -> void:
	if enabled:
		_update_poll_timer_interval()
		_poll_timer.start()
		_request_selected_entity_snapshot()
	else:
		_poll_timer.stop()


func _on_poll_hz_changed(_value: float) -> void:
	_update_poll_timer_interval()


func _update_poll_timer_interval() -> void:
	var hz: float = clampf(float(_poll_hz_spin.value), 1.0, 5.0)
	_poll_timer.wait_time = 1.0 / hz


func _on_poll_timer_timeout() -> void:
	if _poll_check.button_pressed:
		_request_selected_entity_snapshot()


func _stop_polling() -> void:
	if _poll_timer != null:
		_poll_timer.stop()
	if _poll_check != null:
		_poll_check.button_pressed = false
