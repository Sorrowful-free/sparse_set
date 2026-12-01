extends GutTest
class_name PGDECSDebuggerScriptsTest


func test_debugger_scripts_parse_and_load() -> void:
	var paths: Array[String] = [
		"res://addons/pgdecs_debugger/core/pgdecs_debugger_utils.gd",
		"res://addons/pgdecs_debugger/core/pgdecs_debugger_schema.gd",
		"res://addons/pgdecs_debugger/core/pgdecs_debugger_protocol.gd",
		"res://addons/pgdecs_debugger/runtime/pgdecs_debugger_probe.gd",
		"res://addons/pgdecs_debugger/editor/pgdecs_editor_debugger.gd",
		"res://addons/pgdecs_debugger/editor/pgdecs_editor_debugger_tab.gd",
		"res://addons/pgdecs_debugger/plugin.gd",
	]
	for path in paths:
		assert_not_null(load(path), path)
