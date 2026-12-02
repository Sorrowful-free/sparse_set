class_name PGDECSDebuggerMutationSystem
extends ECSSystemBase

## Debugger-owned deferred mutation system for one ECSWorld.
## New batches are validated and enqueued in process_system. Batches enqueued on the
## previous tick are completed only on a later tick, after ECSSystemRunner flushed the buffer.

signal batch_completed(result: Dictionary)
signal system_intent_completed(result: Dictionary)

const Values = preload("res://addons/pgdecs_debugger/core/pgdecs_debugger_values.gd")
const DebugSystemRunner = preload(
	"res://addons/pgdecs_debugger/runtime/pgdecs_debug_system_runner.gd"
)

const FINAL_REMOVAL_WARNING: String = (
	"Batch removes the final component/tag; applying it implicitly destroys the entity"
)
const UNMANAGED_REFERENCE_DESTROY_WARNING: String = (
	"Destroying the entity only clears unmanaged reference component(s); "
	+ "gameplay ownership/release is not executed"
)

var world_id: int = 0
var run_group_name: StringName = &""

var _component_types: Dictionary[int, int] = {}
var _tag_ids: Dictionary[int, bool] = {}
var _managed_component_ids: Dictionary[int, bool] = {}
var _new_batches: Array[Dictionary] = []
var _enqueued_batches: Array[Dictionary] = []
var _active_entity_keys: Dictionary[String, bool] = {}
var _system_intents: Array[Dictionary] = []
var _active_system_intent_keys: Dictionary[String, bool] = {}
## Weak because the runner owns this system; a strong back-reference would create a cycle.
var _system_runner_ref: WeakRef = null


func configure_schema(
	new_world_id: int,
	components: Dictionary,
	tags: Array,
	group: StringName,
	runner: ECSSystemRunner = null
) -> void:
	world_id = new_world_id
	run_group_name = group
	run_group = group
	command_buffer_flush_mode = CommandBufferFlushMode.PER_SYSTEM
	_system_runner_ref = weakref(runner) if runner != null else null
	_component_types.clear()
	_managed_component_ids.clear()
	var manager: ECSManager = get_ecs_manager()
	for component_id_variant in components.keys():
		var component_id: int = int(component_id_variant)
		_component_types[component_id] = int(components[component_id_variant])
		if manager != null and manager.has_node_lifecycle(component_id):
			_managed_component_ids[component_id] = true
	_tag_ids.clear()
	for tag_id_variant in tags:
		_tag_ids[int(tag_id_variant)] = true


func has_pending_batch(entity_id: int) -> bool:
	return _active_entity_keys.has(_entity_key(entity_id))


func pending_batch_count() -> int:
	return _new_batches.size() + _enqueued_batches.size()


## Accepts an already normalized entity mutation batch. Structural validation is
## deferred until execution time in process_system.
func submit_batch(batch: Dictionary) -> Dictionary:
	var entity_id: int = int(batch.get("entity_id", 0))
	if entity_id == 0:
		return _error_result("Invalid entity handle 0")
	if not (batch.get("operations", null) is Array):
		return _error_result("Mutation operations must be an Array")
	if (batch["operations"] as Array).is_empty():
		return _error_result("Mutation batch must contain at least one operation")
	var stored_batch: Dictionary = batch.duplicate(true)
	stored_batch["batch_kind"] = "entity_mutation"
	stored_batch["response_op"] = "apply_entity_mutation"
	return _store_entity_batch(stored_batch, _entity_key(entity_id))


## Accepts one deferred create request. The real entity id is deliberately not reported:
## users refresh/filter the world after the asynchronous commit.
func submit_create_batch(batch: Dictionary) -> Dictionary:
	if not (batch.get("components", null) is Array):
		return _error_result("create_entity requires a components Array")
	var stored_batch: Dictionary = batch.duplicate(true)
	stored_batch["batch_kind"] = "create_entity"
	stored_batch["response_op"] = "create_entity"
	return _store_entity_batch(stored_batch, _create_key())


## Accepts one deferred raw ECS destroy request. Runtime validation still requires
## explicit confirmation because editor confirmation is part of the mutation contract.
func submit_destroy_batch(batch: Dictionary) -> Dictionary:
	var entity_id: int = int(batch.get("entity_id", 0))
	if entity_id == 0:
		return _error_result("Invalid entity handle 0")
	var stored_batch: Dictionary = batch.duplicate(true)
	stored_batch["batch_kind"] = "destroy_entity"
	stored_batch["response_op"] = "destroy_entity"
	return _store_entity_batch(stored_batch, _entity_key(entity_id))


func _store_entity_batch(stored_batch: Dictionary, key: String) -> Dictionary:
	if _active_entity_keys.has(key):
		return _error_result("Another mutation batch is already pending for %s" % key)
	stored_batch["world_id"] = world_id
	_new_batches.append(stored_batch)
	_active_entity_keys[key] = true
	return {"ok": true, "error": ""}


## Queues a debugger-controlled system intent. The write itself is applied only when
## this system runs at the end of its selected ticking group, never in the editor message tick.
func submit_system_intent(
	system: ECSSystemBase,
	request_id: int,
	enabled_value: Variant = null,
	tracing_enabled_value: Variant = null,
	response_op: String = "set_system_enabled"
) -> Dictionary:
	if system == null:
		return _error_result("System is unavailable")
	if system == self:
		return _error_result("The debugger mutation system cannot be controlled through itself")
	var key: String = str(system.get_instance_id())
	if _active_system_intent_keys.has(key):
		return _error_result("Another system intent is already pending for system %s" % key)
	_active_system_intent_keys[key] = true
	_system_intents.append({
		"system": system,
		"system_instance_id": system.get_instance_id(),
		"request_id": request_id,
		"enabled": enabled_value,
		"tracing_enabled": tracing_enabled_value,
		"response_op": response_op,
	})
	return {"ok": true, "error": ""}


func process_system(_delta: float) -> void:
	_complete_previously_enqueued_batches()
	_apply_system_intents()
	_validate_and_enqueue_new_batches()


func _apply_system_intents() -> void:
	if _system_intents.is_empty():
		return
	var drained: Array[Dictionary] = _system_intents.duplicate(true)
	_system_intents.clear()
	for intent in drained:
		var system: ECSSystemBase = intent.get("system", null)
		var key: String = str(intent.get("system_instance_id", 0))
		_active_system_intent_keys.erase(key)
		if system == null:
			_emit_system_intent_result(intent, false, "System is unavailable", {})
			continue
		var runner: ECSSystemRunner = _get_system_runner()
		if runner != null and not runner.get_systems().has(system):
			_emit_system_intent_result(intent, false, "System is no longer registered in the runner", {})
			continue
		var tracing_variant: Variant = intent.get("tracing_enabled", null)
		var debug_runner = runner as DebugSystemRunner
		if tracing_variant != null and debug_runner == null:
			_emit_system_intent_result(
				intent,
				false,
				"System tracing requires PGDECSDebugWorld/PGDECSDebugSystemRunner",
				{}
			)
			continue
		var enabled_variant: Variant = intent.get("enabled", null)
		if enabled_variant != null:
			system.enabled = bool(enabled_variant)
		var payload: Dictionary = {
			"system_instance_id": int(intent.get("system_instance_id", 0)),
			"enabled": system.enabled,
			"deferred": true,
		}
		if tracing_variant != null:
			debug_runner.set_system_tracing_enabled(system, bool(tracing_variant))
			payload["tracing_enabled"] = debug_runner.is_system_tracing_enabled(system)
		_emit_system_intent_result(intent, true, "", payload)


func _get_system_runner() -> ECSSystemRunner:
	if _system_runner_ref == null:
		return null
	return _system_runner_ref.get_ref() as ECSSystemRunner


func _emit_system_intent_result(
	intent: Dictionary, ok: bool, error: String, payload: Dictionary
) -> void:
	system_intent_completed.emit({
		"request_id": int(intent.get("request_id", 0)),
		"world_id": world_id,
		"op": str(intent.get("response_op", "set_system_enabled")),
		"ok": ok,
		"payload": payload,
		"error": error,
	})


func _complete_previously_enqueued_batches() -> void:
	if _enqueued_batches.is_empty():
		return
	if get_command_buffer().has_pending_commands():
		## The runner has not flushed yet (for example process_system was invoked manually).
		## Keep the batch pending instead of falsely reporting a commit.
		return
	var completed: Array[Dictionary] = _enqueued_batches.duplicate(true)
	_enqueued_batches.clear()
	for batch in completed:
		_active_entity_keys.erase(_batch_key(batch))
		_emit_batch_result(batch, true, "", {
			"status": "committed",
			"committed": true,
			"batch_kind": str(batch.get("batch_kind", "entity_mutation")),
			"entity_id": int(batch.get("entity_id", 0)),
			"world_id": world_id,
			"warnings": (batch.get("warnings", []) as Array).duplicate(),
			"semantics": (
				"Commands were accepted by the command buffer and handed to the runner flush; " +
				"there is no rollback guarantee"
			),
		})


func _validate_and_enqueue_new_batches() -> void:
	if _new_batches.is_empty():
		return
	var drained: Array[Dictionary] = _new_batches.duplicate(true)
	_new_batches.clear()
	for batch in drained:
		var validation: Dictionary = _validate_batch(batch)
		if not bool(validation.get("ok", false)):
			_active_entity_keys.erase(_batch_key(batch))
			_emit_batch_result(batch, false, str(validation.get("error", "Invalid mutation")), {
				"status": "rejected",
				"committed": false,
				"batch_kind": str(batch.get("batch_kind", "entity_mutation")),
				"entity_id": int(batch.get("entity_id", 0)),
				"world_id": world_id,
				"warnings": validation.get("warnings", []),
			})
			continue
		batch["warnings"] = validation.get("warnings", [])
		_enqueue_batch(batch)
		_enqueued_batches.append(batch)


func _validate_batch(batch: Dictionary) -> Dictionary:
	match str(batch.get("batch_kind", "entity_mutation")):
		"create_entity":
			return _validate_create_batch(batch)
		"destroy_entity":
			return _validate_destroy_batch(batch)
		_:
			return _validate_entity_batch(batch)


func _validate_entity_batch(batch: Dictionary) -> Dictionary:
	var manager: ECSManager = get_ecs_manager()
	var entity_id: int = int(batch.get("entity_id", 0))
	if manager == null:
		return _validation_error("ECS manager is unavailable")
	if entity_id == 0 or not manager.is_alive(entity_id):
		return _validation_error("Entity is dead or does not exist: %d" % entity_id)
	var operations_variant: Variant = batch.get("operations", null)
	if not (operations_variant is Array):
		return _validation_error("Mutation operations must be an Array")
	var operations: Array = operations_variant
	if operations.is_empty():
		return _validation_error("Mutation batch must contain at least one operation")

	var initially_present: Dictionary[int, bool] = {}
	var archetype: ECSArchetype = manager.get_entity_archetype(entity_id)
	if archetype != null:
		for component_id in archetype.get_component_ids():
			initially_present[int(component_id)] = true
	var operation_state: Dictionary[int, Dictionary] = {}
	for index in range(operations.size()):
		var operation_variant: Variant = operations[index]
		if not (operation_variant is Dictionary):
			return _validation_error("Operation %d is not a Dictionary" % index)
		var operation: Dictionary = operation_variant
		var action: String = str(operation.get("op", ""))
		var component_id: int = int(operation.get("component_id", 0))
		if not _is_registered_id(component_id):
			return _validation_error("Unregistered component/tag id: %d" % component_id)
		if not operation_state.has(component_id):
			operation_state[component_id] = {
				"add": false,
				"remove": false,
				"set": false,
				"set_operation": {},
			}
		var state: Dictionary = operation_state[component_id]
		match action:
			"add":
				if bool(state.get("add", false)) or bool(state.get("remove", false)):
					return _validation_error(
						"Conflicting add/remove operations for component/tag %d" % component_id
					)
				state["add"] = true
			"remove":
				if bool(state.get("add", false)) or bool(state.get("remove", false)):
					return _validation_error(
						"Conflicting add/remove operations for component/tag %d" % component_id
					)
				state["remove"] = true
			"set":
				if _tag_ids.has(component_id):
					return _validation_error(
						"Tags cannot have set-value operations: %d" % component_id
					)
				if bool(state.get("set", false)):
					return _validation_error(
						"At most one set operation per component is allowed: %d" % component_id
					)
				state["set"] = true
				state["set_operation"] = operation
			_:
				return _validation_error("Unknown mutation operation '%s'" % action)

	## Validate in canonical execution order, not editor staging order: adds, then sets,
	## then removes. This makes [set, add] valid when the add is in the same batch.
	for component_id in operation_state.keys():
		var state: Dictionary = operation_state[component_id]
		if bool(state.get("add", false)) and bool(initially_present.get(component_id, false)):
			return _validation_error("Cannot add existing component/tag %d" % component_id)
	for component_id in operation_state.keys():
		var state: Dictionary = operation_state[component_id]
		if not bool(state.get("set", false)):
			continue
		if bool(state.get("remove", false)):
			return _validation_error("Cannot set removed component %d" % component_id)
		if not bool(initially_present.get(component_id, false)) and not bool(state.get("add", false)):
			return _validation_error(
				"Cannot set missing component/tag %d unless it is added in the same batch" % component_id
			)
		var set_operation: Dictionary = state.get("set_operation", {})
		var value_validation: Dictionary = _validate_component_value(
			component_id,
			set_operation,
			bool(state.get("add", false))
		)
		if not bool(value_validation.get("ok", false)):
			return _validation_error(
				"Invalid set value for component %d: %s" % [
					component_id, str(value_validation.get("error", "type mismatch"))
				]
			)
	for component_id in operation_state.keys():
		var state: Dictionary = operation_state[component_id]
		if not bool(state.get("remove", false)):
			continue
		if not bool(initially_present.get(component_id, false)):
			return _validation_error("Cannot remove missing component/tag %d" % component_id)
		var storage_type: int = int(_component_types.get(component_id, -1))
		var is_unmanaged_reference: bool = (
			Values.is_reference_storage_type(storage_type)
			and not _managed_component_ids.has(component_id)
		)
		if is_unmanaged_reference:
			if not bool(batch.get("allow_reference_lifecycle_bypass", false)):
				return _validation_error(
					(
						"Removing unmanaged reference component %d requires explicit "
						+ "allow_reference_lifecycle_bypass=true"
					) % component_id
				)

	var final_present: Dictionary[int, bool] = initially_present.duplicate()
	for component_id in operation_state.keys():
		var state: Dictionary = operation_state[component_id]
		if bool(state.get("add", false)):
			final_present[component_id] = true
		if bool(state.get("remove", false)):
			final_present[component_id] = false
	var warnings: Array = []
	var final_count: int = 0
	for is_present_variant in final_present.values():
		if bool(is_present_variant):
			final_count += 1
	if final_count == 0:
		if not bool(batch.get("allow_implicit_destroy", false)):
			return _validation_error(
				"Batch would implicitly destroy the entity; explicit allow_implicit_destroy=true is required"
			)
		warnings.append(FINAL_REMOVAL_WARNING)
	return {"ok": true, "error": "", "warnings": warnings}


func _validate_create_batch(batch: Dictionary) -> Dictionary:
	var normalized: Array = _normalize_create_entries(batch.get("components", []))
	if normalized.is_empty():
		return _validation_error("create_entity requires at least one component/tag")
	var seen: Dictionary[int, bool] = {}
	for index in range(normalized.size()):
		var entry: Dictionary = normalized[index]
		var component_id: int = int(entry.get("component_id", 0))
		if not _is_registered_id(component_id):
			return _validation_error("Unregistered component/tag id: %d" % component_id)
		if seen.has(component_id):
			return _validation_error("Duplicate component/tag id in create request: %d" % component_id)
		seen[component_id] = true
		var has_value: bool = bool(entry.get("has_value", false))
		if _tag_ids.has(component_id) and has_value:
			return _validation_error("Tags cannot have initial values: %d" % component_id)
		if has_value:
			var value_validation: Dictionary = _validate_component_value(component_id, entry, true)
			if not bool(value_validation.get("ok", false)):
				return _validation_error(
					"Invalid initial value for component %d: %s" % [
						component_id, str(value_validation.get("error", "type mismatch"))
					]
				)

	var create_ids: Array[int] = []
	for entry_variant in normalized:
		var entry: Dictionary = entry_variant
		var component_id: int = int(entry.get("component_id", 0))
		var has_value: bool = bool(entry.get("has_value", false))
		if not (_managed_component_ids.has(component_id) and has_value):
			create_ids.append(component_id)
	if create_ids.is_empty():
		return _validation_error(
			"Create composition cannot safely consist only of managed Node components "
			+ "with explicit initial values; " +
			"the core create API cannot pass initial values atomically"
		)
	batch["normalized_components"] = normalized
	batch["create_component_ids"] = create_ids
	return {"ok": true, "error": "", "warnings": []}


func _normalize_create_entries(raw_entries: Array) -> Array:
	var result: Array = []
	for entry_variant in raw_entries:
		if entry_variant is int:
			result.append({"component_id": int(entry_variant), "has_value": false})
			continue
		if not (entry_variant is Dictionary):
			return []
		var source: Dictionary = entry_variant
		var entry: Dictionary = source.duplicate(true)
		if not entry.has("component_id") and entry.has("id"):
			entry["component_id"] = int(entry.get("id", 0))
		entry["has_value"] = bool(entry.get("has_value", entry.has("value") or entry.has("node_path")))
		result.append(entry)
	return result


func _validate_destroy_batch(batch: Dictionary) -> Dictionary:
	var manager: ECSManager = get_ecs_manager()
	var entity_id: int = int(batch.get("entity_id", 0))
	if manager == null:
		return _validation_error("ECS manager is unavailable")
	if entity_id == 0 or not manager.is_alive(entity_id):
		return _validation_error("Entity is dead or does not exist: %d" % entity_id)
	var confirmed: bool = (
		bool(batch.get("confirm_destroy", false))
		or bool(batch.get("confirmed", false))
		or bool(batch.get("allow_destroy", false))
	)
	if not confirmed:
		return _validation_error("Destroy entity requires explicit confirmation")
	var archetype: ECSArchetype = manager.get_entity_archetype(entity_id)
	var unmanaged_reference_ids: Array[int] = []
	var managed_reference_count: int = 0
	if archetype != null:
		for component_id_variant in archetype.get_component_ids():
			var component_id: int = int(component_id_variant)
			var storage_type: int = int(_component_types.get(component_id, -1))
			if not Values.is_reference_storage_type(storage_type):
				continue
			if _managed_component_ids.has(component_id):
				managed_reference_count += 1
			else:
				unmanaged_reference_ids.append(component_id)
	var warnings: Array = []
	if not unmanaged_reference_ids.is_empty():
		warnings.append(
			"%s: %s" % [UNMANAGED_REFERENCE_DESTROY_WARNING, str(unmanaged_reference_ids)]
		)
	batch["managed_reference_count"] = managed_reference_count
	batch["unmanaged_reference_count"] = unmanaged_reference_ids.size()
	return {"ok": true, "error": "", "warnings": warnings}


func _validate_component_value(
	component_id: int, value_owner: Dictionary, allow_managed_initial: bool = false
) -> Dictionary:
	var storage_type: int = int(_component_types.get(component_id, -1))
	if Values.is_node_reference_storage_type(storage_type):
		if _managed_component_ids.has(component_id) and not allow_managed_initial:
			return _error_result(
				"managed Node components cannot be directly repointed; use intentional remove+add replacement"
			)
		var raw_path: Variant = value_owner.get("node_path", value_owner.get("value", null))
		var path_text: String = ""
		if raw_path is NodePath or raw_path is String:
			path_text = str(raw_path)
		else:
			return _error_result("Node reference edits require a text NodePath")
		var parsed_path: Dictionary = Values.parse_node_path_text(path_text)
		if not bool(parsed_path.get("ok", false)):
			return parsed_path
		var resolved: Node = _resolve_node_path(parsed_path.get("value"))
		if resolved == null:
			return _error_result("NodePath does not resolve to a live Node: %s" % path_text)
		if not Values.node_matches_storage_type(storage_type, resolved):
			return _error_result(
				"Resolved Node type %s does not match storage type %s" % [
					resolved.get_class(), str(storage_type)
				]
			)
		value_owner["_resolved_node"] = resolved
		return {"ok": true, "error": ""}
	if Values.is_reference_storage_type(storage_type):
		return _error_result("Resource/Object/RefCounted storage is read-only")
	return Values.validate_value(storage_type, value_owner.get("value", null))


func _resolve_node_path(path: NodePath) -> Node:
	var manager: ECSManager = get_ecs_manager()
	if manager == null:
		return null
	var world_node: Node = manager.get_world() as Node
	if world_node == null or not world_node.is_inside_tree():
		return null
	var path_text: String = str(path)
	if path_text.begins_with("/"):
		var tree: SceneTree = world_node.get_tree()
		if tree == null or tree.root == null:
			return null
		return tree.root.get_node_or_null(path)
	return world_node.get_node_or_null(path)


func _enqueue_batch(batch: Dictionary) -> void:
	match str(batch.get("batch_kind", "entity_mutation")):
		"create_entity":
			_enqueue_create_batch(batch)
		"destroy_entity":
			get_command_buffer().destroy_entity(int(batch.get("entity_id", 0)))
		_:
			_enqueue_operations(int(batch.get("entity_id", 0)), batch.get("operations", []))


func _enqueue_create_batch(batch: Dictionary) -> void:
	var buffer: ECSCommandBuffer = get_command_buffer()
	var create_ids: Array[int] = []
	for id_variant in batch.get("create_component_ids", []):
		create_ids.append(int(id_variant))
	var temp_id: int = buffer.create_entity(create_ids)
	## Apply initial values in composition order after the create command. Managed Node
	## initial values use add_component atomically; unmanaged values use set_component
	## because the core create API has no initial-value map.
	for entry_variant in batch.get("normalized_components", []):
		var entry: Dictionary = entry_variant
		var component_id: int = int(entry.get("component_id", 0))
		if not bool(entry.get("has_value", false)) or _tag_ids.has(component_id):
			continue
		if _managed_component_ids.has(component_id):
			buffer.add_component(temp_id, component_id, _command_value_for_entry(entry))
		else:
			buffer.set_component(temp_id, component_id, _command_value_for_entry(entry))


func _enqueue_operations(entity_id: int, operations: Array) -> void:
	var buffer: ECSCommandBuffer = get_command_buffer()
	var set_operations: Dictionary[int, Dictionary] = {}
	for operation_variant in operations:
		var operation: Dictionary = operation_variant
		if str(operation.get("op", "")) == "set":
			set_operations[int(operation.get("component_id", 0))] = operation
	## Adds must precede removes: removing the last current id would otherwise destroy
	## the entity before a later add in the same batch could run. When an add has a paired
	## set, the value is passed as the atomic initial value so managed lifecycle on_create
	## observes it instead of seeing a default and then a silent replacement.
	var ids_added_with_initial_value: Dictionary[int, bool] = {}
	for operation_variant in operations:
		var add_operation: Dictionary = operation_variant
		if str(add_operation.get("op", "")) != "add":
			continue
		var component_id: int = int(add_operation.get("component_id", 0))
		if set_operations.has(component_id):
			buffer.add_component(
				entity_id,
				component_id,
				_command_value_for_entry(set_operations[component_id])
			)
			ids_added_with_initial_value[component_id] = true
		else:
			buffer.add_component(entity_id, component_id)
	for operation_variant in operations:
		var set_operation: Dictionary = operation_variant
		if str(set_operation.get("op", "")) != "set":
			continue
		var component_id: int = int(set_operation.get("component_id", 0))
		if ids_added_with_initial_value.has(component_id):
			continue
		buffer.set_component(
			entity_id,
			component_id,
			_command_value_for_entry(set_operation)
		)
	for operation_variant in operations:
		var remove_operation: Dictionary = operation_variant
		if str(remove_operation.get("op", "")) == "remove":
			buffer.remove_component(entity_id, int(remove_operation.get("component_id", 0)))


func _command_value_for_entry(entry: Dictionary) -> Variant:
	if entry.has("_resolved_node"):
		return entry["_resolved_node"]
	return entry.get("value", null)


func _emit_batch_result(
	batch: Dictionary, ok: bool, error: String, payload: Dictionary
) -> void:
	for key in ["managed_reference_count", "unmanaged_reference_count"]:
		if batch.has(key):
			payload[key] = batch[key]
	batch_completed.emit({
		"request_id": int(batch.get("request_id", 0)),
		"world_id": world_id,
		"entity_id": int(batch.get("entity_id", 0)),
		"op": str(batch.get("response_op", "apply_entity_mutation")),
		"ok": ok,
		"payload": payload,
		"error": error,
	})


func _is_registered_id(component_id: int) -> bool:
	return _component_types.has(component_id) or _tag_ids.has(component_id)


func _batch_key(batch: Dictionary) -> String:
	if str(batch.get("batch_kind", "")) == "create_entity":
		return _create_key()
	return _entity_key(int(batch.get("entity_id", 0)))


func _create_key() -> String:
	return "%d:create" % world_id


func _entity_key(entity_id: int) -> String:
	return "%d:%d" % [world_id, entity_id]


func _validation_error(message: String) -> Dictionary:
	return {"ok": false, "error": message, "warnings": []}


func _error_result(message: String) -> Dictionary:
	return {"ok": false, "error": message}
