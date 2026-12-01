class_name PGDECSDebuggerProtocol
extends RefCounted

const CAPTURE: String = "pgdecs_debugger"
const RESPONSE_MESSAGE: String = "pgdecs_debugger:response"
const RESPONSE_OPERATION: String = "response"


static func capture_message(op: String) -> String:
	return "%s:%s" % [CAPTURE, op]


static func normalize_capture_message(message: String) -> String:
	var prefix: String = CAPTURE + ":"
	if message.begins_with(prefix):
		return message.substr(prefix.length())
	return message
