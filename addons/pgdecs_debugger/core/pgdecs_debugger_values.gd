class_name PGDECSDebuggerValues
extends RefCounted

## Shared storage-type mapping and text parsing rules for editor and runtime.


static func expected_variant_type(storage_type: int) -> int:
	if [
		ECSComponent.Type.PACKED_BYTE,
		ECSComponent.Type.PACKED_INT64,
		ECSComponent.Type.PACKED_INT32,
		ECSComponent.Type.INT,
	].has(storage_type):
		return TYPE_INT
	if [
		ECSComponent.Type.PACKED_FLOAT64,
		ECSComponent.Type.PACKED_FLOAT32,
		ECSComponent.Type.FLOAT,
	].has(storage_type):
		return TYPE_FLOAT
	if [
		ECSComponent.Type.PACKED_STRING,
		ECSComponent.Type.STRING,
	].has(storage_type):
		return TYPE_STRING
	if [
		ECSComponent.Type.PACKED_COLOR,
		ECSComponent.Type.COLOR,
	].has(storage_type):
		return TYPE_COLOR
	if [
		ECSComponent.Type.PACKED_VECTOR2,
		ECSComponent.Type.VECTOR2,
	].has(storage_type):
		return TYPE_VECTOR2
	if [
		ECSComponent.Type.PACKED_VECTOR3,
		ECSComponent.Type.VECTOR3,
	].has(storage_type):
		return TYPE_VECTOR3
	if [
		ECSComponent.Type.PACKED_VECTOR4,
		ECSComponent.Type.VECTOR4,
	].has(storage_type):
		return TYPE_VECTOR4
	match storage_type:
		ECSComponent.Type.BOOL:
			return TYPE_BOOL
		ECSComponent.Type.AABB:
			return TYPE_AABB
		ECSComponent.Type.RECT2:
			return TYPE_RECT2
		ECSComponent.Type.RECT2I:
			return TYPE_RECT2I
		ECSComponent.Type.BASIS:
			return TYPE_BASIS
		ECSComponent.Type.PLANE:
			return TYPE_PLANE
		ECSComponent.Type.PROJECTION:
			return TYPE_PROJECTION
		ECSComponent.Type.TRANSFORM2D:
			return TYPE_TRANSFORM2D
		ECSComponent.Type.TRANSFORM3D:
			return TYPE_TRANSFORM3D
		ECSComponent.Type.QUATERNION:
			return TYPE_QUATERNION
		ECSComponent.Type.VECTOR2I:
			return TYPE_VECTOR2I
		ECSComponent.Type.VECTOR3I:
			return TYPE_VECTOR3I
		ECSComponent.Type.VECTOR4I:
			return TYPE_VECTOR4I
		ECSComponent.Type.STRINGNAME:
			return TYPE_STRING_NAME
		ECSComponent.Type.NODEPATH:
			return TYPE_NODE_PATH
		ECSComponent.Type.RID:
			return TYPE_RID
		_:
			if is_reference_storage_type(storage_type):
				return TYPE_OBJECT
			return TYPE_NIL


static func is_reference_storage_type(storage_type: int) -> bool:
	return [
		ECSComponent.Type.RESOURCE,
		ECSComponent.Type.PACKED_SCENE,
		ECSComponent.Type.NODE,
		ECSComponent.Type.NODE2D,
		ECSComponent.Type.NODE3D,
		ECSComponent.Type.OBJECT,
		ECSComponent.Type.REFCOUNTED,
		ECSComponent.Type.TWEEN,
		ECSComponent.Type.ANIMATION_PLAYER,
		ECSComponent.Type.ANIMATION_TREE,
		ECSComponent.Type.MESH_INSTANCE_2D,
		ECSComponent.Type.MESH_INSTANCE_3D,
		ECSComponent.Type.MULTI_MESH_INSTANCE_2D,
		ECSComponent.Type.MULTI_MESH_INSTANCE_3D,
		ECSComponent.Type.RIGID_BODY_2D,
		ECSComponent.Type.RIGID_BODY_3D,
		ECSComponent.Type.CHARACTER_BODY_2D,
		ECSComponent.Type.CHARACTER_BODY_3D,
		ECSComponent.Type.STATIC_BODY_2D,
		ECSComponent.Type.STATIC_BODY_3D,
		ECSComponent.Type.AREA_2D,
		ECSComponent.Type.AREA_3D,
		ECSComponent.Type.COLLISION_SHAPE_2D,
		ECSComponent.Type.COLLISION_SHAPE_3D,
		ECSComponent.Type.COLLISION_POLYGON_2D,
		ECSComponent.Type.COLLISION_POLYGON_3D,
		ECSComponent.Type.SHAPE_2D,
		ECSComponent.Type.SHAPE_3D,
		ECSComponent.Type.NAVIGATION_AGENT_2D,
		ECSComponent.Type.NAVIGATION_AGENT_3D,
		ECSComponent.Type.TIMER,
	].has(storage_type)


static func is_node_reference_storage_type(storage_type: int) -> bool:
	return ECSComponent.is_node_storage_type(storage_type)


## Resource/Object/RefCounted references remain read-only. Node-derived references can be
## repointed only when the concrete component is unmanaged; managed lifecycle is runtime metadata.
static func is_read_only_storage_type(storage_type: int) -> bool:
	return is_reference_storage_type(storage_type) and not is_node_reference_storage_type(storage_type)


static func is_editable_storage_type(storage_type: int) -> bool:
	if is_node_reference_storage_type(storage_type):
		return true
	var supported: bool = expected_variant_type(storage_type) != TYPE_NIL
	return supported and not is_read_only_storage_type(storage_type)


static func node_matches_storage_type(storage_type: int, value: Variant) -> bool:
	if not (value is Node):
		return false
	match storage_type:
		ECSComponent.Type.NODE:
			return true
		ECSComponent.Type.NODE2D:
			return value is Node2D
		ECSComponent.Type.NODE3D:
			return value is Node3D
		ECSComponent.Type.ANIMATION_PLAYER:
			return value is AnimationPlayer
		ECSComponent.Type.ANIMATION_TREE:
			return value is AnimationTree
		ECSComponent.Type.MESH_INSTANCE_2D:
			return value is MeshInstance2D
		ECSComponent.Type.MESH_INSTANCE_3D:
			return value is MeshInstance3D
		ECSComponent.Type.MULTI_MESH_INSTANCE_2D:
			return value is MultiMeshInstance2D
		ECSComponent.Type.MULTI_MESH_INSTANCE_3D:
			return value is MultiMeshInstance3D
		ECSComponent.Type.RIGID_BODY_2D:
			return value is RigidBody2D
		ECSComponent.Type.RIGID_BODY_3D:
			return value is RigidBody3D
		ECSComponent.Type.CHARACTER_BODY_2D:
			return value is CharacterBody2D
		ECSComponent.Type.CHARACTER_BODY_3D:
			return value is CharacterBody3D
		ECSComponent.Type.STATIC_BODY_2D:
			return value is StaticBody2D
		ECSComponent.Type.STATIC_BODY_3D:
			return value is StaticBody3D
		ECSComponent.Type.AREA_2D:
			return value is Area2D
		ECSComponent.Type.AREA_3D:
			return value is Area3D
		ECSComponent.Type.COLLISION_SHAPE_2D:
			return value is CollisionShape2D
		ECSComponent.Type.COLLISION_SHAPE_3D:
			return value is CollisionShape3D
		ECSComponent.Type.COLLISION_POLYGON_2D:
			return value is CollisionPolygon2D
		ECSComponent.Type.COLLISION_POLYGON_3D:
			return value is CollisionPolygon3D
		ECSComponent.Type.NAVIGATION_AGENT_2D:
			return value is NavigationAgent2D
		ECSComponent.Type.NAVIGATION_AGENT_3D:
			return value is NavigationAgent3D
		ECSComponent.Type.TIMER:
			return value is Timer
		_:
			return false


## Accepts plain `/root/x` text and legacy `NodePath("/root/x")` display text.
static func parse_node_path_text(text: String) -> Dictionary:
	var trimmed: String = text.strip_edges()
	if trimmed.begins_with("NodePath(") and trimmed.ends_with(")"):
		var inner: String = trimmed.substr("NodePath(".length(), trimmed.length() - "NodePath()".length())
		var unquoted: Variant = str_to_var(inner)
		if unquoted is String:
			trimmed = unquoted
	if trimmed.is_empty():
		return _error_result("NodePath must not be empty")
	return {"ok": true, "value": NodePath(trimmed), "error": ""}


## UI kind for scalar structured editors. All other editable values use validated text input.
static func editor_kind(storage_type: int) -> String:
	if is_node_reference_storage_type(storage_type):
		return "node_reference"
	if storage_type == ECSComponent.Type.BOOL:
		return "bool"
	if [
		ECSComponent.Type.PACKED_BYTE,
		ECSComponent.Type.PACKED_INT64,
		ECSComponent.Type.PACKED_INT32,
		ECSComponent.Type.INT,
	].has(storage_type):
		return "int"
	if [
		ECSComponent.Type.PACKED_FLOAT64,
		ECSComponent.Type.PACKED_FLOAT32,
		ECSComponent.Type.FLOAT,
	].has(storage_type):
		return "float"
	if [
		ECSComponent.Type.PACKED_STRING,
		ECSComponent.Type.STRING,
	].has(storage_type):
		return "string"
	if [
		ECSComponent.Type.PACKED_VECTOR2,
		ECSComponent.Type.VECTOR2,
	].has(storage_type):
		return "vector2"
	if [
		ECSComponent.Type.PACKED_VECTOR3,
		ECSComponent.Type.VECTOR3,
	].has(storage_type):
		return "vector3"
	if [
		ECSComponent.Type.PACKED_VECTOR4,
		ECSComponent.Type.VECTOR4,
	].has(storage_type):
		return "vector4"
	if [
		ECSComponent.Type.PACKED_COLOR,
		ECSComponent.Type.COLOR,
	].has(storage_type):
		return "color"
	match storage_type:
		ECSComponent.Type.RECT2:
			return "rect2"
		ECSComponent.Type.RECT2I:
			return "rect2i"
		ECSComponent.Type.TRANSFORM2D:
			return "transform2d"
		ECSComponent.Type.TRANSFORM3D:
			return "transform3d"
		_:
			return "text"


static func validate_value(storage_type: int, value: Variant) -> Dictionary:
	if is_read_only_storage_type(storage_type):
		return _error_result("Resource/Object reference storage is read-only")
	var expected_type: int = expected_variant_type(storage_type)
	if expected_type == TYPE_NIL:
		return _error_result("Unsupported storage type: %d" % storage_type)
	if typeof(value) != expected_type:
		return _error_result(
			"Value type %s does not match storage type %s" % [
				type_string(typeof(value)), type_string(expected_type)
			]
		)
	return {"ok": true, "error": ""}


## Parses fallback text input using explicit scalar rules first and str_to_var for complex values.
static func parse_text_value(storage_type: int, text: String) -> Dictionary:
	if is_read_only_storage_type(storage_type):
		return _error_result("Resource/Object reference storage is read-only")
	var expected_type: int = expected_variant_type(storage_type)
	if expected_type == TYPE_NIL:
		return _error_result("Unsupported storage type: %d" % storage_type)
	var trimmed: String = text.strip_edges()
	var parsed: Variant = null
	match expected_type:
		TYPE_BOOL:
			var lower: String = trimmed.to_lower()
			if lower == "true":
				parsed = true
			elif lower == "false":
				parsed = false
			else:
				return _error_result("Expected true or false")
		TYPE_INT:
			if not trimmed.is_valid_int():
				return _error_result("Expected an integer")
			parsed = trimmed.to_int()
		TYPE_FLOAT:
			if not trimmed.is_valid_float():
				return _error_result("Expected a floating-point number")
			parsed = trimmed.to_float()
		TYPE_STRING:
			parsed = text
		TYPE_STRING_NAME:
			if trimmed.begins_with("&\"") or trimmed.begins_with("&'"):
				parsed = str_to_var(trimmed)
			else:
				parsed = StringName(text)
		TYPE_NODE_PATH:
			parsed = NodePath(trimmed)
		_:
			parsed = str_to_var(trimmed)
			if parsed == null:
				return _error_result(
					"Could not parse value as %s" % type_string(expected_type)
				)
	var validation: Dictionary = validate_value(storage_type, parsed)
	if not bool(validation.get("ok", false)):
		return _error_result(str(validation.get("error", "Invalid value")))
	return {"ok": true, "value": parsed, "error": ""}


static func value_to_text(value: Variant) -> String:
	if value == null:
		return ""
	if value is String:
		return value
	if typeof(value) == TYPE_STRING_NAME:
		return str(value)
	if typeof(value) == TYPE_NODE_PATH:
		return str(value)
	return var_to_str(value)


static func _error_result(message: String) -> Dictionary:
	return {"ok": false, "error": message}
