class_name PGDECSDebuggerRuntimeProbe
extends Node

## Runtime read-only probe for the PGDECS editor debugger.
## It is installed as the PGDECSDebuggerProbe autoload by the editor plugin.

const Utils = preload("res://addons/pgdecs_debugger/core/pgdecs_debugger_utils.gd")
const Schema = preload("res://addons/pgdecs_debugger/core/pgdecs_debugger_schema.gd")
const Protocol = preload("res://addons/pgdecs_debugger/core/pgdecs_debugger_protocol.gd")
const MutationSystem = preload(
	"res://addons/pgdecs_debugger/runtime/pgdecs_debugger_mutation_system.gd"
)
const DebugSystemRunner = preload(
	"res://addons/pgdecs_debugger/runtime/pgdecs_debug_system_runner.gd"
)
const Values = preload("res://addons/pgdecs_debugger/core/pgdecs_debugger_values.gd")

var _capture_registered: bool = false
## world instance id -> {system, group}; systems are attached lazily per world.
var _mutation_systems_by_world: Dictionary = {}
## request_id -> {world_id, entity_id}; completed asynchronously by mutation systems.
var _pending_mutation_requests: Dictionary = {}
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
		"apply_entity_mutation":
			result = handle_apply_entity_mutation_request(request)
		"create_entity":
			result = handle_create_entity_request(request)
		"destroy_entity":
			result = handle_destroy_entity_request(request)
		"list_archetypes":
			result = handle_list_archetypes_request(request)
		"list_systems":
			result = handle_list_systems_request(request)
		"set_system_enabled":
			result = handle_set_system_enabled_request(request)
		"set_system_tracing":
			result = handle_set_system_tracing_request(request)
		"read_system_metrics":
			result = handle_read_system_metrics_request(request)
		_:
			result = _error_result("Unknown pgdecs_debugger operation: %s" % op)
	if bool(result.get("async", false)):
		return true
	if bool(result.get("ok", false)):
		_send_response(request_id, op, true, result.get("payload", {}), "")
	else:
		_send_response(request_id, op, false, {}, str(result.get("error", "Unknown error")))
	return true


func _send_response(
	request_id: int, op: String, ok: bool, payload: Dictionary, error: String
) -> void:
	if not can_send_debugger_messages() or not EngineDebugger.is_active():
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
		"profiling_available": _debug_runner(world) != null,
	}


func _debug_runner(world: ECSWorld):
	if world == null:
		return null
	return world.get_system_runner() as DebugSystemRunner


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
	var manager: ECSManager = world.get_ecs_manager()
	for component_id_variant in component_ids:
		var component_id: int = int(component_id_variant)
		var storage_type: int = int(components[component_id_variant])
		var managed_node: bool = manager != null and manager.has_node_lifecycle(component_id)
		var node_reference: bool = Values.is_node_reference_storage_type(storage_type)
		components_out.append({
			"id": component_id,
			"name": Schema.display_name_for_id(names, component_id, "Component"),
			"kind": "component",
			"storage_type": storage_type,
			"storage_type_name": Schema.component_type_name(storage_type),
			"managed_node": managed_node,
			"node_reference": node_reference,
			"reference_editable": node_reference and not managed_node,
			"reference_read_only": Values.is_reference_storage_type(storage_type) and (
				not node_reference or managed_node
			),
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


## Accepts a mutation intent. Accepted batches intentionally produce no immediate response:
## the mutation system sends the real response after validation or deferred commit.
func handle_apply_entity_mutation_request(request: Dictionary) -> Dictionary:
	var world: ECSWorld = _require_world(request)
	if world == null:
		return _error_result("ECSWorld not found or no longer exists")
	var entity_id: int = int(request.get("entity_id", 0))
	if entity_id == 0:
		return _error_result("Invalid entity handle 0")
	var operations_variant: Variant = request.get("operations", null)
	if not (operations_variant is Array):
		return _error_result("apply_entity_mutation requires an operations Array")
	var operations: Array = operations_variant
	if operations.is_empty():
		return _error_result("Mutation batch must contain at least one operation")
	for index in range(operations.size()):
		if not (operations[index] is Dictionary):
			return _error_result("Mutation operation %d is not a Dictionary" % index)
	var schema_context: Dictionary = _schema_context_for_world(world)
	if not bool(schema_context.get("ok", false)):
		return _error_result(str(schema_context.get("error", "Invalid ECS schema")))
	var attachment: Dictionary = _ensure_mutation_system(world, schema_context)
	if not bool(attachment.get("ok", false)):
		return _error_result(str(attachment.get("error", "Mutation system is unavailable")))
	var mutation_system = attachment["system"]
	var submit_result: Dictionary = mutation_system.submit_batch({
		"request_id": int(request.get("request_id", 0)),
		"world_id": int(request.get("world_id", 0)),
		"entity_id": entity_id,
		"operations": operations,
		"allow_implicit_destroy": bool(request.get("allow_implicit_destroy", false)),
		"allow_reference_lifecycle_bypass": bool(request.get("allow_reference_lifecycle_bypass", false)),
	})
	if not bool(submit_result.get("ok", false)):
		return _error_result(str(submit_result.get("error", "Mutation batch was rejected")))
	var request_id: int = int(request.get("request_id", 0))
	_pending_mutation_requests[request_id] = {
		"world_id": int(request.get("world_id", 0)),
		"entity_id": entity_id,
	}
	return {"ok": true, "async": true, "payload": {}, "error": ""}


## Accepts one deferred create request. Composition and initial values travel in the
## same serializable request; the real id is intentionally absent from the response.
func handle_create_entity_request(request: Dictionary) -> Dictionary:
	var world: ECSWorld = _require_world(request)
	if world == null:
		return _error_result("ECSWorld not found or no longer exists")
	var components_variant: Variant = request.get("components", null)
	if not (components_variant is Array):
		return _error_result("create_entity requires a components Array")
	if (components_variant as Array).is_empty():
		return _error_result("create_entity requires at least one component/tag")
	var schema_context: Dictionary = _schema_context_for_world(world)
	if not bool(schema_context.get("ok", false)):
		return _error_result(str(schema_context.get("error", "Invalid ECS schema")))
	var attachment: Dictionary = _ensure_mutation_system(world, schema_context)
	if not bool(attachment.get("ok", false)):
		return _error_result(str(attachment.get("error", "Mutation system is unavailable")))
	var mutation_system = attachment["system"]
	var submit_result: Dictionary = mutation_system.submit_create_batch({
		"request_id": int(request.get("request_id", 0)),
		"world_id": int(request.get("world_id", 0)),
		"components": components_variant,
	})
	if not bool(submit_result.get("ok", false)):
		return _error_result(str(submit_result.get("error", "Create batch was rejected")))
	var request_id: int = int(request.get("request_id", 0))
	_pending_mutation_requests[request_id] = {
		"world_id": int(request.get("world_id", 0)),
		"op": "create_entity",
	}
	return {"ok": true, "async": true, "payload": {}, "error": ""}


## Accepts a separate explicit raw ECS destroy operation. Gameplay intent lifecycle is
## outside the debugger; managed Node hooks are core behavior and run automatically.
func handle_destroy_entity_request(request: Dictionary) -> Dictionary:
	var world: ECSWorld = _require_world(request)
	if world == null:
		return _error_result("ECSWorld not found or no longer exists")
	var entity_id: int = int(request.get("entity_id", 0))
	if entity_id == 0:
		return _error_result("Invalid entity handle 0")
	var schema_context: Dictionary = _schema_context_for_world(world)
	if not bool(schema_context.get("ok", false)):
		return _error_result(str(schema_context.get("error", "Invalid ECS schema")))
	var attachment: Dictionary = _ensure_mutation_system(world, schema_context)
	if not bool(attachment.get("ok", false)):
		return _error_result(str(attachment.get("error", "Mutation system is unavailable")))
	var mutation_system = attachment["system"]
	var submit_result: Dictionary = mutation_system.submit_destroy_batch({
		"request_id": int(request.get("request_id", 0)),
		"world_id": int(request.get("world_id", 0)),
		"entity_id": entity_id,
		"confirm_destroy": bool(request.get("confirm_destroy", false)),
		"confirmed": bool(request.get("confirmed", false)),
		"allow_destroy": bool(request.get("allow_destroy", false)),
	})
	if not bool(submit_result.get("ok", false)):
		return _error_result(str(submit_result.get("error", "Destroy batch was rejected")))
	var request_id: int = int(request.get("request_id", 0))
	_pending_mutation_requests[request_id] = {
		"world_id": int(request.get("world_id", 0)),
		"entity_id": entity_id,
		"op": "destroy_entity",
	}
	return {"ok": true, "async": true, "payload": {}, "error": ""}


func _ensure_mutation_system(world: ECSWorld, schema_context: Dictionary) -> Dictionary:
	var world_instance_id: int = world.get_instance_id()
	var runner: ECSSystemRunner = world.get_system_runner()
	if runner == null:
		return _error_result("ECS system runner is unavailable")
	if _mutation_systems_by_world.has(world_instance_id):
		var cached: Dictionary = _mutation_systems_by_world[world_instance_id]
		var cached_system = cached.get("system", null)
		var cached_group: StringName = cached.get("group", &"")
		if cached_system != null and runner.get_systems_in_group(cached_group).has(cached_system):
			return {"ok": true, "system": cached_system, "group": cached_group, "error": ""}
		_mutation_systems_by_world.erase(world_instance_id)

	var scheduler: ECSSystemScheduler = world.get_system_scheduler()
	if scheduler == null:
		return _error_result("ECS system scheduler is unavailable")
	var process_groups: Array[StringName] = scheduler.get_process_groups()
	var physics_groups: Array[StringName] = scheduler.get_physics_groups()
	var selected_group: StringName = &""
	if process_groups.has(ECSSystemRunGroups.FRAME) or physics_groups.has(ECSSystemRunGroups.FRAME):
		selected_group = ECSSystemRunGroups.FRAME
	elif not process_groups.is_empty():
		selected_group = process_groups[process_groups.size() - 1]
	elif not physics_groups.is_empty():
		selected_group = physics_groups[physics_groups.size() - 1]
	else:
		return _error_result(
			"No ticking PROCESS or PHYSICS system group is scheduled for mutation application"
		)

	var manager: ECSManager = world.get_ecs_manager()
	if manager == null:
		return _error_result("ECS manager is unavailable")
	var mutation_system = MutationSystem.new(manager)
	mutation_system.configure_schema(
		world_instance_id,
		schema_context.get("components", {}),
		schema_context.get("tags", []),
		selected_group,
		runner
	)
	mutation_system.batch_completed.connect(_on_mutation_batch_completed)
	mutation_system.system_intent_completed.connect(_on_system_intent_completed)
	runner.add_system(mutation_system, selected_group)
	_mutation_systems_by_world[world_instance_id] = {
		"system": mutation_system,
		"group": selected_group,
	}
	var exited_callback: Callable = _on_mutation_world_exiting.bind(world_instance_id)
	if not world.tree_exiting.is_connected(exited_callback):
		world.tree_exiting.connect(exited_callback)
	return {"ok": true, "system": mutation_system, "group": selected_group, "error": ""}


func _on_mutation_world_exiting(world_instance_id: int) -> void:
	_mutation_systems_by_world.erase(world_instance_id)


func _on_mutation_batch_completed(result: Dictionary) -> void:
	var request_id: int = int(result.get("request_id", 0))
	_pending_mutation_requests.erase(request_id)
	_send_response(
		request_id,
		str(result.get("op", "apply_entity_mutation")),
		bool(result.get("ok", false)),
		result.get("payload", {}),
		str(result.get("error", ""))
	)


func _on_system_intent_completed(result: Dictionary) -> void:
	var request_id: int = int(result.get("request_id", 0))
	_pending_mutation_requests.erase(request_id)
	_send_response(
		request_id,
		str(result.get("op", "set_system_enabled")),
		bool(result.get("ok", false)),
		result.get("payload", {}),
		str(result.get("error", ""))
	)


## Read-only archetype inventory. The filter fields intentionally represent exact
## archetype composition: WITH all archetype ids and WITHOUT every other registered id.
func handle_list_archetypes_request(request: Dictionary) -> Dictionary:
	var world: ECSWorld = _require_world(request)
	if world == null:
		return _error_result("ECSWorld not found or no longer exists")
	var manager: ECSManager = world.get_ecs_manager()
	if manager == null:
		return _error_result("ECS manager is unavailable")
	var schema_context: Dictionary = _schema_context_for_world(world)
	if not bool(schema_context.get("ok", false)):
		return _error_result(str(schema_context.get("error", "Invalid ECS schema")))
	var registered_ids: Array[int] = []
	for tag_id in schema_context.get("tags", []):
		registered_ids.append(int(tag_id))
	var components: Dictionary = schema_context.get("components", {})
	for component_id_variant in components.keys():
		registered_ids.append(int(component_id_variant))
	registered_ids.sort()
	var names: Dictionary = schema_context.get("names", {})
	var rows: Array = []
	for archetype: ECSArchetype in manager.get_archetypes():
		if archetype == null:
			continue
		var ids: Array[int] = Utils.ids_to_array(archetype.get_component_ids())
		ids.sort()
		var present_lookup: Dictionary[int, bool] = {}
		var composition_entries: Array = []
		var name_parts: Array[String] = []
		for component_id in ids:
			present_lookup[component_id] = true
			var is_tag: bool = manager.is_tag(component_id)
			var kind: String = "Tag" if is_tag else "Component"
			var display_name: String = Schema.display_name_for_id(names, component_id, kind)
			name_parts.append(display_name)
			composition_entries.append({
				"id": component_id,
				"name": display_name,
				"kind": "tag" if is_tag else "component",
			})
		var without_ids: Array[int] = []
		for registered_id in registered_ids:
			if not present_lookup.has(registered_id):
				without_ids.append(registered_id)
		var id_strings: Array[String] = []
		for component_id in ids:
			id_strings.append(str(component_id))
		rows.append({
			"key": ",".join(id_strings),
			"component_ids": ids,
			"composition": composition_entries,
			"composition_text": ", ".join(name_parts),
			"live_count": archetype.get_live_count(),
			"chunk_count": archetype.get_dense_chunk_indices().size(),
			"filter_with": ids.duplicate(),
			"filter_without": without_ids,
		})
	rows.sort_custom(func(a: Variant, b: Variant) -> bool:
		return str((a as Dictionary).get("key", "")) < str((b as Dictionary).get("key", ""))
	)
	return _ok_result({"world": _world_info(world), "archetypes": rows})


## Read-only systems inventory grouped by runner order. Debugger mutation systems are
## deliberately hidden because they are tooling implementation details, not gameplay systems.
func handle_list_systems_request(request: Dictionary) -> Dictionary:
	var world: ECSWorld = _require_world(request)
	if world == null:
		return _error_result("ECSWorld not found or no longer exists")
	var runner: ECSSystemRunner = world.get_system_runner()
	var scheduler: ECSSystemScheduler = world.get_system_scheduler()
	if runner == null or scheduler == null:
		return _error_result("ECS system runner or scheduler is unavailable")
	var groups_out: Array = []
	var flat_systems: Array = []
	var debug_runner = runner as DebugSystemRunner
	for group: StringName in runner.get_groups():
		var schedule_state: String = _schedule_state_for_group(scheduler, group)
		var system_rows: Array = []
		for system: ECSSystemBase in runner.get_systems_in_group(group):
			if system.get_script() == MutationSystem:
				continue
			var tracing_enabled: Variant = null
			if debug_runner != null:
				tracing_enabled = debug_runner.is_system_tracing_enabled(system)
			var info: Dictionary = build_system_info(system, group, schedule_state, tracing_enabled)
			system_rows.append(info)
			flat_systems.append(info)
		groups_out.append({
			"group": str(group),
			"schedule_state": schedule_state,
			"manual_only": schedule_state == "manual",
			"systems": system_rows,
		})
	return _ok_result({
		"world": _world_info(world),
		"profiling_available": debug_runner != null,
		"groups": groups_out,
		"systems": flat_systems,
	})


func _schedule_state_for_group(scheduler: ECSSystemScheduler, group: StringName) -> String:
	if scheduler.get_manual_groups().has(group):
		return "manual"
	if scheduler.get_physics_groups().has(group):
		return "physics"
	if scheduler.get_process_groups().has(group):
		return "process"
	return "unscheduled"


func build_system_info(
	system: ECSSystemBase,
	group: StringName,
	schedule_state: String,
	tracing_enabled: Variant = null
) -> Dictionary:
	var query_with: Array[int] = []
	var query_without: Array[int] = []
	var query_available: bool = false
	var chunk_system: ECSSystemChunkBase = system as ECSSystemChunkBase
	if chunk_system != null:
		var query: ECSQuery = chunk_system.get_query()
		if query != null:
			query_available = true
			query_with = Utils.ids_to_array(query.get_component_ids())
			query_without = Utils.ids_to_array(query.get_without_component_ids())
	var script: Script = system.get_script() as Script
	var display_name: String = "ECSSystem"
	var script_path: String = ""
	var global_name: String = ""
	if script != null:
		script_path = script.resource_path
		global_name = script.get_global_name()
		if not global_name.is_empty():
			display_name = global_name
		elif not script_path.is_empty():
			display_name = script_path.get_file().get_basename()
	var info: Dictionary = {
		"system_instance_id": system.get_instance_id(),
		"name": display_name,
		"script_path": script_path,
		"group": str(group),
		"schedule_state": schedule_state,
		"manual_only": schedule_state == "manual",
		"enabled": system.enabled,
		"chunk_system": chunk_system != null,
		"use_worker_pool": chunk_system.use_worker_pool if chunk_system != null else false,
		"query_available": query_available,
		"query_with": query_with,
		"query_without": query_without,
	}
	if tracing_enabled != null:
		info["tracing_enabled"] = bool(tracing_enabled)
	return info


func _find_visible_system(world: ECSWorld, system_instance_id: int) -> ECSSystemBase:
	var runner: ECSSystemRunner = world.get_system_runner()
	if runner == null:
		return null
	for group: StringName in runner.get_groups():
		for system: ECSSystemBase in runner.get_systems_in_group(group):
			if system.get_script() == MutationSystem:
				continue
			if system.get_instance_id() == system_instance_id:
				return system
	return null


func handle_set_system_enabled_request(request: Dictionary) -> Dictionary:
	return _handle_system_intent_request(request, false)


func handle_set_system_tracing_request(request: Dictionary) -> Dictionary:
	return _handle_system_intent_request(request, true)


func _handle_system_intent_request(request: Dictionary, tracing_mode: bool) -> Dictionary:
	var world: ECSWorld = _require_world(request)
	if world == null:
		return _error_result("ECSWorld not found or no longer exists")
	if tracing_mode and _debug_runner(world) == null:
		return _error_result("System tracing requires a world created as PGDECSDebugWorld")
	var system_instance_id: int = int(request.get("system_instance_id", 0))
	var system: ECSSystemBase = _find_visible_system(world, system_instance_id)
	if system == null:
		return _error_result("System not found or is hidden debugger infrastructure")
	var schema_context: Dictionary = _schema_context_for_world(world)
	if not bool(schema_context.get("ok", false)):
		return _error_result(str(schema_context.get("error", "Invalid ECS schema")))
	var attachment: Dictionary = _ensure_mutation_system(world, schema_context)
	if not bool(attachment.get("ok", false)):
		return _error_result(str(attachment.get("error", "Mutation system is unavailable")))
	var response_op: String = "set_system_tracing" if tracing_mode else "set_system_enabled"
	var enabled_value: Variant = null
	var tracing_value: Variant = null
	if tracing_mode:
		tracing_value = bool(request.get("tracing_enabled", false))
	else:
		enabled_value = bool(request.get("enabled", true))
	var mutation_system = attachment["system"]
	var submit_result: Dictionary = mutation_system.submit_system_intent(
		system,
		int(request.get("request_id", 0)),
		enabled_value,
		tracing_value,
		response_op
	)
	if not bool(submit_result.get("ok", false)):
		return _error_result(str(submit_result.get("error", "System intent was rejected")))
	_pending_mutation_requests[int(request.get("request_id", 0))] = {
		"world_id": int(request.get("world_id", 0)),
		"system_instance_id": system_instance_id,
		"op": response_op,
	}
	return {"ok": true, "async": true, "payload": {}, "error": ""}


## Reset-on-read metrics endpoint for PGDECSDebugWorld only. It intentionally assumes
## a single debugger consumer: every read resets counters for systems in the response.
func handle_read_system_metrics_request(request: Dictionary) -> Dictionary:
	var world: ECSWorld = _require_world(request)
	if world == null:
		return _error_result("ECSWorld not found or no longer exists")
	var runner: ECSSystemRunner = world.get_system_runner()
	var scheduler: ECSSystemScheduler = world.get_system_scheduler()
	if runner == null or scheduler == null:
		return _error_result("ECS system runner or scheduler is unavailable")
	var debug_runner = runner as DebugSystemRunner
	if debug_runner == null:
		return _error_result("System metrics require a world created as PGDECSDebugWorld")
	var wanted_system_id: int = int(request.get("system_instance_id", 0))
	if wanted_system_id != 0 and _find_visible_system(world, wanted_system_id) == null:
		return _error_result("System not found or is hidden debugger infrastructure")
	var snapshots: Dictionary = {}
	for snapshot_variant in debug_runner.consume_metrics_snapshot(wanted_system_id):
		var snapshot: Dictionary = snapshot_variant
		snapshots[int(snapshot.get("system_instance_id", 0))] = snapshot
	var rows: Array = []
	for group: StringName in runner.get_groups():
		var schedule_state: String = _schedule_state_for_group(scheduler, group)
		for system: ECSSystemBase in runner.get_systems_in_group(group):
			if system.get_script() == MutationSystem:
				continue
			var system_id: int = system.get_instance_id()
			if wanted_system_id != 0 and system_id != wanted_system_id:
				continue
			if not snapshots.has(system_id):
				continue
			var metrics: Dictionary = (snapshots[system_id] as Dictionary).duplicate(true)
			var info: Dictionary = build_system_info(
				system,
				group,
				schedule_state,
				debug_runner.is_system_tracing_enabled(system)
			)
			for key in info.keys():
				metrics[key] = info[key]
			rows.append(metrics)
	return _ok_result({
		"world": _world_info(world),
		"profiling_available": true,
		"systems": rows,
		"reset_on_read": true,
		"single_consumer": true,
		"matched_entities_semantics": "current query match count, not processed count",
	})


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
			var managed_node: bool = manager.has_node_lifecycle(component_id)
			var node_reference: bool = Values.is_node_reference_storage_type(storage_type)
			entry["storage_type"] = storage_type
			entry["storage_type_name"] = Schema.component_type_name(storage_type)
			entry["managed_node"] = managed_node
			entry["node_reference"] = node_reference
			entry["reference_editable"] = node_reference and not managed_node
			entry["reference_read_only"] = Values.is_reference_storage_type(storage_type) and (
				not node_reference or managed_node
			)
		var component_array: ECSComponentBaseArray = manager.get_component_array(component_id)
		if component_array == null:
			entry["text"] = "<missing storage>"
			entry["error"] = "missing storage"
		elif component_array.has_method("get_component"):
			var value: Variant = component_array.call("get_component", entity_id)
			if (
				entry.has("storage_type")
				and Values.is_editable_storage_type(int(entry["storage_type"]))
				and not Values.is_reference_storage_type(int(entry["storage_type"]))
			):
				entry["value"] = value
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
