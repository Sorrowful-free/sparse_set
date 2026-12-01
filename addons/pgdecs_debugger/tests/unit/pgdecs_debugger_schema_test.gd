extends GutTest
class_name PGDECSDebuggerSchemaTest

const Schema = preload("res://addons/pgdecs_debugger/core/pgdecs_debugger_schema.gd")


func test_collect_constant_candidates_supports_nested_enums_and_top_level_constants() -> void:
	var constant_map: Dictionary = {
		"Component": {
			"POSITION": 1,
			"VELOCITY": 2,
		},
		"Tag": {
			"PROJECTILE": 100,
		},
		"CUSTOM_ID": 7,
	}
	var candidates: Dictionary = Schema.collect_constant_candidates(constant_map)
	assert_eq((candidates[1] as Array), ["Component.POSITION"])
	assert_eq((candidates[2] as Array), ["Component.VELOCITY"])
	assert_eq((candidates[100] as Array), ["Tag.PROJECTILE"])
	assert_eq((candidates[7] as Array), ["CUSTOM_ID"])


func test_choose_names_resolves_ambiguity_deterministically() -> void:
	var candidates: Dictionary = {
		1: ["Component.ZZZ", "Component.AAA", "Tag.T"],
	}
	var names: Dictionary = Schema.choose_names(candidates)
	assert_true(names.has(1))
	# Shortest wins first; equal-length ties are lexicographic. The important part is repeatability.
	assert_eq(names[1], Schema.choose_names(candidates)[1])
	assert_eq(names[1], "Tag.T")


func test_fallback_name_is_explicit_when_unresolved() -> void:
	assert_eq(Schema.display_name_for_id({}, 42, "Component"), "Component 42")
	assert_eq(Schema.display_name_for_id({}, 43, "Tag"), "Tag 43")


func test_merge_missing_candidates_does_not_override_primary_names() -> void:
	var primary: Dictionary = {1: ["Component.POSITION"]}
	var secondary: Dictionary = {1: ["Other.POSITION"], 2: ["Component.VELOCITY"]}
	var merged: Dictionary = Schema.merge_missing_candidates(primary, secondary)
	assert_eq((merged[1] as Array), ["Component.POSITION"])
	assert_eq((merged[2] as Array), ["Component.VELOCITY"])


func test_component_type_name_comes_from_ecs_enum_programmatically() -> void:
	assert_eq(Schema.component_type_name(int(ECSComponent.Type.PACKED_VECTOR2)), "PACKED_VECTOR2")
	assert_eq(Schema.component_type_name(int(ECSComponent.Type.NODE)), "NODE")
	assert_true(Schema.component_type_name(-100).begins_with("UNKNOWN"))
