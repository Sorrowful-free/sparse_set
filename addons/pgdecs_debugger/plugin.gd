@tool
extends EditorPlugin

const DebuggerPluginScript = preload(
	"res://addons/pgdecs_debugger/editor/pgdecs_editor_debugger.gd"
)
const PROBE_AUTOLOAD_NAME: String = "PGDECSDebuggerProbe"
const PROBE_SCRIPT_PATH: String = "res://addons/pgdecs_debugger/runtime/pgdecs_debugger_probe.gd"

var _debugger_plugin: EditorDebuggerPlugin


func _enter_tree() -> void:
	add_autoload_singleton(PROBE_AUTOLOAD_NAME, PROBE_SCRIPT_PATH)
	_debugger_plugin = DebuggerPluginScript.new()
	add_debugger_plugin(_debugger_plugin)


func _exit_tree() -> void:
	if _debugger_plugin != null:
		remove_debugger_plugin(_debugger_plugin)
		_debugger_plugin = null
	remove_autoload_singleton(PROBE_AUTOLOAD_NAME)
