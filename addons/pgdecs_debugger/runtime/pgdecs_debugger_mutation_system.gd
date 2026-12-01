class_name PGDECSDebuggerMutationSystem
extends ECSSystemBase

## Debugger-owned deferred mutation system for one ECSWorld.
## New batches are validated and enqueued in process_system. Batches enqueued on the
## previous tick are completed only on a later tick, after ECSSystemRunner flushed the buffer.

signal batch_completed(result: Dictionary)

const Values = preload("res://addons/pgdecs_debugger/core/pgdecs_debugger_values.gd")

const FINAL_REMOVAL_WARNING: String = (
	"Batch removes the final component/tag; applying it implicitly destroys the entity"
)

var world_id: int = 0
var run_group_name: StringName = &""

var _component_types: Dictionary[int, int] = {}
var _tag_ids: Dictionary[int, bool] = {}
var _new_batches: Array[Dictionary] = []
var _enqueued_batches: Array[Dictionary] = []
var _active_entity_keys: Dictionary[String, bool] = {}


func configure_schema(
	new_world_id: int, components: Dictionary, tags: Array, group: StringName
) -> void:
	world_id = new_world_id
	run_group_name = group
	run_group = group
	command_buffer_flush_mode = CommandBufferFlushMode.PER_SYSTEM
	_component_types.clear()
	for component_id_variant in components.keys():
		_component_types[int(component_id_variant)] = int(components[component_id_variant])
	_tag_ids.clear()
	for tag_id_variant in tags:
		_tag_ids[int(tag_id_variant)] = true


func has_pending_batch(entity_id: int) -> bool:
	return _active_entity_keys.has(_entity_key(entity_id))


func pending_batch_count() -> int:
	return _new_batches.size() + _enqueued_batches.size()


## Accepts an already normalized batch shape. Structural validation is intentionally
## deferred until execution time in process_system.
func submit_batch(batch: Dictionary) -> Dictionary:
	var entity_id: int = int(batch.get("entity_id", 0))
	if entity_id == 0:
		return _error_result("Invalid entity handle 0")
	if not (batch.get("operations", null) is Array):
		return _error_result("Mutation operations must be an Array")
	if (batch["operations"] as Array).is_empty():
		return _error_result("Mutation batch must contain at least one operation")
	if has_pending_batch(entity_id):
		return _error_result(
			"Another mutation batch is already pending for world %d entity %d" % [
				world_id, entity_id
			]
		)
	var stored_batch: Dictionary = batch.duplicate(true)
	stored_batch["world_id"] = world_id
	_new_batches.append(stored_batch)
	_active_entity_keys[_entity_key(entity_id)] = true
	return {"ok": true, "error": ""}


func process_system(_delta: float) -> void:
	_complete_previously_enqueued_batches()
	_validate_and_enqueue_new_batches()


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
		_active_entity_keys.erase(_entity_key(int(batch.get("entity_id", 0))))
		_emit_batch_result(batch, true, "", {
			"status": "committed",
			"committed": true,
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
			_active_entity_keys.erase(_entity_key(int(batch.get("entity_id", 0))))
			_emit_batch_result(batch, false, str(validation.get("error", "Invalid mutation")), {
				"status": "rejected",
				"committed": false,
				"entity_id": int(batch.get("entity_id", 0)),
				"world_id": world_id,
				"warnings": validation.get("warnings", []),
			})
			continue
		batch["warnings"] = validation.get("warnings", [])
		_enqueue_operations(int(batch.get("entity_id", 0)), batch.get("operations", []))
		_enqueued_batches.append(batch)


func _validate_batch(batch: Dictionary) -> Dictionary:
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

	var present: Dictionary[int, bool] = {}
	var archetype: ECSArchetype = manager.get_entity_archetype(entity_id)
	if archetype != null:
		for component_id in archetype.get_component_ids():
			present[int(component_id)] = true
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
			}
		var state: Dictionary = operation_state[component_id]
		match action:
			"add":
				if bool(state.get("add", false)) or bool(state.get("remove", false)):
					return _validation_error(
						"Conflicting add/remove operations for component/tag %d" % component_id
					)
				if bool(present.get(component_id, false)):
					return _validation_error(
						"Cannot add existing component/tag %d" % component_id
					)
				state["add"] = true
				present[component_id] = true
			"remove":
				if bool(state.get("add", false)) or bool(state.get("remove", false)):
					return _validation_error(
						"Conflicting add/remove operations for component/tag %d" % component_id
					)
				if bool(state.get("set", false)):
					return _validation_error(
						"Cannot remove component/tag %d after staging a set operation" % component_id
					)
				if not bool(present.get(component_id, false)):
					return _validation_error(
						"Cannot remove missing component/tag %d" % component_id
					)
				state["remove"] = true
				present[component_id] = false
			"set":
				if _tag_ids.has(component_id):
					return _validation_error(
						"Tags cannot have set-value operations: %d" % component_id
					)
				if bool(state.get("set", false)):
					return _validation_error(
						"At most one set operation per component is allowed: %d" % component_id
					)
				if bool(state.get("remove", false)):
					return _validation_error(
						"Cannot set removed component %d" % component_id
					)
				if not bool(present.get(component_id, false)):
					return _validation_error(
						"Cannot set missing component/tag %d unless it is added earlier" % component_id
					)
				var storage_type: int = int(_component_types.get(component_id, -1))
				var value_validation: Dictionary = Values.validate_value(
					storage_type, operation.get("value", null)
				)
				if not bool(value_validation.get("ok", false)):
					return _validation_error(
						"Invalid set value for component %d: %s" % [
							component_id, str(value_validation.get("error", "type mismatch"))
						]
					)
				state["set"] = true
			_:
				return _validation_error("Unknown mutation operation '%s'" % action)

	var warnings: Array = []
	var final_count: int = 0
	for is_present_variant in present.values():
		if bool(is_present_variant):
			final_count += 1
	if final_count == 0:
		warnings.append(FINAL_REMOVAL_WARNING)
	return {"ok": true, "error": "", "warnings": warnings}


func _enqueue_operations(entity_id: int, operations: Array) -> void:
	var buffer: ECSCommandBuffer = get_command_buffer()
	## Adds must precede removes: removing the last current id would otherwise destroy
	## the entity before a later add in the same batch could run. Sets still follow adds.
	for operation_variant in operations:
		var add_operation: Dictionary = operation_variant
		if str(add_operation.get("op", "")) == "add":
			buffer.add_component(entity_id, int(add_operation.get("component_id", 0)))
	for operation_variant in operations:
		var set_operation: Dictionary = operation_variant
		if str(set_operation.get("op", "")) == "set":
			buffer.set_component(
				entity_id,
				int(set_operation.get("component_id", 0)),
				set_operation.get("value", null)
			)
	for operation_variant in operations:
		var remove_operation: Dictionary = operation_variant
		if str(remove_operation.get("op", "")) == "remove":
			buffer.remove_component(entity_id, int(remove_operation.get("component_id", 0)))


func _emit_batch_result(
	batch: Dictionary, ok: bool, error: String, payload: Dictionary
) -> void:
	batch_completed.emit({
		"request_id": int(batch.get("request_id", 0)),
		"world_id": world_id,
		"entity_id": int(batch.get("entity_id", 0)),
		"ok": ok,
		"payload": payload,
		"error": error,
	})


func _is_registered_id(component_id: int) -> bool:
	return _component_types.has(component_id) or _tag_ids.has(component_id)


func _entity_key(entity_id: int) -> String:
	return "%d:%d" % [world_id, entity_id]


func _validation_error(message: String) -> Dictionary:
	return {"ok": false, "error": message, "warnings": []}


func _error_result(message: String) -> Dictionary:
	return {"ok": false, "error": message}
