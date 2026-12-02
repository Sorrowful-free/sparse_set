extends GutTest
class_name PGDECSDebuggerScriptsTest


func test_debugger_scripts_parse_and_load() -> void:
	var paths: Array[String] = [
		"res://addons/pgdecs_debugger/core/pgdecs_debugger_utils.gd",
		"res://addons/pgdecs_debugger/core/pgdecs_debugger_schema.gd",
		"res://addons/pgdecs_debugger/core/pgdecs_debugger_protocol.gd",
		"res://addons/pgdecs_debugger/core/pgdecs_debugger_values.gd",
		"res://addons/pgdecs_debugger/runtime/pgdecs_debug_system_runner.gd",
		"res://addons/pgdecs_debugger/runtime/pgdecs_debug_world.gd",
		"res://addons/pgdecs_debugger/runtime/pgdecs_debugger_mutation_system.gd",
		"res://addons/pgdecs_debugger/runtime/pgdecs_debugger_probe.gd",
		"res://addons/pgdecs_debugger/editor/pgdecs_editor_debugger.gd",
		"res://addons/pgdecs_debugger/editor/pgdecs_editor_debugger_tab.gd",
		"res://addons/pgdecs_debugger/plugin.gd",
	]
	for path in paths:
		assert_not_null(load(path), path)


func test_editor_tab_builds_ui_without_a_debugger_session() -> void:
	var tab = add_child_autofree(
		load("res://addons/pgdecs_debugger/editor/pgdecs_editor_debugger_tab.gd").new()
	)
	await wait_process_frames(1)
	assert_gt(tab.get_child_count(), 0)


func test_editor_tab_allows_managed_node_initial_value_only_for_staged_add() -> void:
	var tab = add_child_autofree(
		load("res://addons/pgdecs_debugger/editor/pgdecs_editor_debugger_tab.gd").new()
	)
	await wait_process_frames(1)
	tab._active_world_id = 10
	tab._selected_entity_id = 123
	tab._current_entity_snapshot = {"entity_id": 123, "alive": true}
	tab._inspected_entry = {
		"component_id": 6,
		"name": "Visual",
		"kind": "component",
		"present": false,
		"storage_type": ECSComponent.Type.NODE2D,
		"managed_node": true,
		"node_reference": true,
	}
	var staged_add: Array[Dictionary] = [{"op": "add", "component_id": 6}]
	tab._staged_operations = staged_add
	tab._rebuild_value_editor()
	tab._update_composition_button()
	assert_false(tab._stage_set_button.disabled)
	assert_eq(str(tab._value_fields.get("kind", "")), "node_reference")

	tab._inspected_entry["present"] = true
	var no_operations: Array[Dictionary] = []
	tab._staged_operations = no_operations
	tab._rebuild_value_editor()
	tab._update_composition_button()
	assert_true(tab._stage_set_button.disabled)
	assert_true(tab._value_fields.is_empty())


func test_destroy_confirmation_distinguishes_managed_and_unmanaged_references() -> void:
	var tab = add_child_autofree(
		load("res://addons/pgdecs_debugger/editor/pgdecs_editor_debugger_tab.gd").new()
	)
	await wait_process_frames(1)
	tab._current_entity_snapshot = {
		"components": [
			{
				"id": 6,
				"name": "ManagedVisual",
				"storage_type": ECSComponent.Type.NODE2D,
				"managed_node": true,
			},
			{
				"id": 5,
				"name": "ExternalVisual",
				"storage_type": ECSComponent.Type.NODE2D,
				"managed_node": false,
			},
		],
	}
	var text: String = tab._destroy_confirmation_text()
	assert_true(text.contains("Managed Node lifecycle count: 1"))
	assert_true(text.contains("ExternalVisual"))
	assert_true(text.contains("ownership, pooling and release are bypassed"))
