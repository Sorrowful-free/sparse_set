@tool
class_name PGDECSEditorDebuggerTab
extends VBoxContainer

const Utils = preload("res://addons/pgdecs_debugger/core/pgdecs_debugger_utils.gd")
const Protocol = preload("res://addons/pgdecs_debugger/core/pgdecs_debugger_protocol.gd")
const Values = preload("res://addons/pgdecs_debugger/core/pgdecs_debugger_values.gd")

enum PageSelectionMode {
	PRESERVE,
	FIRST,
	LAST,
}

const FINAL_REMOVAL_WARNING: String = (
	"Batch removes the final component/tag; applying it implicitly destroys the entity"
)
const SYSTEM_METRIC_KEYS: Array[String] = [
	"invocations",
	"process_system_time_usec",
	"command_buffer_flush_time_usec",
	"total_time_usec",
	"matched_entities",
	"matched_entities_available",
]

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
var _selected_component_label: Label
var _composition_action_button: Button
var _value_editor_container: VBoxContainer
var _stage_set_button: Button
var _batch_list: ItemList
var _remove_staged_operation_button: Button
var _apply_batch_button: Button
var _discard_batch_button: Button
var _batch_warning_label: Label
var _destroy_confirmation: ConfirmationDialog
var _create_entity_button: Button
var _destroy_entity_button: Button
var _explicit_destroy_confirmation: ConfirmationDialog
var _create_entity_dialog: ConfirmationDialog
var _create_component_list: ItemList
var _create_values_text: TextEdit

var _archetype_tree: Tree
var _refresh_archetypes_button: Button
var _apply_archetype_filter_button: Button
var _systems_tree: Tree
var _refresh_systems_button: Button
var _use_system_filter_button: Button
var _toggle_system_enabled_button: Button
var _toggle_system_tracing_button: Button
var _read_system_metrics_button: Button

var _active_world_id: int = 0
var _active_world_path: String = ""
var _active_world_profiling_available: bool = false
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
var _current_entity_snapshot: Dictionary = {}
var _inspected_entry: Dictionary = {}
var _staged_operations: Array[Dictionary] = []
var _staged_entity_id: int = 0
var _mutation_inflight: bool = false
var _value_fields: Dictionary = {}
var _archetype_rows: Array = []
var _system_rows: Array = []
var _system_group_rows: Array = []
var _system_metrics_by_id: Dictionary = {}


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
		if ["apply_entity_mutation", "create_entity", "destroy_entity"].has(op):
			_handle_mutation_error_response(response)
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
		"apply_entity_mutation":
			_handle_apply_mutation_response(payload)
		"create_entity":
			_handle_create_entity_response(payload)
		"destroy_entity":
			_handle_destroy_entity_response(payload)
		"list_archetypes":
			_handle_archetypes_response(payload)
		"list_systems":
			_handle_systems_response(payload)
		"set_system_enabled", "set_system_tracing":
			_handle_system_intent_response(payload)
		"read_system_metrics":
			_handle_system_metrics_response(payload)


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

	var entity_ops: HBoxContainer = HBoxContainer.new()
	right.add_child(entity_ops)
	_create_entity_button = Button.new()
	_create_entity_button.text = "Create entity…"
	_create_entity_button.tooltip_text = "Create composition and initial values as one deferred batch"
	_create_entity_button.pressed.connect(_on_create_entity_pressed)
	entity_ops.add_child(_create_entity_button)
	_destroy_entity_button = Button.new()
	_destroy_entity_button.text = "Destroy entity…"
	_destroy_entity_button.disabled = true
	_destroy_entity_button.tooltip_text = "Raw ECS destroy with explicit confirmation"
	_destroy_entity_button.pressed.connect(_on_destroy_entity_pressed)
	entity_ops.add_child(_destroy_entity_button)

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
	_inspector_tree.item_selected.connect(_on_inspector_item_selected)
	right.add_child(_inspector_tree)

	var mutation_title: Label = Label.new()
	mutation_title.text = "Entity surgery (staged batch)"
	right.add_child(mutation_title)

	_selected_component_label = Label.new()
	_selected_component_label.text = "Select a component or tag row"
	_selected_component_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	right.add_child(_selected_component_label)

	_composition_action_button = Button.new()
	_composition_action_button.text = "No row selected"
	_composition_action_button.disabled = true
	_composition_action_button.pressed.connect(_on_composition_action_pressed)
	right.add_child(_composition_action_button)

	var value_label: Label = Label.new()
	value_label.text = "Value editor"
	right.add_child(value_label)
	var value_scroll: ScrollContainer = ScrollContainer.new()
	value_scroll.custom_minimum_size = Vector2(0, 118)
	value_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_child(value_scroll)
	_value_editor_container = VBoxContainer.new()
	_value_editor_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	value_scroll.add_child(_value_editor_container)

	_stage_set_button = Button.new()
	_stage_set_button.text = "Stage set value"
	_stage_set_button.disabled = true
	_stage_set_button.pressed.connect(_on_stage_set_pressed)
	right.add_child(_stage_set_button)

	var batch_label: Label = Label.new()
	batch_label.text = "Staged operations"
	right.add_child(batch_label)
	_batch_list = ItemList.new()
	_batch_list.custom_minimum_size = Vector2(0, 78)
	_batch_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_batch_list.item_selected.connect(_on_batch_item_selected)
	right.add_child(_batch_list)

	var batch_buttons: HBoxContainer = HBoxContainer.new()
	right.add_child(batch_buttons)
	_remove_staged_operation_button = Button.new()
	_remove_staged_operation_button.text = "Remove selected op"
	_remove_staged_operation_button.disabled = true
	_remove_staged_operation_button.pressed.connect(_on_remove_staged_operation_pressed)
	batch_buttons.add_child(_remove_staged_operation_button)
	_apply_batch_button = Button.new()
	_apply_batch_button.text = "Apply"
	_apply_batch_button.disabled = true
	_apply_batch_button.pressed.connect(_on_apply_batch_pressed)
	batch_buttons.add_child(_apply_batch_button)
	_discard_batch_button = Button.new()
	_discard_batch_button.text = "Discard"
	_discard_batch_button.disabled = true
	_discard_batch_button.pressed.connect(_on_discard_batch_pressed)
	batch_buttons.add_child(_discard_batch_button)

	_batch_warning_label = Label.new()
	_batch_warning_label.visible = false
	_batch_warning_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_batch_warning_label.add_theme_color_override("font_color", Color.ORANGE_RED)
	right.add_child(_batch_warning_label)

	var tools_panel: VBoxContainer = VBoxContainer.new()
	tools_panel.custom_minimum_size = Vector2(390, 0)
	tools_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tools_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_child(tools_panel)
	var tools_tabs: TabContainer = TabContainer.new()
	tools_tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tools_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tools_panel.add_child(tools_tabs)

	var archetypes_page: VBoxContainer = VBoxContainer.new()
	archetypes_page.name = "Archetypes"
	tools_tabs.add_child(archetypes_page)
	var archetype_buttons: HBoxContainer = HBoxContainer.new()
	archetypes_page.add_child(archetype_buttons)
	_refresh_archetypes_button = Button.new()
	_refresh_archetypes_button.text = "Refresh"
	_refresh_archetypes_button.pressed.connect(_on_refresh_archetypes_pressed)
	archetype_buttons.add_child(_refresh_archetypes_button)
	_apply_archetype_filter_button = Button.new()
	_apply_archetype_filter_button.text = "Use as entity filter"
	_apply_archetype_filter_button.disabled = true
	_apply_archetype_filter_button.pressed.connect(_on_apply_archetype_filter_pressed)
	archetype_buttons.add_child(_apply_archetype_filter_button)
	_archetype_tree = Tree.new()
	_archetype_tree.columns = 4
	_archetype_tree.column_titles_visible = true
	_archetype_tree.set_column_title(0, "Composition")
	_archetype_tree.set_column_title(1, "Live")
	_archetype_tree.set_column_title(2, "Chunks")
	_archetype_tree.set_column_title(3, "Ids")
	_archetype_tree.hide_root = true
	_archetype_tree.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_archetype_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_archetype_tree.item_selected.connect(_on_archetype_selected)
	_archetype_tree.item_activated.connect(_on_archetype_activated)
	archetypes_page.add_child(_archetype_tree)

	var systems_page: VBoxContainer = VBoxContainer.new()
	systems_page.name = "Systems"
	tools_tabs.add_child(systems_page)
	var system_buttons: HBoxContainer = HBoxContainer.new()
	systems_page.add_child(system_buttons)
	_refresh_systems_button = Button.new()
	_refresh_systems_button.text = "Refresh"
	_refresh_systems_button.pressed.connect(_on_refresh_systems_pressed)
	system_buttons.add_child(_refresh_systems_button)
	_use_system_filter_button = Button.new()
	_use_system_filter_button.text = "Use as entity filter"
	_use_system_filter_button.disabled = true
	_use_system_filter_button.pressed.connect(_on_use_system_filter_pressed)
	system_buttons.add_child(_use_system_filter_button)
	_toggle_system_enabled_button = Button.new()
	_toggle_system_enabled_button.text = "Enable/disable"
	_toggle_system_enabled_button.disabled = true
	_toggle_system_enabled_button.pressed.connect(_on_toggle_system_enabled_pressed)
	system_buttons.add_child(_toggle_system_enabled_button)
	_toggle_system_tracing_button = Button.new()
	_toggle_system_tracing_button.text = "Trace on/off"
	_toggle_system_tracing_button.disabled = true
	_toggle_system_tracing_button.visible = false
	_toggle_system_tracing_button.pressed.connect(_on_toggle_system_tracing_pressed)
	system_buttons.add_child(_toggle_system_tracing_button)
	_read_system_metrics_button = Button.new()
	_read_system_metrics_button.text = "Read metrics"
	_read_system_metrics_button.visible = false
	_read_system_metrics_button.pressed.connect(_on_read_system_metrics_pressed)
	system_buttons.add_child(_read_system_metrics_button)
	_systems_tree = Tree.new()
	_systems_tree.column_titles_visible = true
	_configure_systems_tree_columns(false)
	_systems_tree.hide_root = true
	_systems_tree.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_systems_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_systems_tree.item_selected.connect(_on_system_selected)
	systems_page.add_child(_systems_tree)

	_destroy_confirmation = ConfirmationDialog.new()
	_destroy_confirmation.title = "Entity will be destroyed"
	_destroy_confirmation.dialog_text = (
		"This batch removes the final component/tag. Because empty pgdecs entities are " +
		"impossible, applying it implicitly destroys the entity. Continue?"
	)
	_destroy_confirmation.confirmed.connect(_apply_staged_batch_now)
	add_child(_destroy_confirmation)

	_explicit_destroy_confirmation = ConfirmationDialog.new()
	_explicit_destroy_confirmation.title = "Destroy entity"
	_explicit_destroy_confirmation.dialog_text = (
		"Destroy this entity through raw ECS destroy? Managed Node lifecycle hooks run automatically. " +
		"Unmanaged external Node/Resource/Object ownership is not released by the debugger."
	)
	_explicit_destroy_confirmation.confirmed.connect(_destroy_selected_entity_now)
	add_child(_explicit_destroy_confirmation)

	_create_entity_dialog = ConfirmationDialog.new()
	_create_entity_dialog.title = "Create entity"
	_create_entity_dialog.confirmed.connect(_create_entity_now)
	var create_box: VBoxContainer = VBoxContainer.new()
	create_box.custom_minimum_size = Vector2(520, 420)
	_create_entity_dialog.add_child(create_box)
	var create_hint: Label = Label.new()
	create_hint.text = (
		"Select composition. Optional initial values: one `component_id=value` per line. " +
		"Node references use a NodePath; other values use debugger variant text syntax."
	)
	create_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	create_box.add_child(create_hint)
	_create_component_list = ItemList.new()
	_create_component_list.select_mode = ItemList.SELECT_MULTI
	_create_component_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_create_component_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	create_box.add_child(_create_component_list)
	_create_values_text = TextEdit.new()
	_create_values_text.custom_minimum_size = Vector2(0, 110)
	_create_values_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_create_values_text.placeholder_text = "2=42\n3=Vector2(1, 2)\n5=/root/world/player"
	create_box.add_child(_create_values_text)
	add_child(_create_entity_dialog)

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
	_active_world_profiling_available = false
	_schema_entries.clear()
	_entity_ids.clear()
	_selected_entity_id = 0
	_selected_index_in_page = -1
	_total_count = 0
	_page = 0
	_page_count = 0
	_pending_page_selection = PageSelectionMode.PRESERVE
	_current_entity_snapshot.clear()
	_inspected_entry.clear()
	_staged_operations.clear()
	_staged_entity_id = 0
	_mutation_inflight = false
	_value_fields.clear()
	_archetype_rows.clear()
	_system_rows.clear()
	_system_group_rows.clear()
	_system_metrics_by_id.clear()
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
		_batch_list.clear()
		_archetype_tree.clear()
		_systems_tree.clear()
		_clear_value_editor()
		_update_mutation_controls()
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
	_active_world_profiling_available = false
	_selected_entity_id = 0
	_selected_index_in_page = -1
	_total_count = 0
	_page = 0
	_page_count = 0
	_stop_polling()
	_entity_ids.clear()
	_entity_list.clear()
	_inspector_tree.clear()
	_current_entity_snapshot.clear()
	_inspected_entry.clear()
	_staged_operations.clear()
	_staged_entity_id = 0
	_mutation_inflight = false
	_archetype_rows.clear()
	_system_rows.clear()
	_system_group_rows.clear()
	_system_metrics_by_id.clear()
	if _toggle_system_tracing_button != null:
		_toggle_system_tracing_button.visible = false
		_read_system_metrics_button.visible = false
	_archetype_tree.clear()
	_systems_tree.clear()
	_clear_value_editor()
	_update_mutation_controls()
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
	_send_request("list_archetypes", {"world_id": _active_world_id})
	_send_request("list_systems", {"world_id": _active_world_id})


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
		_current_entity_snapshot.clear()
		_inspected_entry.clear()
		_clear_value_editor()
		_update_mutation_controls()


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
	if _destroy_entity_button != null:
		_destroy_entity_button.disabled = not _can_edit_selected_entity() or _mutation_inflight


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
	var next_entity_id: int = _entity_ids[index]
	if next_entity_id != _selected_entity_id and not _staged_operations.is_empty():
		_staged_operations.clear()
		_staged_entity_id = 0
		_set_status("Discarded staged batch because another entity was selected")
	_selected_entity_id = next_entity_id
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
	_current_entity_snapshot = snapshot.duplicate(true)
	_inspected_entry.clear()
	_inspector_tree.clear()
	var root: TreeItem = _inspector_tree.create_item()
	var entity_id: int = int(snapshot.get("entity_id", 0))
	var label: String = str(snapshot.get("label", ""))
	var alive: bool = bool(snapshot.get("alive", false))
	_entity_title_label.text = label
	_entity_title_label.tooltip_text = "raw handle: %d" % entity_id
	_copy_handle_button.disabled = false
	_alive_label.text = "Alive: %s" % str(alive)
	_add_tree_row(root, "Entity", label)
	_add_tree_row(root, "Raw handle", str(snapshot.get("raw_handle", entity_id)))
	_add_tree_row(root, "Alive", str(alive))
	var index_generation: String = "%d / %d" % [
		int(snapshot.get("index", 0)), int(snapshot.get("generation", 0))
	]
	_add_tree_row(root, "Index / generation", index_generation)
	var composition: String = str(snapshot.get("composition", ""))
	_add_tree_row(root, "Archetype", composition if not composition.is_empty() else "<empty>")
	if not alive:
		_add_tree_row(root, "Mutation", "entity is dead; editing is unavailable")

	var present_ids: Dictionary[int, bool] = {}
	for id_variant in snapshot.get("archetype_component_ids", []):
		present_ids[int(id_variant)] = true

	var tags_root: TreeItem = _inspector_tree.create_item(root)
	tags_root.set_text(0, "Tags")
	for tag_variant in snapshot.get("tags", []):
		var tag: Dictionary = tag_variant
		var tag_name: String = str(tag.get("name", tag.get("id", 0)))
		var row: TreeItem = _add_tree_row(tags_root, tag_name, "member")
		row.set_metadata(0, {
			"component_id": int(tag.get("id", 0)),
			"name": tag_name,
			"kind": "tag",
			"present": true,
			"storage_type": -1,
			"storage_type_name": "",
			"has_value": false,
		})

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
		var metadata: Dictionary = {
			"component_id": int(component.get("id", 0)),
			"name": str(component.get("name", component.get("id", 0))),
			"kind": "component",
			"present": true,
			"storage_type": int(component.get("storage_type", -1)),
			"storage_type_name": type_name,
			"managed_node": bool(component.get("managed_node", false)),
			"node_reference": bool(component.get("node_reference", false)),
			"reference_editable": bool(component.get("reference_editable", false)),
			"reference_read_only": bool(component.get("reference_read_only", false)),
			"current_node_path": str(component.get("node_path", "")),
			"has_value": component.has("value"),
		}
		if component.has("value"):
			metadata["value"] = component["value"]
		row.set_metadata(0, metadata)

	if alive:
		var available_root: TreeItem = _inspector_tree.create_item(root)
		available_root.set_text(0, "Available components/tags (select row to stage Add)")
		var available_count: int = 0
		for schema_variant in _schema_entries:
			var schema_entry: Dictionary = schema_variant
			var component_id: int = int(schema_entry.get("id", 0))
			if present_ids.has(component_id):
				continue
			var kind: String = str(schema_entry.get("kind", "component"))
			var schema_name: String = str(schema_entry.get("name", component_id))
			var schema_type_name: String = str(schema_entry.get("storage_type_name", ""))
			var title: String = "%s (%s)" % [schema_name, kind]
			if not schema_type_name.is_empty():
				title += " : " + schema_type_name
			var row: TreeItem = _add_tree_row(available_root, title, "not present")
			row.set_metadata(0, {
				"component_id": component_id,
				"name": schema_name,
				"kind": kind,
				"present": false,
				"storage_type": int(schema_entry.get("storage_type", -1)),
				"storage_type_name": schema_type_name,
				"managed_node": bool(schema_entry.get("managed_node", false)),
				"node_reference": bool(schema_entry.get("node_reference", false)),
				"reference_editable": bool(schema_entry.get("reference_editable", false)),
				"reference_read_only": bool(schema_entry.get("reference_read_only", false)),
				"current_node_path": "",
				"has_value": false,
			})
			available_count += 1
		if available_count == 0:
			_add_tree_row(available_root, "No missing registered ids", "")
	_clear_value_editor()
	_update_mutation_controls()
	_update_navigation_enabled()


func _on_inspector_item_selected() -> void:
	var item: TreeItem = _inspector_tree.get_selected()
	_inspected_entry.clear()
	if item != null:
		var metadata: Variant = item.get_metadata(0)
		if metadata is Dictionary and (metadata as Dictionary).has("component_id"):
			_inspected_entry = (metadata as Dictionary).duplicate(true)
	_rebuild_value_editor()
	_update_mutation_controls()


func _can_edit_selected_entity() -> bool:
	return (
		_selected_entity_id != 0
		and _active_world_id != 0
		and int(_current_entity_snapshot.get("entity_id", 0)) == _selected_entity_id
		and bool(_current_entity_snapshot.get("alive", false))
	)


func _clear_value_editor() -> void:
	_value_fields.clear()
	if _value_editor_container == null:
		return
	for child in _value_editor_container.get_children():
		_value_editor_container.remove_child(child)
		child.free()


func _update_mutation_controls() -> void:
	if _composition_action_button == null:
		return
	_update_composition_button()
	_refresh_batch_list()


func _update_composition_button() -> void:
	if _inspected_entry.is_empty():
		_selected_component_label.text = "Select a component or tag row"
		_composition_action_button.text = "No row selected"
		_composition_action_button.disabled = true
		_stage_set_button.disabled = true
		return
	var component_id: int = int(_inspected_entry.get("component_id", 0))
	var kind: String = str(_inspected_entry.get("kind", "component"))
	var entry_name: String = str(_inspected_entry.get("name", component_id))
	var type_name: String = str(_inspected_entry.get("storage_type_name", ""))
	var type_suffix: String = " : " + type_name if not type_name.is_empty() else ""
	_selected_component_label.text = "%s %s (%d)%s" % [kind, entry_name, component_id, type_suffix]
	var present: bool = bool(_inspected_entry.get("present", false))
	if present:
		if _has_staged_operation("remove", component_id):
			_composition_action_button.text = "Unstage remove"
		else:
			_composition_action_button.text = "Stage remove"
	else:
		if _has_staged_operation("add", component_id):
			_composition_action_button.text = "Unstage add"
		else:
			_composition_action_button.text = "Stage add"
	_composition_action_button.disabled = not _can_edit_selected_entity() or _mutation_inflight

	var can_set: bool = false
	if kind == "component" and _can_edit_selected_entity() and not _mutation_inflight:
		var storage_type: int = int(_inspected_entry.get("storage_type", -1))
		var add_staged: bool = _has_staged_operation("add", component_id)
		var has_target: bool = present or add_staged
		var managed_initial_add: bool = (
			bool(_inspected_entry.get("managed_node", false)) and not present and add_staged
		)
		can_set = (
			Values.is_editable_storage_type(storage_type)
			and (not bool(_inspected_entry.get("managed_node", false)) or managed_initial_add)
			and has_target
			and not _has_staged_operation("remove", component_id)
		)
	_stage_set_button.disabled = not can_set


func _rebuild_value_editor() -> void:
	_clear_value_editor()
	if _value_editor_container == null:
		return
	if _inspected_entry.is_empty():
		_add_value_hint("Select a component row to edit its value.")
		return
	if str(_inspected_entry.get("kind", "")) != "component":
		_add_value_hint("Tags have membership only; set-value operations are invalid.")
		return
	var storage_type: int = int(_inspected_entry.get("storage_type", -1))
	var type_name: String = str(_inspected_entry.get("storage_type_name", "unknown"))
	var component_id: int = int(_inspected_entry.get("component_id", 0))
	if _has_staged_operation("remove", component_id):
		_add_value_hint("This component is staged for removal; set-value editing is disabled.")
		return
	var present: bool = bool(_inspected_entry.get("present", false))
	if not present and not _has_staged_operation("add", component_id):
		_add_value_hint("Stage Add first; then a set operation can be staged in the same batch.")
		return
	if bool(_inspected_entry.get("node_reference", false)):
		var managed_node: bool = bool(_inspected_entry.get("managed_node", false))
		var managed_initial_add: bool = (
			managed_node and not present and _has_staged_operation("add", component_id)
		)
		if managed_node and not managed_initial_add:
			_add_value_hint(
				(
					"%s is managed by ECSNodeLifecycle. Direct replacement is rejected; " +
					"use sequential remove and add batches for replacement."
				) % type_name
			)
			return
		_value_fields["kind"] = "node_reference"
		_value_fields["storage_type"] = storage_type
		_add_line_field(
			"value", "NodePath", str(_inspected_entry.get("current_node_path", ""))
		)
		if managed_initial_add:
			_add_value_hint(
				"Managed Node initial value: it is passed atomically to the lifecycle add hook in this batch."
			)
		else:
			_add_value_hint(
				(
					"Unmanaged Node reference: repointing is validated against the running SceneTree, " +
					"but ownership/release remains gameplay responsibility."
				)
			)
		return
	if Values.is_read_only_storage_type(storage_type):
		_add_value_hint("%s Resource/Object reference storage is read-only." % type_name)
		return
	if not Values.is_editable_storage_type(storage_type):
		_add_value_hint("Unsupported storage type: %s" % type_name)
		return
	var kind: String = Values.editor_kind(storage_type)
	_value_fields["kind"] = kind
	_value_fields["storage_type"] = storage_type
	var initial: Variant = null
	if bool(_inspected_entry.get("has_value", false)):
		initial = _inspected_entry.get("value", null)
	_build_structured_value_controls(kind, initial)


func _add_value_hint(text: String) -> void:
	var label: Label = Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_value_editor_container.add_child(label)


func _build_structured_value_controls(kind: String, initial: Variant) -> void:
	match kind:
		"bool":
			var check: CheckBox = CheckBox.new()
			check.text = "Value"
			check.button_pressed = bool(initial) if initial != null else false
			_value_editor_container.add_child(check)
			_value_fields["value"] = check
		"int":
			var grid: GridContainer = _make_number_grid()
			_add_number_field(grid, "value", "int", float(initial) if initial != null else 0.0, true)
		"float":
			var grid: GridContainer = _make_number_grid()
			_add_number_field(grid, "value", "float", float(initial) if initial != null else 0.0)
		"string":
			_add_line_field("value", "string", str(initial) if initial != null else "")
		"vector2":
			var vector: Vector2 = initial if initial is Vector2 else Vector2.ZERO
			var grid: GridContainer = _make_number_grid()
			_add_number_field(grid, "x", "x", vector.x)
			_add_number_field(grid, "y", "y", vector.y)
		"vector3":
			var vector: Vector3 = initial if initial is Vector3 else Vector3.ZERO
			var grid: GridContainer = _make_number_grid()
			_add_number_field(grid, "x", "x", vector.x)
			_add_number_field(grid, "y", "y", vector.y)
			_add_number_field(grid, "z", "z", vector.z)
		"vector4":
			var vector: Vector4 = initial if initial is Vector4 else Vector4.ZERO
			var grid: GridContainer = _make_number_grid()
			_add_number_field(grid, "x", "x", vector.x)
			_add_number_field(grid, "y", "y", vector.y)
			_add_number_field(grid, "z", "z", vector.z)
			_add_number_field(grid, "w", "w", vector.w)
		"color":
			var color: Color = initial if initial is Color else Color.WHITE
			var picker: ColorPickerButton = ColorPickerButton.new()
			picker.color = color
			picker.edit_alpha = true
			picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			_value_editor_container.add_child(picker)
			_value_fields["value"] = picker
		"rect2":
			var rect: Rect2 = initial if initial is Rect2 else Rect2()
			var grid: GridContainer = _make_number_grid()
			_add_number_field(grid, "x", "x", rect.position.x)
			_add_number_field(grid, "y", "y", rect.position.y)
			_add_number_field(grid, "w", "width", rect.size.x)
			_add_number_field(grid, "h", "height", rect.size.y)
		"rect2i":
			var recti: Rect2i = initial if initial is Rect2i else Rect2i()
			var grid: GridContainer = _make_number_grid()
			_add_number_field(grid, "x", "x", recti.position.x, true)
			_add_number_field(grid, "y", "y", recti.position.y, true)
			_add_number_field(grid, "w", "width", recti.size.x, true)
			_add_number_field(grid, "h", "height", recti.size.y, true)
		"transform2d":
			var transform: Transform2D = initial if initial is Transform2D else Transform2D()
			var grid: GridContainer = _make_number_grid()
			_add_number_field(grid, "xx", "x.x", transform.x.x)
			_add_number_field(grid, "xy", "x.y", transform.x.y)
			_add_number_field(grid, "yx", "y.x", transform.y.x)
			_add_number_field(grid, "yy", "y.y", transform.y.y)
			_add_number_field(grid, "ox", "origin.x", transform.origin.x)
			_add_number_field(grid, "oy", "origin.y", transform.origin.y)
		"transform3d":
			var transform: Transform3D = initial if initial is Transform3D else Transform3D()
			var grid: GridContainer = _make_number_grid()
			_add_number_field(grid, "xx", "basis.x.x", transform.basis.x.x)
			_add_number_field(grid, "xy", "basis.x.y", transform.basis.x.y)
			_add_number_field(grid, "xz", "basis.x.z", transform.basis.x.z)
			_add_number_field(grid, "yx", "basis.y.x", transform.basis.y.x)
			_add_number_field(grid, "yy", "basis.y.y", transform.basis.y.y)
			_add_number_field(grid, "yz", "basis.y.z", transform.basis.y.z)
			_add_number_field(grid, "zx", "basis.z.x", transform.basis.z.x)
			_add_number_field(grid, "zy", "basis.z.y", transform.basis.z.y)
			_add_number_field(grid, "zz", "basis.z.z", transform.basis.z.z)
			_add_number_field(grid, "ox", "origin.x", transform.origin.x)
			_add_number_field(grid, "oy", "origin.y", transform.origin.y)
			_add_number_field(grid, "oz", "origin.z", transform.origin.z)
		_:
			var text: String = ""
			if initial != null:
				text = Values.value_to_text(initial)
			_add_line_field("value", "variant text", text)
			_add_value_hint("Fallback text uses Godot variant syntax, for example Vector2(1, 2).")


func _make_number_grid() -> GridContainer:
	var grid: GridContainer = GridContainer.new()
	grid.columns = 4
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_value_editor_container.add_child(grid)
	return grid


func _add_number_field(
	grid: GridContainer, key: String, title: String, initial: float, integer: bool = false
) -> void:
	var label: Label = Label.new()
	label.text = title
	grid.add_child(label)
	var spin: SpinBox = SpinBox.new()
	spin.min_value = -1000000000.0
	spin.max_value = 1000000000.0
	spin.step = 1.0 if integer else 0.001
	spin.allow_greater = true
	spin.allow_lesser = true
	spin.value = initial
	spin.custom_minimum_size = Vector2(92, 0)
	spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(spin)
	_value_fields[key] = spin


func _add_line_field(key: String, title: String, initial: String) -> void:
	var row: HBoxContainer = HBoxContainer.new()
	_value_editor_container.add_child(row)
	var label: Label = Label.new()
	label.text = title
	row.add_child(label)
	var line: LineEdit = LineEdit.new()
	line.text = initial
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(line)
	_value_fields[key] = line


func _extract_edited_value() -> Dictionary:
	var kind: String = str(_value_fields.get("kind", ""))
	match kind:
		"bool":
			return {"ok": true, "value": (_value_fields["value"] as CheckBox).button_pressed}
		"int":
			return {"ok": true, "value": int((_value_fields["value"] as SpinBox).value)}
		"float":
			return {"ok": true, "value": float((_value_fields["value"] as SpinBox).value)}
		"string":
			return {"ok": true, "value": (_value_fields["value"] as LineEdit).text}
		"node_reference":
			var node_path_text: String = (_value_fields["value"] as LineEdit).text
			var parsed_path: Dictionary = Values.parse_node_path_text(node_path_text)
			if not bool(parsed_path.get("ok", false)):
				return parsed_path
			return {"ok": true, "value": node_path_text.strip_edges()}
		"vector2":
			return {"ok": true, "value": Vector2(_number_field("x"), _number_field("y"))}
		"vector3":
			return {"ok": true, "value": Vector3(
				_number_field("x"), _number_field("y"), _number_field("z")
			)}
		"vector4":
			return {"ok": true, "value": Vector4(
				_number_field("x"), _number_field("y"), _number_field("z"), _number_field("w")
			)}
		"color":
			return {"ok": true, "value": (_value_fields["value"] as ColorPickerButton).color}
		"rect2":
			return {"ok": true, "value": Rect2(
				Vector2(_number_field("x"), _number_field("y")),
				Vector2(_number_field("w"), _number_field("h"))
			)}
		"rect2i":
			return {"ok": true, "value": Rect2i(
				Vector2i(int(_number_field("x")), int(_number_field("y"))),
				Vector2i(int(_number_field("w")), int(_number_field("h")))
			)}
		"transform2d":
			var transform: Transform2D = Transform2D()
			transform.x = Vector2(_number_field("xx"), _number_field("xy"))
			transform.y = Vector2(_number_field("yx"), _number_field("yy"))
			transform.origin = Vector2(_number_field("ox"), _number_field("oy"))
			return {"ok": true, "value": transform}
		"transform3d":
			var basis: Basis = Basis()
			basis.x = Vector3(_number_field("xx"), _number_field("xy"), _number_field("xz"))
			basis.y = Vector3(_number_field("yx"), _number_field("yy"), _number_field("yz"))
			basis.z = Vector3(_number_field("zx"), _number_field("zy"), _number_field("zz"))
			var origin: Vector3 = Vector3(
				_number_field("ox"), _number_field("oy"), _number_field("oz")
			)
			return {"ok": true, "value": Transform3D(basis, origin)}
		_:
			if not _value_fields.has("value"):
				return {"ok": false, "error": "No value editor is available"}
			var storage_type: int = int(_value_fields.get("storage_type", -1))
			return Values.parse_text_value(storage_type, (_value_fields["value"] as LineEdit).text)


func _number_field(key: String) -> float:
	return float((_value_fields[key] as SpinBox).value)


func _on_composition_action_pressed() -> void:
	if _inspected_entry.is_empty() or not _can_edit_selected_entity():
		return
	var component_id: int = int(_inspected_entry.get("component_id", 0))
	var present: bool = bool(_inspected_entry.get("present", false))
	if present:
		if _has_staged_operation("remove", component_id):
			_remove_staged_operations(component_id, ["remove"])
		else:
			_remove_staged_operations(component_id, ["set"])
			_stage_operation({"op": "remove", "component_id": component_id})
	else:
		if _has_staged_operation("add", component_id):
			_remove_staged_operations(component_id, ["add"])
			_remove_staged_operations(component_id, ["set"])
		else:
			_stage_operation({"op": "add", "component_id": component_id})
	_after_staged_operations_changed()


func _on_stage_set_pressed() -> void:
	if _inspected_entry.is_empty() or not _can_edit_selected_entity():
		return
	var component_id: int = int(_inspected_entry.get("component_id", 0))
	if str(_inspected_entry.get("kind", "")) != "component":
		_set_status("Tags cannot have set-value operations")
		return
	var storage_type: int = int(_inspected_entry.get("storage_type", -1))
	var present: bool = bool(_inspected_entry.get("present", false))
	var add_staged: bool = _has_staged_operation("add", component_id)
	var managed_node: bool = bool(_inspected_entry.get("managed_node", false))
	var managed_initial_add: bool = managed_node and not present and add_staged
	if not Values.is_editable_storage_type(storage_type) or (managed_node and not managed_initial_add):
		_set_status("This reference/storage type is read-only or managed by lifecycle")
		return
	if _has_staged_operation("remove", component_id):
		_set_status("Cannot stage set for a component/tag that is staged for removal")
		return
	if not present and not add_staged:
		_set_status("Stage Add before staging a set value for a missing component")
		return
	var extracted: Dictionary = _extract_edited_value()
	if not bool(extracted.get("ok", false)):
		_set_status("Invalid value: %s" % str(extracted.get("error", "parse error")))
		return
	_remove_staged_operations(component_id, ["set"])
	_stage_operation({
		"op": "set",
		"component_id": component_id,
		"value": extracted.get("value"),
	})
	_set_status("Staged set value for component %d" % component_id)
	_after_staged_operations_changed()


func _stage_operation(operation: Dictionary) -> void:
	if _staged_operations.is_empty():
		_staged_entity_id = _selected_entity_id
	_staged_operations.append(operation.duplicate(true))


func _remove_staged_operations(component_id: int, operation_names: Array) -> void:
	for index in range(_staged_operations.size() - 1, -1, -1):
		var operation: Dictionary = _staged_operations[index]
		if int(operation.get("component_id", 0)) != component_id:
			continue
		if operation_names.has(str(operation.get("op", ""))):
			_staged_operations.remove_at(index)


func _has_staged_operation(operation_name: String, component_id: int) -> bool:
	for operation in _staged_operations:
		if str(operation.get("op", "")) != operation_name:
			continue
		if int(operation.get("component_id", 0)) == component_id:
			return true
	return false


func _after_staged_operations_changed() -> void:
	if _staged_operations.is_empty():
		_staged_entity_id = 0
	_rebuild_value_editor()
	_update_mutation_controls()


func _refresh_batch_list() -> void:
	if _batch_list == null:
		return
	_batch_list.clear()
	for index in range(_staged_operations.size()):
		var operation: Dictionary = _staged_operations[index]
		var item_index: int = _batch_list.item_count
		_batch_list.add_item(_describe_operation(operation))
		_batch_list.set_item_metadata(item_index, index)
	var warning: String = _batch_final_removal_warning()
	_batch_warning_label.visible = not warning.is_empty()
	_batch_warning_label.text = warning
	var has_operations: bool = not _staged_operations.is_empty()
	var can_use_batch: bool = has_operations and not _mutation_inflight and _can_edit_selected_entity()
	_apply_batch_button.disabled = not can_use_batch
	_discard_batch_button.disabled = not has_operations or _mutation_inflight
	_remove_staged_operation_button.disabled = (
		not has_operations or _mutation_inflight or _batch_list.get_selected_items().is_empty()
	)


func _describe_operation(operation: Dictionary) -> String:
	var component_id: int = int(operation.get("component_id", 0))
	var entry_name: String = "id %d" % component_id
	var schema_entry: Dictionary = _schema_entry_for_id(component_id)
	if not schema_entry.is_empty():
		entry_name = str(schema_entry.get("name", entry_name))
	elif not _inspected_entry.is_empty():
		if int(_inspected_entry.get("component_id", 0)) == component_id:
			entry_name = str(_inspected_entry.get("name", entry_name))
	match str(operation.get("op", "")):
		"add":
			return "add %s (%d)" % [entry_name, component_id]
		"remove":
			return "remove %s (%d)" % [entry_name, component_id]
		"set":
			var value_text: String = Values.value_to_text(operation.get("value", null))
			return "set %s (%d) = %s" % [entry_name, component_id, Utils.clip_text(value_text, 96)]
		_:
			return "unknown operation"


func _schema_entry_for_id(component_id: int) -> Dictionary:
	for entry_variant in _schema_entries:
		var entry: Dictionary = entry_variant
		if int(entry.get("id", 0)) == component_id:
			return entry
	return {}


func _batch_final_removal_warning() -> String:
	if _staged_operations.is_empty() or _current_entity_snapshot.is_empty():
		return ""
	var present: Dictionary[int, bool] = {}
	for id_variant in _current_entity_snapshot.get("archetype_component_ids", []):
		present[int(id_variant)] = true
	var has_remove: bool = false
	for operation in _staged_operations:
		var component_id: int = int(operation.get("component_id", 0))
		match str(operation.get("op", "")):
			"add":
				present[component_id] = true
			"remove":
				present[component_id] = false
				has_remove = true
	var final_count: int = 0
	for is_present in present.values():
		if bool(is_present):
			final_count += 1
	if has_remove and final_count == 0:
		return FINAL_REMOVAL_WARNING
	return ""


func _on_batch_item_selected(_index: int) -> void:
	_remove_staged_operation_button.disabled = _staged_operations.is_empty() or _mutation_inflight


func _on_remove_staged_operation_pressed() -> void:
	var selected: PackedInt32Array = _batch_list.get_selected_items()
	if selected.is_empty():
		return
	var operation_index: int = int(_batch_list.get_item_metadata(selected[0]))
	if operation_index < 0 or operation_index >= _staged_operations.size():
		return
	var removed: Dictionary = _staged_operations[operation_index]
	_staged_operations.remove_at(operation_index)
	if str(removed.get("op", "")) == "add":
		var component_id: int = int(removed.get("component_id", 0))
		var was_present: bool = false
		for id_variant in _current_entity_snapshot.get("archetype_component_ids", []):
			if int(id_variant) == component_id:
				was_present = true
		if not was_present:
			_remove_staged_operations(component_id, ["set"])
	_set_status("Removed staged operation")
	_after_staged_operations_changed()


func _on_apply_batch_pressed() -> void:
	if _staged_operations.is_empty():
		return
	var dangers: Array[String] = []
	if _batch_has_unmanaged_reference_removal():
		dangers.append(
			(
					"Removing unmanaged reference components only clears ECS references; "
					+ "gameplay ownership/release is bypassed."
				)
		)
	if not _batch_final_removal_warning().is_empty():
		dangers.append(FINAL_REMOVAL_WARNING + ".")
	if not dangers.is_empty():
		_destroy_confirmation.title = "Confirm mutation risks"
		_destroy_confirmation.dialog_text = "\n\n".join(dangers) + "\n\nContinue?"
		_destroy_confirmation.popup_centered()
		return
	_apply_staged_batch_now()


func _batch_has_unmanaged_reference_removal() -> bool:
	for operation in _staged_operations:
		if str(operation.get("op", "")) != "remove":
			continue
		var component_id: int = int(operation.get("component_id", 0))
		var schema_entry: Dictionary = _schema_entry_for_id(component_id)
		var storage_type: int = int(schema_entry.get("storage_type", -1))
		var is_unmanaged_reference: bool = (
			Values.is_reference_storage_type(storage_type)
			and not bool(schema_entry.get("managed_node", false))
		)
		if is_unmanaged_reference:
			return true
	return false


func _apply_staged_batch_now() -> void:
	if _staged_operations.is_empty() or _mutation_inflight:
		return
	if not _can_edit_selected_entity():
		_set_status("Cannot apply mutation: selected entity is not alive and inspectable")
		return
	var request_id: int = _send_request("apply_entity_mutation", {
		"world_id": _active_world_id,
		"entity_id": _selected_entity_id,
		"operations": _staged_operations.duplicate(true),
		"allow_implicit_destroy": not _batch_final_removal_warning().is_empty(),
		"allow_reference_lifecycle_bypass": _batch_has_unmanaged_reference_removal(),
	})
	if request_id == 0:
		_set_status("Cannot apply mutation: debugger session is inactive")
		return
	_mutation_inflight = true
	_set_status("Mutation batch sent; waiting for deferred validation/commit…")
	_update_mutation_controls()


func _on_discard_batch_pressed() -> void:
	if _mutation_inflight:
		return
	_staged_operations.clear()
	_staged_entity_id = 0
	_set_status("Discarded staged mutation batch")
	_after_staged_operations_changed()


func _handle_apply_mutation_response(payload: Dictionary) -> void:
	_mutation_inflight = false
	var entity_id: int = int(payload.get("entity_id", _selected_entity_id))
	var warnings: Array = payload.get("warnings", [])
	var warning_suffix: String = ""
	if not warnings.is_empty():
		warning_suffix = " Warning: " + "; ".join(warnings)
	_set_status("Mutation batch committed (no rollback guarantee).%s" % warning_suffix)
	_staged_operations.clear()
	_staged_entity_id = 0
	_after_staged_operations_changed()
	if entity_id == _selected_entity_id:
		_request_selected_entity_snapshot()


func _handle_mutation_error_response(response: Dictionary) -> void:
	_mutation_inflight = false
	_update_mutation_controls()


func _on_create_entity_pressed() -> void:
	if _active_world_id == 0 or not _session_active:
		_set_status("Cannot create entity: no active world/session")
		return
	_create_component_list.clear()
	for entry_variant in _schema_entries:
		var entry: Dictionary = entry_variant
		var component_id: int = int(entry.get("id", 0))
		var kind: String = str(entry.get("kind", "component"))
		var type_name: String = str(entry.get("storage_type_name", ""))
		var managed_suffix: String = " managed" if bool(entry.get("managed_node", false)) else ""
		var prefix: String = "C" if kind == "component" else "T"
		var text: String = "%s %s (%d)" % [prefix, str(entry.get("name", component_id)), component_id]
		if not type_name.is_empty():
			text += " : " + type_name
		text += managed_suffix
		var index: int = _create_component_list.item_count
		_create_component_list.add_item(text)
		_create_component_list.set_item_metadata(index, component_id)
	_create_values_text.text = ""
	_create_entity_dialog.popup_centered()


func _parse_create_components() -> Dictionary:
	var selected_indices: PackedInt32Array = _create_component_list.get_selected_items()
	if selected_indices.is_empty():
		return {"ok": false, "error": "Select at least one component/tag"}
	var selected_ids: Array[int] = []
	for item_index in selected_indices:
		selected_ids.append(int(_create_component_list.get_item_metadata(item_index)))
	selected_ids.sort()
	var selected_lookup: Dictionary[int, bool] = {}
	for component_id in selected_ids:
		selected_lookup[component_id] = true
	var initial_values: Dictionary[int, Dictionary] = {}
	var lines: PackedStringArray = _create_values_text.text.split("\n", false)
	for line_index in range(lines.size()):
		var line: String = lines[line_index].strip_edges()
		if line.is_empty() or line.begins_with("#"):
			continue
		var separator: int = line.find("=")
		if separator <= 0:
			return {
				"ok": false,
				"error": "Initial value line %d must use component_id=value" % (line_index + 1),
			}
		var id_text: String = line.substr(0, separator).strip_edges()
		if not id_text.is_valid_int():
			return {"ok": false, "error": "Invalid component id on line %d" % (line_index + 1)}
		var component_id: int = id_text.to_int()
		if not selected_lookup.has(component_id):
			return {"ok": false, "error": "Initial value references unselected id %d" % component_id}
		if initial_values.has(component_id):
			return {"ok": false, "error": "Duplicate initial value for id %d" % component_id}
		var schema_entry: Dictionary = _schema_entry_for_id(component_id)
		if str(schema_entry.get("kind", "")) == "tag":
			return {"ok": false, "error": "Tags cannot have initial values: %d" % component_id}
		var value_text: String = line.substr(separator + 1).strip_edges()
		var storage_type: int = int(schema_entry.get("storage_type", -1))
		var value: Variant
		if Values.is_node_reference_storage_type(storage_type):
			var parsed_path: Dictionary = Values.parse_node_path_text(value_text)
			if not bool(parsed_path.get("ok", false)):
				return {"ok": false, "error": "Invalid NodePath for id %d" % component_id}
			value = value_text
		else:
			var parsed: Dictionary = Values.parse_text_value(storage_type, value_text)
			if not bool(parsed.get("ok", false)):
				return {
					"ok": false,
					"error": "Invalid initial value for id %d: %s" % [
						component_id, str(parsed.get("error", "parse error"))
					],
				}
			value = parsed.get("value")
		initial_values[component_id] = {"has_value": true, "value": value}
	var components: Array = []
	for component_id in selected_ids:
		var entry: Dictionary = {"component_id": component_id}
		if initial_values.has(component_id):
			entry.merge(initial_values[component_id], true)
		else:
			entry["has_value"] = false
		components.append(entry)
	return {"ok": true, "components": components, "error": ""}


func _create_entity_now() -> void:
	var parsed: Dictionary = _parse_create_components()
	if not bool(parsed.get("ok", false)):
		_set_status("Cannot create entity: %s" % str(parsed.get("error", "invalid composition")))
		return
	var request_id: int = _send_request("create_entity", {
		"world_id": _active_world_id,
		"components": parsed.get("components", []),
	})
	if request_id == 0:
		_set_status("Cannot create entity: debugger session is inactive")
		return
	_mutation_inflight = true
	_set_status("Create entity batch sent; refresh/filter the entity list after commit to find it.")
	_update_mutation_controls()


func _handle_create_entity_response(payload: Dictionary) -> void:
	_mutation_inflight = false
	_set_status("Create entity committed. Refresh/filter the entity list to find the new entity.")
	_update_mutation_controls()
	_send_request("list_archetypes", {"world_id": _active_world_id})


func _destroy_confirmation_text() -> String:
	var unmanaged_names: Array[String] = []
	var managed_count: int = 0
	for component_variant in _current_entity_snapshot.get("components", []):
		var component: Dictionary = component_variant
		var storage_type: int = int(component.get("storage_type", -1))
		if not Values.is_reference_storage_type(storage_type):
			continue
		if bool(component.get("managed_node", false)):
			managed_count += 1
		else:
			unmanaged_names.append(str(component.get("name", component.get("id", 0))))
	var lines: Array[String] = [
		(
			"Destroy this entity through raw ECS destroy? "
			+ "Gameplay intent lifecycle is not executed by the debugger."
		)
	]
	if managed_count > 0:
		lines.append(
			(
				"Managed Node lifecycle count: %d. "
				+ "Registered on_destroy hooks run automatically."
			) % managed_count
		)
	if unmanaged_names.is_empty():
		lines.append(
			"No unmanaged Node/Resource/Object reference components are visible in the current snapshot."
		)
	else:
		lines.append(
			(
				"WARNING: unmanaged reference component(s) %s will only be cleared from ECS storage; " +
				"external ownership, pooling and release are bypassed unless gameplay handles them elsewhere."
			) % ", ".join(unmanaged_names)
		)
	lines.append(
		"Runtime validation repeats the live-entity check before enqueueing the destroy command."
	)
	return "\n\n".join(lines)


func _on_destroy_entity_pressed() -> void:
	if not _can_edit_selected_entity():
		return
	_explicit_destroy_confirmation.dialog_text = _destroy_confirmation_text()
	_explicit_destroy_confirmation.popup_centered()


func _destroy_selected_entity_now() -> void:
	if not _can_edit_selected_entity() or _mutation_inflight:
		return
	var request_id: int = _send_request("destroy_entity", {
		"world_id": _active_world_id,
		"entity_id": _selected_entity_id,
		"confirm_destroy": true,
	})
	if request_id == 0:
		_set_status("Cannot destroy entity: debugger session is inactive")
		return
	_mutation_inflight = true
	_set_status("Destroy entity sent; waiting for deferred validation/commit…")
	_update_mutation_controls()


func _handle_destroy_entity_response(payload: Dictionary) -> void:
	_mutation_inflight = false
	var warnings: Array = payload.get("warnings", [])
	var warning_suffix: String = ""
	if not warnings.is_empty():
		warning_suffix = " Warning: " + "; ".join(warnings)
	_set_status("Destroy entity committed (raw ECS destroy).%s" % warning_suffix)
	_update_mutation_controls()
	_request_selected_entity_snapshot()
	_send_request("list_archetypes", {"world_id": _active_world_id})


func _on_refresh_archetypes_pressed() -> void:
	if _active_world_id != 0:
		_send_request("list_archetypes", {"world_id": _active_world_id})


func _handle_archetypes_response(payload: Dictionary) -> void:
	_archetype_rows = (payload.get("archetypes", []) as Array).duplicate(true)
	_render_archetypes()


func _render_archetypes() -> void:
	if _archetype_tree == null:
		return
	_archetype_tree.clear()
	var root: TreeItem = _archetype_tree.create_item()
	for row_variant in _archetype_rows:
		var row_data: Dictionary = row_variant
		var item: TreeItem = _archetype_tree.create_item(root)
		var composition: String = str(row_data.get("composition_text", ""))
		item.set_text(0, composition if not composition.is_empty() else "<empty>")
		item.set_text(1, str(int(row_data.get("live_count", 0))))
		item.set_text(2, str(int(row_data.get("chunk_count", 0))))
		item.set_text(3, str(row_data.get("key", "")))
		item.set_metadata(0, row_data)
	_apply_archetype_filter_button.disabled = true


func _selected_archetype_row() -> Dictionary:
	var item: TreeItem = _archetype_tree.get_selected()
	if item == null:
		return {}
	var metadata: Variant = item.get_metadata(0)
	return metadata if metadata is Dictionary else {}


func _on_archetype_selected() -> void:
	_apply_archetype_filter_button.disabled = _selected_archetype_row().is_empty()


func _on_archetype_activated() -> void:
	_on_apply_archetype_filter_pressed()


func _on_apply_archetype_filter_pressed() -> void:
	var row: Dictionary = _selected_archetype_row()
	if row.is_empty():
		return
	_set_filter_list_selection(_with_list, row.get("filter_with", []))
	_set_filter_list_selection(_without_list, row.get("filter_without", []))
	_request_refresh_entities()
	_set_status("Applied exact archetype composition as entity filter")


func _set_filter_list_selection(list: ItemList, ids: Array) -> void:
	var wanted: Dictionary[int, bool] = {}
	for id_variant in ids:
		wanted[int(id_variant)] = true
	list.deselect_all()
	for index in range(list.item_count):
		if wanted.has(int(list.get_item_metadata(index))):
			list.select(index, false)


func _on_refresh_systems_pressed() -> void:
	if _active_world_id != 0:
		_send_request("list_systems", {"world_id": _active_world_id})


func _handle_systems_response(payload: Dictionary) -> void:
	_active_world_profiling_available = bool(payload.get("profiling_available", false))
	if not _active_world_profiling_available:
		_system_metrics_by_id.clear()
	_system_group_rows = (payload.get("groups", []) as Array).duplicate(true)
	_system_rows = (payload.get("systems", []) as Array).duplicate(true)
	_render_systems()


func _configure_systems_tree_columns(profiling_available: bool) -> void:
	if _systems_tree == null:
		return
	_systems_tree.columns = 5 if profiling_available else 4
	_systems_tree.set_column_title(0, "System")
	_systems_tree.set_column_title(1, "Group / schedule")
	_systems_tree.set_column_title(2, "Enabled")
	if profiling_available:
		_systems_tree.set_column_title(3, "Tracing")
		_systems_tree.set_column_title(4, "Metrics / query")
	else:
		_systems_tree.set_column_title(3, "Query")


func _render_systems() -> void:
	if _systems_tree == null:
		return
	_configure_systems_tree_columns(_active_world_profiling_available)
	_toggle_system_tracing_button.visible = _active_world_profiling_available
	_read_system_metrics_button.visible = _active_world_profiling_available
	_systems_tree.clear()
	var root: TreeItem = _systems_tree.create_item()
	for group_variant in _system_group_rows:
		var group: Dictionary = group_variant
		var group_item: TreeItem = _systems_tree.create_item(root)
		group_item.set_text(0, str(group.get("group", "")))
		group_item.set_text(1, str(group.get("schedule_state", "")))
		group_item.set_metadata(0, {"kind": "group"})
		for system_variant in group.get("systems", []):
			var system_row: Dictionary = (system_variant as Dictionary).duplicate(true)
			var system_id: int = int(system_row.get("system_instance_id", 0))
			if _system_metrics_by_id.has(system_id):
				var metrics_row: Dictionary = _system_metrics_by_id[system_id]
				for metric_key in SYSTEM_METRIC_KEYS:
					if metrics_row.has(metric_key):
						system_row[metric_key] = metrics_row[metric_key]
			var item: TreeItem = _systems_tree.create_item(group_item)
			item.set_text(0, str(system_row.get("name", system_id)))
			item.set_text(1, "%s / %s" % [
				str(system_row.get("group", "")), str(system_row.get("schedule_state", ""))
			])
			item.set_text(2, str(bool(system_row.get("enabled", false))))
			if _active_world_profiling_available:
				item.set_text(3, str(bool(system_row.get("tracing_enabled", true))))
				item.set_text(4, _system_details_text(system_row))
			else:
				item.set_text(3, _system_query_text(system_row))
			system_row["kind"] = "system"
			item.set_metadata(0, system_row)
		group_item.collapsed = false
	_update_system_buttons()


func _system_query_text(system_row: Dictionary) -> String:
	if not bool(system_row.get("query_available", false)):
		return "query N/A"
	return "query +%s -%s" % [
		str(system_row.get("query_with", [])), str(system_row.get("query_without", []))
	]


func _system_details_text(system_row: Dictionary) -> String:
	var parts: Array[String] = [_system_query_text(system_row)]
	if system_row.has("invocations"):
		var matched_text: String = "N/A"
		if bool(system_row.get("matched_entities_available", false)):
			matched_text = str(system_row.get("matched_entities", 0))
		parts.append("runs=%d process=%dus flush=%dus total=%dus matched=%s" % [
			int(system_row.get("invocations", 0)),
			int(system_row.get("process_system_time_usec", 0)),
			int(system_row.get("command_buffer_flush_time_usec", 0)),
			int(system_row.get("total_time_usec", 0)),
			matched_text,
		])
	return " | ".join(parts)


func _selected_system_row() -> Dictionary:
	var item: TreeItem = _systems_tree.get_selected()
	if item == null:
		return {}
	var metadata: Variant = item.get_metadata(0)
	if not (metadata is Dictionary) or str((metadata as Dictionary).get("kind", "")) != "system":
		return {}
	return metadata


func _on_system_selected() -> void:
	_update_system_buttons()


func _update_system_buttons() -> void:
	var row: Dictionary = _selected_system_row()
	var has_system: bool = not row.is_empty()
	_use_system_filter_button.disabled = not has_system or not bool(row.get("query_available", false))
	_toggle_system_enabled_button.disabled = not has_system
	_toggle_system_tracing_button.disabled = not has_system or not _active_world_profiling_available
	_read_system_metrics_button.disabled = not _active_world_profiling_available


func _on_use_system_filter_pressed() -> void:
	var row: Dictionary = _selected_system_row()
	if row.is_empty() or not bool(row.get("query_available", false)):
		return
	_set_filter_list_selection(_with_list, row.get("query_with", []))
	_set_filter_list_selection(_without_list, row.get("query_without", []))
	_request_refresh_entities()
	_set_status("Applied system query as entity filter")


func _on_toggle_system_enabled_pressed() -> void:
	var row: Dictionary = _selected_system_row()
	if row.is_empty():
		return
	_send_request("set_system_enabled", {
		"world_id": _active_world_id,
		"system_instance_id": int(row.get("system_instance_id", 0)),
		"enabled": not bool(row.get("enabled", false)),
	})
	_set_status("System enabled intent queued for frame-end application")


func _on_toggle_system_tracing_pressed() -> void:
	var row: Dictionary = _selected_system_row()
	if row.is_empty():
		return
	_send_request("set_system_tracing", {
		"world_id": _active_world_id,
		"system_instance_id": int(row.get("system_instance_id", 0)),
		"tracing_enabled": not bool(row.get("tracing_enabled", true)),
	})
	_set_status("System tracing intent queued for frame-end application")


func _on_read_system_metrics_pressed() -> void:
	var row: Dictionary = _selected_system_row()
	var payload: Dictionary = {"world_id": _active_world_id}
	if not row.is_empty():
		payload["system_instance_id"] = int(row.get("system_instance_id", 0))
	_send_request("read_system_metrics", payload)


func _handle_system_intent_response(_payload: Dictionary) -> void:
	_set_status("System intent applied at the debugger mutation system tick")
	_send_request("list_systems", {"world_id": _active_world_id})


func _handle_system_metrics_response(payload: Dictionary) -> void:
	for metrics_variant in payload.get("systems", []):
		var metrics: Dictionary = metrics_variant
		_system_metrics_by_id[int(metrics.get("system_instance_id", 0))] = metrics
	_render_systems()
	_set_status("System metrics read and reset (single-consumer reset-on-read model)")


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
