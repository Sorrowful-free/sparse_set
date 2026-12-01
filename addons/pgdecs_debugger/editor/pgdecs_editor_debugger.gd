@tool
class_name PGDECSEditorDebugger
extends EditorDebuggerPlugin

const TabScript = preload("res://addons/pgdecs_debugger/editor/pgdecs_editor_debugger_tab.gd")
const Protocol = preload("res://addons/pgdecs_debugger/core/pgdecs_debugger_protocol.gd")

var _tabs: Dictionary = {}


func _has_capture(capture: String) -> bool:
	return capture == Protocol.CAPTURE


func _capture(message: String, data: Array, session_id: int) -> bool:
	var normalized_message: String = Protocol.normalize_capture_message(message)
	if normalized_message != Protocol.RESPONSE_OPERATION:
		return false
	var tab = _tabs.get(session_id, null)
	if tab == null or data.is_empty() or not (data[0] is Dictionary):
		return true
	tab.handle_response(data[0])
	return true


func _setup_session(session_id: int) -> void:
	var tab = TabScript.new()
	tab.name = "PGDECS"
	_tabs[session_id] = tab
	var session: EditorDebuggerSession = get_session(session_id)
	tab.set_debugger_session(session)
	if not session.started.is_connected(tab.on_session_started):
		session.started.connect(tab.on_session_started)
	if not session.stopped.is_connected(tab.on_session_stopped):
		session.stopped.connect(tab.on_session_stopped)
	session.add_session_tab(tab)

