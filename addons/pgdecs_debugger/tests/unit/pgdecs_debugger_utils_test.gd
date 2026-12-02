extends GutTest
class_name PGDECSDebuggerUtilsTest

const Utils = preload("res://addons/pgdecs_debugger/core/pgdecs_debugger_utils.gd")
const Protocol = preload("res://addons/pgdecs_debugger/core/pgdecs_debugger_protocol.gd")


func test_entity_label_uses_index_hash_generation() -> void:
	var entity_id: int = ECSEntityHandle.make(12, 1)
	assert_eq(Utils.entity_label(entity_id), "12#1")


func test_stable_entity_sort_orders_by_index_then_generation() -> void:
	var high_index: int = ECSEntityHandle.make(20, 1)
	var low_index_new_generation: int = ECSEntityHandle.make(3, 2)
	var low_index_old_generation: int = ECSEntityHandle.make(3, 1)
	var sorted: PackedInt64Array = Utils.stable_sort_entity_ids(PackedInt64Array([
		high_index,
		low_index_new_generation,
		low_index_old_generation,
	]))
	assert_eq(sorted.size(), 3)
	assert_eq(sorted[0], low_index_old_generation)
	assert_eq(sorted[1], low_index_new_generation)
	assert_eq(sorted[2], high_index)


func test_slice_page_clamps_and_returns_stable_page_data() -> void:
	var ids: PackedInt64Array = PackedInt64Array([1, 2, 3, 4, 5])
	var page: Dictionary = Utils.slice_page(ids, 99, 2)
	assert_eq(page["total"], 5)
	assert_eq(page["page_count"], 3)
	assert_eq(page["page"], 2)
	assert_eq(page["ids"], [5])
	var empty_page: Dictionary = Utils.slice_page(PackedInt64Array(), 0, 500)
	assert_eq(empty_page["total"], 0)
	assert_eq(empty_page["page_count"], 0)
	assert_eq(empty_page["ids"], [])


func test_filter_cache_key_is_order_independent_and_unique() -> void:
	var first: String = Utils.filter_cache_key([3, 1, 3], [8, 2])
	var second: String = Utils.filter_cache_key([1, 3], [2, 8])
	assert_eq(first, second)
	assert_ne(first, Utils.filter_cache_key([1, 3], [2]))


func test_summarize_variant_clips_scalar_text() -> void:
	var summary: Dictionary = Utils.summarize_variant("abc")
	assert_eq(summary["text"], "abc")
	assert_eq(summary["kind"], "value")
	var long_summary: Dictionary = Utils.summarize_variant("x".repeat(Utils.MAX_TEXT_LENGTH + 10))
	assert_true(str(long_summary["text"]).length() <= Utils.MAX_TEXT_LENGTH + 1)


func test_summarize_variant_summarizes_packed_arrays_without_bulk_payload() -> void:
	var values: PackedInt64Array = PackedInt64Array()
	for i in range(100):
		values.append(i)
	var summary: Dictionary = Utils.summarize_variant(values)
	assert_eq(summary["kind"], "packed_array")
	assert_eq(summary["element_count"], 100)
	assert_true(str(summary["text"]).length() <= Utils.MAX_TEXT_LENGTH + 1)
	assert_true(str(summary["text"]).contains("size=100"))


func test_summarize_variant_serializes_object_as_summary_only() -> void:
	var resource: Resource = Resource.new()
	var summary: Dictionary = Utils.summarize_variant(resource)
	assert_eq(summary["kind"], "object")
	assert_true(bool(summary["valid"]))
	assert_true(summary.has("instance_id"))
	assert_false(summary.has("object"))
	assert_true(summary.get("text") is String)


func test_protocol_capture_messages_are_shared_and_normalized() -> void:
	assert_eq(Protocol.capture_message("ping"), "pgdecs_debugger:ping")
	for op in [
		"create_entity",
		"destroy_entity",
		"list_archetypes",
		"list_systems",
		"set_system_enabled",
		"set_system_tracing",
		"read_system_metrics",
	]:
		assert_eq(Protocol.capture_message(op), "pgdecs_debugger:%s" % op)
		assert_eq(Protocol.normalize_capture_message(Protocol.capture_message(op)), op)
	assert_eq(
		Protocol.normalize_capture_message("pgdecs_debugger:response"),
		"response"
	)
	assert_eq(Protocol.normalize_capture_message("response"), "response")
