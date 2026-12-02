extends GutTest

## Focused tests for the typed RID convenience lifecycle over the generic contract.

const POSITION_ID: int = 1
const HEALTH_ID: int = 2
const BODY_ID: int = 40
const TAG_ID: int = 41
const UNKNOWN_ID: int = 99

class PhysicsBodyLifecycle extends ECSRIDLifecycle:
	var free_on_destroy: bool = true
	var create_count: int = 0
	var destroy_count: int = 0
	var create_reasons: Array[int] = []
	var destroy_reasons: Array[int] = []
	var initial_values: Array[RID] = []
	var created_rids: Array[RID] = []
	var destroyed_values: Array[RID] = []

	func on_create(
		ctx: ECSComponentLifecycleContext,
		initial_value: RID
	) -> RID:
		create_count += 1
		create_reasons.append(int(ctx.reason))
		initial_values.append(initial_value)
		if initial_value.is_valid():
			return initial_value
		var rid: RID = PhysicsServer2D.body_create()
		created_rids.append(rid)
		return rid

	func on_destroy(
		ctx: ECSComponentLifecycleContext,
		value: RID
	) -> void:
		destroy_count += 1
		destroy_reasons.append(int(ctx.reason))
		destroyed_values.append(value)
		if free_on_destroy and value.is_valid():
			PhysicsServer2D.free_rid(value)

	func free_created_rids() -> void:
		for rid: RID in created_rids:
			if rid.is_valid():
				PhysicsServer2D.free_rid(rid)
		created_rids.clear()

class MutatingRIDLifecycle extends PhysicsBodyLifecycle:
	var entities_to_corrupt: PackedInt64Array = PackedInt64Array()
	var corrupt_component_id: int = 0
	var corrupt_value: RID
	var did_corrupt: bool = false

	func on_destroy(
		ctx: ECSComponentLifecycleContext,
		value: RID
	) -> void:
		super.on_destroy(ctx, value)
		if did_corrupt:
			return
		did_corrupt = true
		var component: ECSComponentBaseArray = ctx.ecs.get_component_array(
			corrupt_component_id
		)
		if component == null or not component.has_method("set_component"):
			return
		for target_entity_id in entities_to_corrupt:
			if target_entity_id == ctx.entity_id:
				continue
			component.call("set_component", target_entity_id, corrupt_value)

class RecordingIntLifecycle extends ECSComponentLifecycle:
	var create_count: int = 0
	var destroy_count: int = 0
	var destroyed_values: Array[int] = []

	func supports_storage_type(storage_type: ECSComponent.Type) -> bool:
		return storage_type == ECSComponent.Type.INT

	func create_component_value(
		_ctx: ECSComponentLifecycleContext,
		initial_value: Variant
	) -> Variant:
		create_count += 1
		return int(initial_value) + 1

	func destroy_component_value(
		_ctx: ECSComponentLifecycleContext,
		value: Variant
	) -> void:
		destroy_count += 1
		destroyed_values.append(int(value))

class NodeProbeLifecycle extends ECSNodeLifecycle:
	pass

class RIDRegistryStrategy extends ECSComponentRegistryStrategy:
	var rid_lifecycle: ECSRIDLifecycle
	var incompatible_lifecycle: ECSComponentLifecycle

	func get_tags() -> Array[int]:
		return [TAG_ID]

	func get_components() -> Dictionary[int, ECSComponent.Type]:
		return {
			HEALTH_ID: ECSComponent.Type.INT,
			BODY_ID: ECSComponent.Type.RID,
		}

	func get_component_lifecycles() -> Dictionary[int, ECSComponentLifecycle]:
		return {
			TAG_ID: incompatible_lifecycle,
			HEALTH_ID: incompatible_lifecycle,
			UNKNOWN_ID: incompatible_lifecycle,
			BODY_ID: rid_lifecycle,
		}

func _rid_value(ecs: ECSManager, entity_id: int, component_id: int) -> RID:
	return ecs.get_component_value(entity_id, component_id) as RID

func test_rid_lifecycle_storage_compatibility() -> void:
	var lifecycle: ECSRIDLifecycle = ECSRIDLifecycle.new()

	assert_true(lifecycle.supports_storage_type(ECSComponent.Type.RID))
	assert_false(lifecycle.supports_storage_type(ECSComponent.Type.NODE))
	assert_false(lifecycle.supports_storage_type(ECSComponent.Type.INT))

func test_create_entity_invokes_create_and_stores_returned_rid() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: PhysicsBodyLifecycle = PhysicsBodyLifecycle.new()
	ecs.register_component(BODY_ID, ECSComponent.Type.RID, lifecycle)

	var entity_id: int = ecs.create_entity([BODY_ID])
	var stored: RID = _rid_value(ecs, entity_id, BODY_ID)

	assert_eq(lifecycle.create_count, 1)
	assert_eq(
		lifecycle.create_reasons[0],
		int(ECSComponentLifecycleContext.Reason.ENTITY_CREATE)
	)
	assert_false(lifecycle.initial_values[0].is_valid())
	assert_true(stored.is_valid())
	assert_eq(stored, lifecycle.created_rids[0])

	ecs.destroy_entity(entity_id)
	assert_eq(lifecycle.destroy_count, 1)
	assert_eq(lifecycle.destroyed_values[0], stored)

func test_add_component_invokes_create_with_supplied_initial_rid() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: PhysicsBodyLifecycle = PhysicsBodyLifecycle.new()
	ecs.register_component(POSITION_ID, ECSComponent.Type.PACKED_VECTOR2)
	ecs.register_component(BODY_ID, ECSComponent.Type.RID, lifecycle)
	var entity_id: int = ecs.create_entity([POSITION_ID])
	var supplied: RID = PhysicsServer2D.body_create()

	ecs.add_component(entity_id, BODY_ID, supplied)

	assert_eq(lifecycle.create_count, 1)
	assert_eq(
		lifecycle.create_reasons[0],
		int(ECSComponentLifecycleContext.Reason.COMPONENT_ADD)
	)
	assert_eq(lifecycle.initial_values[0], supplied)
	assert_eq(_rid_value(ecs, entity_id, BODY_ID), supplied)
	assert_true(lifecycle.created_rids.is_empty())
	ecs.destroy_entity(entity_id)

func test_remove_component_invokes_destroy_exactly_once() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: PhysicsBodyLifecycle = PhysicsBodyLifecycle.new()
	ecs.register_component(POSITION_ID, ECSComponent.Type.PACKED_VECTOR2)
	ecs.register_component(BODY_ID, ECSComponent.Type.RID, lifecycle)
	var entity_id: int = ecs.create_entity([POSITION_ID, BODY_ID])
	var rid: RID = _rid_value(ecs, entity_id, BODY_ID)

	ecs.remove_component(entity_id, BODY_ID)
	ecs.remove_component(entity_id, BODY_ID)

	assert_eq(lifecycle.destroy_count, 1)
	assert_eq(
		lifecycle.destroy_reasons[0],
		int(ECSComponentLifecycleContext.Reason.COMPONENT_REMOVE)
	)
	assert_eq(lifecycle.destroyed_values[0], rid)
	assert_true(ecs.is_alive(entity_id))
	assert_false(ecs.has_component(entity_id, BODY_ID))
	ecs.destroy_entity(entity_id)

func test_repeated_destroy_invokes_rid_destroy_exactly_once() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: PhysicsBodyLifecycle = PhysicsBodyLifecycle.new()
	ecs.register_component(BODY_ID, ECSComponent.Type.RID, lifecycle)
	var entity_id: int = ecs.create_entity([BODY_ID])
	var rid: RID = _rid_value(ecs, entity_id, BODY_ID)

	ecs.destroy_entity(entity_id)
	ecs.destroy_entity(entity_id)

	assert_eq(lifecycle.destroy_count, 1)
	assert_eq(
		lifecycle.destroy_reasons[0],
		int(ECSComponentLifecycleContext.Reason.ENTITY_DESTROY)
	)
	assert_eq(lifecycle.destroyed_values[0], rid)
	assert_false(ecs.is_alive(entity_id))

func test_reset_invokes_rid_destroy_once_with_reset_reason() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: PhysicsBodyLifecycle = PhysicsBodyLifecycle.new()
	ecs.register_component(BODY_ID, ECSComponent.Type.RID, lifecycle)
	ecs.create_entities_packed(2, PackedInt64Array([BODY_ID]))

	ecs.reset()

	assert_eq(lifecycle.destroy_count, 2)
	assert_eq(
		lifecycle.destroy_reasons[0],
		int(ECSComponentLifecycleContext.Reason.RESET)
	)
	assert_eq(
		lifecycle.destroy_reasons[1],
		int(ECSComponentLifecycleContext.Reason.RESET)
	)

func test_batch_destroy_captures_rid_values_before_hooks() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: MutatingRIDLifecycle = MutatingRIDLifecycle.new()
	lifecycle.free_on_destroy = false
	ecs.register_component(POSITION_ID, ECSComponent.Type.PACKED_VECTOR2)
	ecs.register_component(HEALTH_ID, ECSComponent.Type.INT)
	ecs.register_component(BODY_ID, ECSComponent.Type.RID, lifecycle)
	var first_entity: int = ecs.create_entity([POSITION_ID, BODY_ID])
	var second_entity: int = ecs.create_entity([HEALTH_ID, BODY_ID])
	var first_rid: RID = _rid_value(ecs, first_entity, BODY_ID)
	var second_rid: RID = _rid_value(ecs, second_entity, BODY_ID)
	var corrupt_rid: RID = PhysicsServer2D.body_create()
	lifecycle.entities_to_corrupt = PackedInt64Array([first_entity, second_entity])
	lifecycle.corrupt_component_id = BODY_ID
	lifecycle.corrupt_value = corrupt_rid

	ecs.destroy_entities_packed(PackedInt64Array([first_entity, second_entity]))

	assert_eq(lifecycle.destroy_count, 2)
	assert_true(lifecycle.destroyed_values.has(first_rid))
	assert_true(lifecycle.destroyed_values.has(second_rid))
	assert_false(lifecycle.destroyed_values.has(corrupt_rid))
	PhysicsServer2D.free_rid(first_rid)
	PhysicsServer2D.free_rid(second_rid)
	PhysicsServer2D.free_rid(corrupt_rid)

func test_command_buffer_remove_add_replaces_rid_through_hooks() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: PhysicsBodyLifecycle = PhysicsBodyLifecycle.new()
	ecs.register_component(POSITION_ID, ECSComponent.Type.PACKED_VECTOR2)
	ecs.register_component(BODY_ID, ECSComponent.Type.RID, lifecycle)
	var entity_id: int = ecs.create_entity([POSITION_ID, BODY_ID])
	var old_rid: RID = _rid_value(ecs, entity_id, BODY_ID)
	var replacement: RID = PhysicsServer2D.body_create()
	var buf: ECSCommandBuffer = ECSCommandBuffer.new(ecs)

	buf.remove_component(entity_id, BODY_ID)
	buf.add_component(entity_id, BODY_ID, replacement)
	buf.execute()

	assert_eq(lifecycle.destroy_count, 1)
	assert_eq(lifecycle.destroyed_values[0], old_rid)
	assert_eq(lifecycle.create_count, 2)
	assert_eq(lifecycle.initial_values[1], replacement)
	assert_eq(_rid_value(ecs, entity_id, BODY_ID), replacement)
	ecs.destroy_entity(entity_id)

func test_generic_contract_can_support_non_node_value_storage() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: RecordingIntLifecycle = RecordingIntLifecycle.new()
	ecs.register_component(POSITION_ID, ECSComponent.Type.PACKED_VECTOR2)
	ecs.register_component(HEALTH_ID, ECSComponent.Type.INT, lifecycle)
	var entity_id: int = ecs.create_entity([POSITION_ID])

	ecs.add_component(entity_id, HEALTH_ID, 7)

	assert_eq(lifecycle.create_count, 1)
	assert_eq(ecs.get_component_value(entity_id, HEALTH_ID), 8)
	ecs.remove_component(entity_id, HEALTH_ID)
	assert_eq(lifecycle.destroy_count, 1)
	assert_eq(lifecycle.destroyed_values[0], 8)
	ecs.destroy_entity(entity_id)

func test_low_level_rejects_incompatible_storage_types() -> void:
	var ecs: ECSManager = ECSManager.new()
	var rid_lifecycle: PhysicsBodyLifecycle = PhysicsBodyLifecycle.new()
	var node_lifecycle: NodeProbeLifecycle = NodeProbeLifecycle.new()

	ecs.register_component(BODY_ID, ECSComponent.Type.INT, rid_lifecycle)
	assert_null(ecs.get_component_array(BODY_ID))
	assert_push_error("does not support storage type")

	ecs.register_component(BODY_ID, ECSComponent.Type.RID, node_lifecycle)
	assert_null(ecs.get_component_array(BODY_ID))
	assert_push_error("does not support storage type")

func test_node_specific_aliases_do_not_forward_rid_lifecycle() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: PhysicsBodyLifecycle = PhysicsBodyLifecycle.new()
	ecs.register_component(BODY_ID, ECSComponent.Type.RID, lifecycle)

	assert_eq(ecs.get_component_lifecycle(BODY_ID), lifecycle)
	assert_true(ecs.has_component_lifecycle(BODY_ID))
	assert_null(ecs.get_node_lifecycle(BODY_ID))
	assert_false(ecs.has_node_lifecycle(BODY_ID))

func test_registry_strategy_rejects_invalid_rid_lifecycle_ids() -> void:
	var ecs: ECSManager = ECSManager.new()
	var strategy: RIDRegistryStrategy = RIDRegistryStrategy.new()
	strategy.incompatible_lifecycle = PhysicsBodyLifecycle.new()
	strategy.rid_lifecycle = PhysicsBodyLifecycle.new()

	strategy.apply_to(ecs)

	assert_true(ecs.is_tag(TAG_ID))
	assert_null(ecs.get_component_array(HEALTH_ID))
	assert_not_null(ecs.get_component_array(BODY_ID))
	assert_eq(ecs.get_component_lifecycle(BODY_ID), strategy.rid_lifecycle)
	assert_push_error("tag 41 cannot have a component lifecycle")
	assert_push_error("unknown component 99")
	assert_push_error("does not support storage type")
