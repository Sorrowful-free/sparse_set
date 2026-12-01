class_name PGDECSDebuggerUtils
extends RefCounted

const DEFAULT_PAGE_SIZE: int = 500
const MAX_TEXT_LENGTH: int = 512


static func entity_label(entity_id: int) -> String:
	return "%d#%d" % [ECSEntityHandle.index_of(entity_id), ECSEntityHandle.generation_of(entity_id)]


static func stable_entity_sort_less(a: int, b: int) -> bool:
	var a_index: int = ECSEntityHandle.index_of(a)
	var b_index: int = ECSEntityHandle.index_of(b)
	if a_index != b_index:
		return a_index < b_index
	return ECSEntityHandle.generation_of(a) < ECSEntityHandle.generation_of(b)


## Stable ordering for debugger snapshots: logical entity index first, then generation.
static func stable_sort_entity_ids(entity_ids: PackedInt64Array) -> PackedInt64Array:
	var values: Array[int] = []
	values.resize(entity_ids.size())
	for i in range(entity_ids.size()):
		values[i] = entity_ids[i]
	values.sort_custom(stable_entity_sort_less)
	var result: PackedInt64Array = PackedInt64Array()
	result.resize(values.size())
	for i in range(values.size()):
		result[i] = values[i]
	return result


static func ids_to_array(entity_ids: PackedInt64Array) -> Array[int]:
	var result: Array[int] = []
	result.resize(entity_ids.size())
	for i in range(entity_ids.size()):
		result[i] = entity_ids[i]
	return result


static func packed_ids_from_array(ids: Array) -> PackedInt64Array:
	var result: PackedInt64Array = PackedInt64Array()
	for value in ids:
		result.append(int(value))
	return result


static func sorted_unique_ids(ids: Array) -> Array[int]:
	var result: Array[int] = []
	var seen: Dictionary[int, bool] = {}
	for value in ids:
		var id: int = int(value)
		if seen.has(id):
			continue
		seen[id] = true
		result.append(id)
	result.sort()
	return result


static func filter_cache_key(with_ids: Array, without_ids: Array) -> String:
	var with_sorted: Array[int] = sorted_unique_ids(with_ids)
	var without_sorted: Array[int] = sorted_unique_ids(without_ids)
	return "%s|%s" % [str(with_sorted), str(without_sorted)]


## Server-side page slice over an already cached sorted snapshot. Pages are clamped.
static func slice_page(
	entity_ids: PackedInt64Array, requested_page: int, requested_page_size: int
) -> Dictionary:
	var page_size: int = maxi(1, requested_page_size)
	var total: int = entity_ids.size()
	var page_count: int = int(ceili(float(total) / float(page_size)))
	var page: int = clampi(requested_page, 0, maxi(0, page_count - 1))
	var start: int = mini(page * page_size, total)
	var end: int = mini(start + page_size, total)
	var page_ids: Array[int] = []
	for i in range(start, end):
		page_ids.append(entity_ids[i])
	return {
		"ids": page_ids,
		"page": page,
		"page_size": page_size,
		"page_count": page_count,
		"total": total,
		"start": start,
		"end": end,
	}


static func clip_text(text: String, max_length: int = MAX_TEXT_LENGTH) -> String:
	if text.length() <= max_length:
		return text
	return text.substr(0, max_length) + "…"


## Read-only serialization summary. Objects are never sent as Objects through the debugger protocol.
static func summarize_variant(value: Variant) -> Dictionary:
	var result: Dictionary = {
		"variant_type": typeof(value),
		"variant_type_name": type_string(typeof(value)),
		"text": "null",
		"kind": "value",
	}
	if value == null:
		result["kind"] = "null"
		return result
	if value is Object:
		var object_value: Object = value as Object
		var valid: bool = is_instance_valid(object_value)
		result["kind"] = "object"
		result["valid"] = valid
		if not valid:
			result["text"] = "<freed object>"
			return result
		var object_type: String = object_value.get_class()
		var object_script: Script = object_value.get_script() as Script
		var script_path: String = ""
		if object_script != null:
			var global_script_name: String = object_script.get_global_name()
			if not global_script_name.is_empty():
				object_type = global_script_name
			script_path = object_script.resource_path
		result["object_type"] = object_type
		if not script_path.is_empty():
			result["script_path"] = script_path
		result["instance_id"] = object_value.get_instance_id()
		var details: Array[String] = []
		if object_value is Node:
			var node_value: Node = object_value as Node
			if node_value.is_inside_tree():
				var node_path_text: String = str(node_value.get_path())
				result["node_path"] = node_path_text
				details.append(node_path_text)
		if object_value is Resource:
			var resource_value: Resource = object_value as Resource
			if not resource_value.resource_path.is_empty():
				result["resource_path"] = resource_value.resource_path
				details.append(resource_value.resource_path)
		var suffix: String = ""
		if not details.is_empty():
			suffix = " " + " ".join(details)
		var object_text: String = "%s valid=%s id=%d%s" % [
			object_type, str(valid), object_value.get_instance_id(), suffix
		]
		result["text"] = clip_text(object_text)
		return result
	if _is_packed_array_type(typeof(value)):
		var element_count: int = value.size()
		var preview_count: int = mini(element_count, 16)
		var preview_parts: Array[String] = []
		for i in range(preview_count):
			preview_parts.append(str(value[i]))
		var truncated_suffix: String = ", …" if element_count > preview_count else ""
		result["kind"] = "packed_array"
		result["element_count"] = element_count
		var packed_text: String = "%s(size=%d, [%s%s])" % [
			type_string(typeof(value)), element_count, ", ".join(preview_parts), truncated_suffix
		]
		result["text"] = clip_text(packed_text)
		return result
	result["text"] = clip_text(str(value))
	return result


static func _is_packed_array_type(variant_type: int) -> bool:
	return [
		TYPE_PACKED_BYTE_ARRAY,
		TYPE_PACKED_INT32_ARRAY,
		TYPE_PACKED_INT64_ARRAY,
		TYPE_PACKED_FLOAT32_ARRAY,
		TYPE_PACKED_FLOAT64_ARRAY,
		TYPE_PACKED_STRING_ARRAY,
		TYPE_PACKED_VECTOR2_ARRAY,
		TYPE_PACKED_VECTOR3_ARRAY,
		TYPE_PACKED_COLOR_ARRAY,
		TYPE_PACKED_VECTOR4_ARRAY,
	].has(variant_type)
