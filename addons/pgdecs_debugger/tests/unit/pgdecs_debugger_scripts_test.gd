extends GutTest
class_name PGDECSDebuggerScriptsTest


func test_debugger_scripts_parse_and_load() -> void:
	var paths: Array[String] = [
		"res://addons/pgdecs_debugger/core/pgdecs_debugger_utils.gd",
		"res://addons/pgdecs_debugger/core/pgdecs_debugger_schema.gd",
		"res://addons/pgdecs_debugger/core/pgdecs_debugger_protocol.gd",
		"res://addons/pgdecs_debugger/core/pgdecs_debugger_values.gd",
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
