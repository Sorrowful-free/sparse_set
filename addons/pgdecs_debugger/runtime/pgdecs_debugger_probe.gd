class_name PGDECSDebuggerRuntimeProbe
extends Node

## Runtime read-only probe for the PGDECS editor debugger.
## It is installed as the PGDECSDebuggerProbe autoload by the editor plugin.

const Utils = preload("res://addons/pgdecs_debugger/core/pgdecs_debugger_utils.gd")
const Schema = preload("res://addons/pgdecs_debugger/core/pgdecs_debugger_schema.gd")
const Protocol = preload("res://addons/pgdecs_debugger/core/pgdecs_debugger_protocol.gd")

var _capture_registered: bool = false
## Latest snapshot only: {snapshot_key, world_id, ids, with_ids, without_ids, created_msec}.
var _query_snapshot: Dictionary = {}
## world_instance_id:path -> schema context; schema is static for a running world.
var _schema_context_cache: Dictionary = {}


func _ready() -> void:
	if not can_send_debugger_messages():
		return
	if not EngineDebugger.has_capture(Protocol.CAPTURE):
		EngineDebugger.register_message_capture(Protocol.CAPTURE, _handle_debugger_message)
		_capture_registered = true


func _exit_tree() -> void:
	if _capture_registered and EngineDebugger.has_capture(Protocol.CAPTURE):
		EngineDebugger.unregister_message_capture(Protocol.CAPTURE)
	_capture_registered = false


static func can_send_debugger_messages() -> bool:
	return not Engine.is_editor_hint() and OS.is_debug_build()


## EngineDebugger strips the capture prefix before invoking this callback in current Godot versions.
## The normalizer also accepts prefixed messages so the probe is robust
## across debugger implementations.
func _handle_debugger_message(message: String, data: Array) -> bool:
	var op: String = Protocol.normalize_capture_message(message)
	if data.is_empty() or not (data[0] is Dictionary):
		_send_response(0, op, false, {}, "Malformed request payload")
		return true
	var request: Dictionary = data[0]
	var request_id: int = int(request.get("request_id", 0))
	var result: Dictionary
	match op:
		"ping":
			result = _handle_ping(request)
		"list_worlds":
			result = _handle_list_worlds(request)
		"get_schema":
			result = _handle_get_schema(request)
		"refresh_entities":
			result = handle_refresh_entities_request(request)
		"get_entities_page":
			result = handle_get_entities_page_request(request)
		"get_entity":
			result = _handle_get_entity(request)
		_:
			result = _error_result("Unknown pgdecs_debugger operation: %s" % op)
	if bool(result.get("ok", false)):
		_send_response(request_id, op, true, result.get("payload", {}), "")
	else:
		_send_response(request_id, op, false, {}, str(result.get("error", "Unknown error")))
	return true


func _send_response(
	request_id: int, op: String, ok: bool, payload: Dictionary, error: String
) -> void:
	if not can_send_debugger_messages():
		return
	EngineDebugger.send_message(Protocol.RESPONSE_MESSAGE, [
		{
			"request_id": request_id,
			"op": op,
			"ok": ok,
			"payload": payload,
			"error": error,
		}
	])


func _ok_result(payload: Dictionary) -> Dictionary:
	return {"ok": true, "payload": payload, "error": ""}


func _error_result(message: String) -> Dictionary:
	return {"ok": false, "payload": {}, "error": message}


func _handle_ping(_request: Dictionary) -> Dictionary:
	return _ok_result({"pong": true, "time_msec": Time.get_ticks_msec()})


func _handle_list_worlds(_request: Dictionary) -> Dictionary:
	var worlds: Array = []
	var tree: SceneTree = get_tree()
	if tree != null and tree.root != null:
		_collect_worlds(tree.root, worlds)
	return _ok_result({"worlds": worlds})


func _collect_worlds(node: Node, out_worlds: Array) -> void:
	if node is ECSWorld:
		out_worlds.append(_world_info(node as ECSWorld))
	for child in node.get_children():
		_collect_worlds(child, out_worlds)


func _world_info(world: ECSWorld) -> Dictionary:
	return {
		"id": world.get_instance_id(),
		"name": str(world.name),
		"path": str(world.get_path()) if world.is_inside_tree() else "",
		"profile_applied": world.is_profile_applied(),
	}


func _find_world(world_id: int) -> ECSWorld:
	var tree: SceneTree = get_tree()
	if tree == null or tree.root == null:
		return null
	var worlds: Array = []
	_collect_worlds(tree.root, worlds)
	for info_variant in worlds:
		var info: Dictionary = info_variant
		if int(info.get("id", 0)) == world_id:
			var path: NodePath = NodePath(str(info.get("path", "")))
			if not str(path).is_empty():
				return tree.root.get_node_or_null(path) as ECSWorld
	return null


func _require_world(request: Dictionary) -> ECSWorld:
	var world_id: int = int(request.get("world_id", 0))
	if world_id == 0:
		return null
	return _find_world(world_id)


func _schema_context(world: ECSWorld) -> Dictionary:
	var context: Dictionary = {
		"ok": false,
		"error": "",
		"tags": [],
		"components": {},
		"names": {},
	}
	if world == null:
		context["error"] = "ECSWorld not found or no longer exists"
		return context
	var profile: ECSWorldProfile = world.profile
	if profile == null:
		context["error"] = "ECSWorld has no profile"
		return context
	var registry: ECSComponentRegistryStrategy = profile.component_registry_strategy
	if registry == null:
		context["error"] = "ECSWorld profile has no component registry strategy"
		return context
	if not registry.enabled:
		context["error"] = "ECSWorld component registry strategy is disabled"
		return context
	var tags: Array[int] = registry.get_tags()
	var components: Dictionary[int, ECSComponent.Type] = registry.get_components()
	var ids: Array[int] = []
	for tag_id in tags:
		ids.append(tag_id)
	for component_id in components.keys():
		ids.append(component_id)
	context["tags"] = tags
	context["components"] = components
	context["names"] = Schema.resolve_names_for_ids(registry, ids)
	context["ok"] = true
	return context


func _schema_context_for_world(world: ECSWorld) -> Dictionary:
	if world == null:
		return {
			"ok": false,
			"error": "ECSWorld not found or no longer exists",
			"tags": [],
			"components": {},
			"names": {},
		}
	var world_path: String = str(world.get_path()) if world.is_inside_tree() else world.name
	var cache_key: String = "%d:%s" % [world.get_instance_id(), world_path]
	if _schema_context_cache.has(cache_key):
		return _schema_context_cache[cache_key]
	var context: Dictionary = _schema_context(world)
	if bool(context.get("ok", false)):
		_schema_context_cache[cache_key] = context
	return context


func _handle_get_schema(request: Dictionary) -> Dictionary:
	var world: ECSWorld = _require_world(request)
	if world == null:
		return _error_result("ECSWorld not found or no longer exists")
	var context: Dictionary = _schema_context_for_world(world)
	if not bool(context.get("ok", false)):
		return _error_result(str(context.get("error", "Invalid ECS schema")))
	var names: Dictionary = context["names"]
	var tags_out: Array = []
	var tag_ids: Array = (context["tags"] as Array).duplicate()
	tag_ids.sort()
	for tag_id_variant in tag_ids:
		var tag_id: int = int(tag_id_variant)
		tags_out.append({
			"id": tag_id,
			"name": Schema.display_name_for_id(names, tag_id, "Tag"),
			"kind": "tag",
		})
	var components_out: Array = []
	var components: Dictionary = context["components"]
	var component_ids: Array = components.keys()
	component_ids.sort()
	for component_id_variant in component_ids:
		var component_id: int = int(component_id_variant)
		var storage_type: int = int(components[component_id_variant])
		components_out.append({
			"id": component_id,
			"name": Schema.display_name_for_id(names, component_id, "Component"),
			"kind": "component",
			"storage_type": storage_type,
			"storage_type_name": Schema.component_type_name(storage_type),
		})
	return _ok_result({
		"world": _world_info(world),
		"tags": tags_out,
		"components": components_out,
	})


func _read_filter_ids(request: Dictionary, key: String) -> Array[int]:
	var raw: Array = request.get(key, [])
	return Utils.sorted_unique_ids(raw)


func _snapshot_key(world_id: int, with_ids: Array, without_ids: Array) -> String:
	return "%d:%s" % [world_id, Utils.filter_cache_key(with_ids, without_ids)]


func _validate_filter_against_schema(
	schema_context: Dictionary, with_ids: Array[int], without_ids: Array[int]
) -> String:
	for component_id in with_ids:
		if without_ids.has(component_id):
			return "Component/tag id cannot be in both WITH and WITHOUT filters: %d" % component_id
	var registered: Dictionary[int, bool] = {}
	for tag_id in schema_context.get("tags", []):
		registered[int(tag_id)] = true
	var components: Dictionary = schema_context.get("components", {})
	for component_id_variant in components.keys():
		registered[int(component_id_variant)] = true
	for component_id in with_ids:
		if not registered.has(component_id):
			var error_message: String = "Unknown component/tag id in WITH filter: %d" % component_id
			return error_message
	for component_id in without_ids:
		if not registered.has(component_id):
			var error_message: String = "Unknown component/tag id in WITHOUT filter: %d" % component_id
			return error_message
	return ""


func _build_page_payload(
	ids: PackedInt64Array,
	request: Dictionary,
	snapshot_key: String,
	with_ids: Array[int],
	without_ids: Array[int]
) -> Dictionary:
	var page_size: int = int(request.get("page_size", Utils.DEFAULT_PAGE_SIZE))
	var page: int = int(request.get("page", 0))
	var page_payload: Dictionary = Utils.slice_page(ids, page, page_size)
	page_payload["snapshot_key"] = snapshot_key
	page_payload["with"] = with_ids
	page_payload["without"] = without_ids
	return page_payload


func handle_refresh_entities_request(request: Dictionary) -> Dictionary:
	var world: ECSWorld = _require_world(request)
	if world == null:
		return _error_result("ECSWorld not found or no longer exists")
	var manager: ECSManager = world.get_ecs_manager()
	if manager == null:
		return _error_result("ECS manager is unavailable")
	var schema_context: Dictionary = _schema_context_for_world(world)
	if not bool(schema_context.get("ok", false)):
		return _error_result(str(schema_context.get("error", "Invalid ECS schema")))
	var with_ids: Array[int] = _read_filter_ids(request, "with")
	var without_ids: Array[int] = _read_filter_ids(request, "without")
	var filter_error: String = _validate_filter_against_schema(schema_context, with_ids, without_ids)
	if not filter_error.is_empty():
		return _error_result(filter_error)
	var builder: ECSQueryBuilder = ECSQueryBuilder.new()
	for component_id in with_ids:
		builder.with_component(component_id)
	for component_id in without_ids:
		builder.without_component(component_id)
	var query: ECSQuery = builder.build(manager)
	var sorted_ids: PackedInt64Array = Utils.stable_sort_entity_ids(query.get_entity_ids())
	var world_id: int = int(request.get("world_id", 0))
	var key: String = _snapshot_key(world_id, with_ids, without_ids)
	_query_snapshot = {
		"snapshot_key": key,
		"world_id": world_id,
		"ids": sorted_ids,
		"with_ids": with_ids,
		"without_ids": without_ids,
		"created_msec": Time.get_ticks_msec(),
	}
	return _ok_result(_build_page_payload(sorted_ids, request, key, with_ids, without_ids))


func handle_get_entities_page_request(request: Dictionary) -> Dictionary:
	var world_id: int = int(request.get("world_id", 0))
	var with_ids: Array[int] = _read_filter_ids(request, "with")
	var without_ids: Array[int] = _read_filter_ids(request, "without")
	var key: String = _snapshot_key(world_id, with_ids, without_ids)
	if _query_snapshot.is_empty():
		return _error_result("No entity snapshot exists; press Refresh first")
	var snapshot: Dictionary = _query_snapshot
	if str(snapshot.get("snapshot_key", "")) != key:
		return _error_result("Latest entity snapshot uses another world/filter; press Refresh first")
	if int(snapshot.get("world_id", 0)) != world_id:
		return _error_result("Latest entity snapshot belongs to another world")
	if _require_world(request) == null:
		return _error_result("ECSWorld not found or no longer exists")
	var ids: PackedInt64Array = snapshot["ids"]
	return _ok_result(_build_page_payload(ids, request, key, with_ids, without_ids))


func _handle_get_entity(request: Dictionary) -> Dictionary:
	var world: ECSWorld = _require_world(request)
	if world == null:
		return _error_result("ECSWorld not found or no longer exists")
	var manager: ECSManager = world.get_ecs_manager()
	if manager == null:
		return _error_result("ECS manager is unavailable")
	var schema_context: Dictionary = _schema_context_for_world(world)
	if not bool(schema_context.get("ok", false)):
		return _error_result(str(schema_context.get("error", "Invalid ECS schema")))
	var entity_id: int = int(request.get("entity_id", 0))
	if entity_id == 0:
		return _error_result("Invalid entity handle 0")
	return _ok_result(build_entity_snapshot(world, manager, entity_id))


## Public for unit-level verification and intentionally read-only.
func build_entity_snapshot(world: ECSWorld, manager: ECSManager, entity_id: int) -> Dictionary:
	var context: Dictionary = _schema_context_for_world(world)
	var names: Dictionary = context.get("names", {})
	var components_schema: Dictionary = context.get("components", {})
	var snapshot: Dictionary = {
		"entity_id": entity_id,
		"raw_handle": str(entity_id),
		"label": Utils.entity_label(entity_id),
		"index": ECSEntityHandle.index_of(entity_id),
		"generation": ECSEntityHandle.generation_of(entity_id),
		"alive": manager.is_alive(entity_id),
		"components": [],
		"tags": [],
		"archetype_component_ids": [],
		"composition": "",
	}
	if not bool(snapshot["alive"]):
		return snapshot
	var archetype: ECSArchetype = manager.get_entity_archetype(entity_id)
	if archetype == null:
		return snapshot
	var component_ids: PackedInt64Array = archetype.get_component_ids()
	var id_array: Array[int] = Utils.ids_to_array(component_ids)
	snapshot["archetype_component_ids"] = id_array
	var components_out: Array = []
	var tags_out: Array = []
	var composition_names: Array[String] = []
	for component_id in id_array:
		var is_tag: bool = manager.is_tag(component_id)
		var kind: String = "Tag" if is_tag else "Component"
		var display_name: String = Schema.display_name_for_id(names, component_id, kind)
		composition_names.append(display_name)
		var entry: Dictionary = {
			"id": component_id,
			"name": display_name,
			"kind": "tag" if is_tag else "component",
		}
		if is_tag:
			entry["text"] = "member"
			tags_out.append(entry)
			continue
		if components_schema.has(component_id):
			var storage_type: int = int(components_schema[component_id])
			entry["storage_type"] = storage_type
			entry["storage_type_name"] = Schema.component_type_name(storage_type)
		var component_array: ECSComponentBaseArray = manager.get_component_array(component_id)
		if component_array == null:
			entry["text"] = "<missing storage>"
			entry["error"] = "missing storage"
		elif component_array.has_method("get_component"):
			var value: Variant = component_array.call("get_component", entity_id)
			var summary: Dictionary = Utils.summarize_variant(value)
			for summary_key in summary.keys():
				if summary_key == "kind":
					entry["value_kind"] = summary[summary_key]
				else:
					entry[summary_key] = summary[summary_key]
		else:
			entry["text"] = "<storage does not expose get_component>"
			entry["error"] = "unsupported storage"
		components_out.append(entry)
	snapshot["components"] = components_out
	snapshot["tags"] = tags_out
	snapshot["composition"] = ", ".join(composition_names)
	return snapshot
