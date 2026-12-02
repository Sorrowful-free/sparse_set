extends GutTest
class_name PGDECSDebuggerValuesTest

const Values = preload("res://addons/pgdecs_debugger/core/pgdecs_debugger_values.gd")


func test_packed_storage_types_map_to_scalar_variant_types() -> void:
	assert_eq(Values.expected_variant_type(ECSComponent.Type.PACKED_VECTOR2), TYPE_VECTOR2)
	assert_eq(Values.expected_variant_type(ECSComponent.Type.PACKED_VECTOR3), TYPE_VECTOR3)
	assert_eq(Values.expected_variant_type(ECSComponent.Type.PACKED_VECTOR4), TYPE_VECTOR4)
	assert_eq(Values.expected_variant_type(ECSComponent.Type.PACKED_STRING), TYPE_STRING)
	assert_eq(Values.expected_variant_type(ECSComponent.Type.PACKED_FLOAT32), TYPE_FLOAT)
	assert_eq(Values.expected_variant_type(ECSComponent.Type.PACKED_FLOAT64), TYPE_FLOAT)
	assert_eq(Values.expected_variant_type(ECSComponent.Type.PACKED_INT32), TYPE_INT)
	assert_eq(Values.expected_variant_type(ECSComponent.Type.PACKED_INT64), TYPE_INT)
	assert_eq(Values.expected_variant_type(ECSComponent.Type.PACKED_BYTE), TYPE_INT)
	assert_eq(Values.expected_variant_type(ECSComponent.Type.PACKED_COLOR), TYPE_COLOR)


func test_validate_value_enforces_actual_variant_type() -> void:
	assert_true(bool(Values.validate_value(
		ECSComponent.Type.PACKED_VECTOR2, Vector2(1, 2)
	).get("ok", false)))
	var wrong_type: Dictionary = Values.validate_value(ECSComponent.Type.INT, 1.5)
	assert_false(bool(wrong_type.get("ok", true)))
	assert_true(str(wrong_type.get("error", "")).contains("does not match"))


func test_reference_types_are_read_only_but_node_path_is_value_editable() -> void:
	assert_true(Values.is_read_only_storage_type(ECSComponent.Type.RESOURCE))
	assert_false(Values.is_read_only_storage_type(ECSComponent.Type.NODE))
	assert_true(Values.is_read_only_storage_type(ECSComponent.Type.OBJECT))
	assert_false(Values.is_read_only_storage_type(ECSComponent.Type.NODEPATH))
	assert_true(Values.is_editable_storage_type(ECSComponent.Type.NODEPATH))
	assert_true(Values.is_editable_storage_type(ECSComponent.Type.TIMER))


func test_parse_text_value_scalars() -> void:
	assert_eq(Values.parse_text_value(ECSComponent.Type.BOOL, "true")["value"], true)
	assert_eq(Values.parse_text_value(ECSComponent.Type.INT, "-12")["value"], -12)
	assert_eq(Values.parse_text_value(ECSComponent.Type.FLOAT, "1.5")["value"], 1.5)
	assert_eq(Values.parse_text_value(ECSComponent.Type.STRING, " abc ")["value"], " abc ")
	var parsed_name: Dictionary = Values.parse_text_value(ECSComponent.Type.STRINGNAME, "abc")
	assert_eq(parsed_name["value"], StringName("abc"))
	var quoted_text: String = "&" + "\"" + "abc" + "\""
	var parsed_quoted: Dictionary = Values.parse_text_value(ECSComponent.Type.STRINGNAME, quoted_text)
	assert_eq(parsed_quoted["value"], StringName("abc"))
	var parsed_path: Dictionary = Values.parse_text_value(
		ECSComponent.Type.NODEPATH, "/root/world/player"
	)
	assert_true(bool(parsed_path.get("ok", false)), str(parsed_path.get("error", "")))
	assert_eq(parsed_path["value"], NodePath("/root/world/player"))


func test_parse_text_value_complex_variant() -> void:
	var parsed: Dictionary = Values.parse_text_value(
		ECSComponent.Type.PACKED_VECTOR3, "Vector3(1, 2, 3)"
	)
	assert_true(bool(parsed.get("ok", false)), str(parsed.get("error", "")))
	assert_eq(parsed.get("value"), Vector3(1, 2, 3))
	var invalid: Dictionary = Values.parse_text_value(ECSComponent.Type.INT, "1.2")
	assert_false(bool(invalid.get("ok", true)))


func test_node_path_display_and_legacy_text_round_trip_without_wrapper() -> void:
	var path: NodePath = NodePath("/root/world/player")
	assert_eq(Values.value_to_text(path), "/root/world/player")
	var plain: Dictionary = Values.parse_node_path_text("/root/world/player")
	assert_true(bool(plain.get("ok", false)), str(plain.get("error", "")))
	assert_eq(plain.get("value"), path)
	var legacy: Dictionary = Values.parse_node_path_text('NodePath("/root/world/player")')
	assert_true(bool(legacy.get("ok", false)), str(legacy.get("error", "")))
	assert_eq(legacy.get("value"), path)


func test_editor_kind_covers_structured_required_types() -> void:
	assert_eq(Values.editor_kind(ECSComponent.Type.BOOL), "bool")
	assert_eq(Values.editor_kind(ECSComponent.Type.INT), "int")
	assert_eq(Values.editor_kind(ECSComponent.Type.FLOAT), "float")
	assert_eq(Values.editor_kind(ECSComponent.Type.STRING), "string")
	assert_eq(Values.editor_kind(ECSComponent.Type.VECTOR2), "vector2")
	assert_eq(Values.editor_kind(ECSComponent.Type.VECTOR3), "vector3")
	assert_eq(Values.editor_kind(ECSComponent.Type.VECTOR4), "vector4")
	assert_eq(Values.editor_kind(ECSComponent.Type.COLOR), "color")
	assert_eq(Values.editor_kind(ECSComponent.Type.RECT2), "rect2")
	assert_eq(Values.editor_kind(ECSComponent.Type.RECT2I), "rect2i")
	assert_eq(Values.editor_kind(ECSComponent.Type.TRANSFORM2D), "transform2d")
	assert_eq(Values.editor_kind(ECSComponent.Type.TRANSFORM3D), "transform3d")
