extends GutTest

## Focused tests for synchronous Node lifecycle hooks.

const POSITION_ID: int = 1
const SCENE_ID: int = 2
const HEALTH_ID: int = 3
const CHILD_ID: int = 19
const ROOT_ID: int = 20
const TIMER_ID: int = 21
const TAG_ID: int = 30
const UNKNOWN_ID: int = 99

class RecordingLifecycle extends ECSNodeLifecycle:
	var node_type: StringName = &"Node2D"
	var free_on_destroy: bool = true
	var force_replace: bool = false
	var create_count: int = 0
	var destroy_count: int = 0
	var create_reasons: Array[int] = []
	var destroy_reasons: Array[int] = []
	var initial_values: Array[Node] = []
	var created_nodes: Array[Node] = []
	var destroyed_values: Array[Node] = []
	var last_world: Node = null

	func on_create(
		ctx: ECSComponentLifecycleContext,
		initial_value: Node
	) -> Node:
		create_count += 1
		create_reasons.append(int(ctx.reason))
		initial_values.append(initial_value)
		last_world = ctx.world
		var node: Node = initial_value
		if node == null or force_replace:
			node = ClassDB.instantiate(node_type) as Node
		created_nodes.append(node)
		return node

	func on_destroy(
		ctx: ECSComponentLifecycleContext,
		value: Node
	) -> void:
		destroy_count += 1
		destroy_reasons.append(int(ctx.reason))
		destroyed_values.append(value)
		if free_on_destroy and value != null and is_instance_valid(value):
			value.free()

	func dispose() -> void:
		for node: Node in created_nodes:
			if node != null and is_instance_valid(node):
				node.free()
		created_nodes.clear()

class MutatingDestroyLifecycle extends RecordingLifecycle:
	var entities_to_corrupt: PackedInt64Array = PackedInt64Array()
	var corrupt_component_id: int = 0
	var corrupt_value: Node = null
	var did_corrupt: bool = false

	func on_destroy(
		ctx: ECSComponentLifecycleContext,
		value: Node
	) -> void:
		super.on_destroy(ctx, value)
		if did_corrupt:
			return
		did_corrupt = true
		var component: ECSComponentBaseArray = ctx.ecs.get_component_array(corrupt_component_id)
		if component == null or not component.has_method("set_component"):
			return
		for target_entity_id in entities_to_corrupt:
			if target_entity_id == ctx.entity_id:
				continue
			component.call("set_component", target_entity_id, corrupt_value)

class ReentrantLifecycle extends RecordingLifecycle:
	var component_to_add: int = 0

	func on_create(
		ctx: ECSComponentLifecycleContext,
		initial_value: Node
	) -> Node:
		ctx.ecs.add_component(ctx.entity_id, component_to_add)
		return super.on_create(ctx, initial_value)

class DestroyPathProbeManager extends ECSManager:
	var membership_phase_calls: int = 0
	var fast_batch_calls: int = 0

	func _remove_destroy_membership_phase(first_archetype_id: int, buckets_mode: bool) -> void:
		membership_phase_calls += 1
		super(first_archetype_id, buckets_mode)

	func _destroy_archetype_batch(archetype_id: int, batch: PackedInt64Array) -> void:
		fast_batch_calls += 1
		super(archetype_id, batch)

class SceneSelectingLifecycle extends ECSNodeLifecycle:
	var scene_id_component: int = 0
	var scenes: Dictionary = {}
	var create_count: int = 0
	var observed_scene_ids: Array[int] = []

	func on_create(
		ctx: ECSComponentLifecycleContext,
		initial_value: Node
	) -> Node:
		if initial_value != null:
			return initial_value
		create_count += 1
		var scene_id_value: Variant = ctx.ecs.get_component_value(
			ctx.entity_id, scene_id_component
		)
		observed_scene_ids.append(int(scene_id_value))
		var scene: PackedScene = scenes.get(int(scene_id_value), null)
		if scene == null:
			push_error("SceneSelectingLifecycle: missing scene")
			return null
		return scene.instantiate()

	func on_destroy(
		_ctx: ECSComponentLifecycleContext,
		value: Node
	) -> void:
		if value != null and is_instance_valid(value):
			value.free()

class CountingPathLifecycle extends ECSNodePathLifecycle:
	var destroy_count: int = 0

	func on_destroy(
		ctx: ECSComponentLifecycleContext,
		value: Node
	) -> void:
		destroy_count += 1
		super.on_destroy(ctx, value)

class LifecycleRegistryStrategy extends ECSComponentRegistryStrategy:
	var root_lifecycle: ECSNodeLifecycle

	func get_tags() -> Array[int]:
		return []

	func get_components() -> Dictionary[int, ECSComponent.Type]:
		return {
			1: ECSComponent.Type.PACKED_VECTOR2,
			20: ECSComponent.Type.NODE2D,
		}

	func get_component_lifecycles() -> Dictionary[int, ECSComponentLifecycle]:
		if root_lifecycle == null:
			return {}
		return {20: root_lifecycle}

class LegacyLifecycleRegistryStrategy extends ECSComponentRegistryStrategy:
	var root_lifecycle: ECSNodeLifecycle

	func get_tags() -> Array[int]:
		return []

	func get_components() -> Dictionary[int, ECSComponent.Type]:
		return {
			1: ECSComponent.Type.PACKED_VECTOR2,
			20: ECSComponent.Type.NODE2D,
		}

	func get_node_lifecycles() -> Dictionary[int, ECSNodeLifecycle]:
		if root_lifecycle == null:
			return {}
		return {20: root_lifecycle}

class PrecedenceLifecycleRegistryStrategy extends ECSComponentRegistryStrategy:
	var generic_lifecycle: ECSNodeLifecycle
	var legacy_lifecycle: ECSNodeLifecycle

	func get_tags() -> Array[int]:
		return []

	func get_components() -> Dictionary[int, ECSComponent.Type]:
		return {
			19: ECSComponent.Type.NODE2D,
			20: ECSComponent.Type.NODE2D,
		}

	func get_component_lifecycles() -> Dictionary[int, ECSComponentLifecycle]:
		return {20: generic_lifecycle}

	func get_node_lifecycles() -> Dictionary[int, ECSNodeLifecycle]:
		return {
			19: legacy_lifecycle,
			20: legacy_lifecycle,
		}

class InvalidLifecycleRegistryStrategy extends ECSComponentRegistryStrategy:
	var invalid_lifecycle: ECSNodeLifecycle
	var valid_lifecycle: ECSNodeLifecycle

	func get_tags() -> Array[int]:
		return [30]

	func get_components() -> Dictionary[int, ECSComponent.Type]:
		return {
			2: ECSComponent.Type.INT,
			20: ECSComponent.Type.NODE2D,
		}

	func get_component_lifecycles() -> Dictionary[int, ECSComponentLifecycle]:
		return {
			30: invalid_lifecycle,
			2: invalid_lifecycle,
			99: invalid_lifecycle,
			20: valid_lifecycle,
		}

func _make_visual_scene(with_animation: bool = true) -> PackedScene:
	var root: Node2D = Node2D.new()
	root.name = "VisualRoot"
	if with_animation:
		var animation: AnimationPlayer = AnimationPlayer.new()
		animation.name = "AnimationPlayer"
		root.add_child(animation)
		animation.owner = root
	var packed: PackedScene = PackedScene.new()
	packed.pack(root)
	root.free()
	return packed

func _make_named_scene(node_name: String) -> PackedScene:
	var root: Node2D = Node2D.new()
	root.name = node_name
	var packed: PackedScene = PackedScene.new()
	packed.pack(root)
	root.free()
	return packed

func _register_position(ecs: ECSManager) -> void:
	ecs.register_component(POSITION_ID, ECSComponent.Type.PACKED_VECTOR2)

func _node_value(ecs: ECSManager, entity_id: int, component_id: int) -> Node:
	return ecs.get_component_value(entity_id, component_id) as Node

func test_create_entity_invokes_create_and_stores_returned_node() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: RecordingLifecycle = RecordingLifecycle.new()
	_register_position(ecs)
	ecs.register_component(ROOT_ID, ECSComponent.Type.NODE2D, lifecycle)

	var entity_id: int = ecs.create_entity([POSITION_ID, ROOT_ID])

	assert_eq(lifecycle.create_count, 1)
	assert_eq(lifecycle.create_reasons[0], int(ECSComponentLifecycleContext.Reason.ENTITY_CREATE))
	assert_null(lifecycle.initial_values[0])
	assert_not_null(_node_value(ecs, entity_id, ROOT_ID))
	assert_eq(_node_value(ecs, entity_id, ROOT_ID), lifecycle.created_nodes[0])
	ecs.destroy_entity(entity_id)
	lifecycle.dispose()

func test_add_component_invokes_create_with_supplied_initial_node() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: RecordingLifecycle = RecordingLifecycle.new()
	_register_position(ecs)
	ecs.register_component(ROOT_ID, ECSComponent.Type.NODE2D, lifecycle)
	var entity_id: int = ecs.create_entity([POSITION_ID])
	var supplied: Node2D = Node2D.new()

	ecs.add_component(entity_id, ROOT_ID, supplied)

	assert_eq(lifecycle.create_count, 1)
	assert_eq(lifecycle.create_reasons[0], int(ECSComponentLifecycleContext.Reason.COMPONENT_ADD))
	assert_eq(lifecycle.initial_values[0], supplied)
	assert_eq(_node_value(ecs, entity_id, ROOT_ID), supplied)
	ecs.destroy_entity(entity_id)
	lifecycle.dispose()

func test_remove_component_invokes_destroy_exactly_once() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: RecordingLifecycle = RecordingLifecycle.new()
	_register_position(ecs)
	ecs.register_component(ROOT_ID, ECSComponent.Type.NODE2D, lifecycle)
	var entity_id: int = ecs.create_entity([POSITION_ID, ROOT_ID])
	var node: Node = _node_value(ecs, entity_id, ROOT_ID)

	ecs.remove_component(entity_id, ROOT_ID)
	ecs.remove_component(entity_id, ROOT_ID)

	assert_eq(lifecycle.destroy_count, 1)
	assert_eq(
		lifecycle.destroy_reasons[0],
		int(ECSComponentLifecycleContext.Reason.COMPONENT_REMOVE)
	)
	assert_eq(lifecycle.destroyed_values[0], node)
	assert_true(ecs.is_alive(entity_id))
	assert_false(ecs.has_component(entity_id, ROOT_ID))
	ecs.destroy_entity(entity_id)
	lifecycle.dispose()

func test_destroy_entity_invokes_destroy_exactly_once() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: RecordingLifecycle = RecordingLifecycle.new()
	ecs.register_component(ROOT_ID, ECSComponent.Type.NODE2D, lifecycle)
	var entity_id: int = ecs.create_entity([ROOT_ID])
	var node: Node = _node_value(ecs, entity_id, ROOT_ID)

	ecs.destroy_entity(entity_id)
	ecs.destroy_entity(entity_id)

	assert_eq(lifecycle.destroy_count, 1)
	assert_eq(lifecycle.destroy_reasons[0], int(ECSComponentLifecycleContext.Reason.ENTITY_DESTROY))
	assert_eq(lifecycle.destroyed_values[0], node)
	assert_false(ecs.is_alive(entity_id))
	lifecycle.dispose()

func test_final_component_removal_implicit_destroy_is_not_double_destroy() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: RecordingLifecycle = RecordingLifecycle.new()
	ecs.register_component(ROOT_ID, ECSComponent.Type.NODE2D, lifecycle)
	var entity_id: int = ecs.create_entity([ROOT_ID])

	ecs.remove_component(entity_id, ROOT_ID)
	ecs.remove_component(entity_id, ROOT_ID)

	assert_eq(lifecycle.destroy_count, 1)
	assert_eq(lifecycle.destroy_reasons[0], int(ECSComponentLifecycleContext.Reason.ENTITY_DESTROY))
	assert_false(ecs.is_alive(entity_id))
	lifecycle.dispose()

func test_batch_create_and_destroy_invoke_hooks_per_entity_once() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: RecordingLifecycle = RecordingLifecycle.new()
	_register_position(ecs)
	ecs.register_component(ROOT_ID, ECSComponent.Type.NODE2D, lifecycle)

	var ids: PackedInt64Array = ecs.create_entities_packed(
		4, PackedInt64Array([POSITION_ID, ROOT_ID])
	)
	assert_eq(lifecycle.create_count, 4)

	var destroy_ids: PackedInt64Array = ids.duplicate()
	destroy_ids.append(ids[0])
	ecs.destroy_entities_packed(destroy_ids)
	ecs.destroy_entities_packed(ids)

	assert_eq(lifecycle.destroy_count, 4)
	for entity_id in ids:
		assert_false(ecs.is_alive(entity_id))
	lifecycle.dispose()

func test_command_buffer_add_component_passes_initial_value_to_create_hook() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: RecordingLifecycle = RecordingLifecycle.new()
	_register_position(ecs)
	ecs.register_component(ROOT_ID, ECSComponent.Type.NODE2D, lifecycle)
	var entity_id: int = ecs.create_entity([POSITION_ID])
	var supplied: Node2D = Node2D.new()
	var buf: ECSCommandBuffer = ECSCommandBuffer.new(ecs)

	buf.add_component(entity_id, ROOT_ID, supplied)
	buf.execute()

	assert_eq(lifecycle.create_count, 1)
	assert_eq(lifecycle.initial_values[0], supplied)
	assert_eq(_node_value(ecs, entity_id, ROOT_ID), supplied)
	ecs.destroy_entity(entity_id)
	lifecycle.dispose()

func test_command_buffer_does_not_overwrite_node_returned_by_create_hook() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: RecordingLifecycle = RecordingLifecycle.new()
	lifecycle.force_replace = true
	_register_position(ecs)
	ecs.register_component(ROOT_ID, ECSComponent.Type.NODE2D, lifecycle)
	var entity_id: int = ecs.create_entity([POSITION_ID])
	var supplied: Node2D = Node2D.new()
	var buf: ECSCommandBuffer = ECSCommandBuffer.new(ecs)

	buf.add_component(entity_id, ROOT_ID, supplied)
	buf.execute()

	assert_eq(lifecycle.initial_values[0], supplied)
	assert_ne(_node_value(ecs, entity_id, ROOT_ID), supplied)
	assert_eq(_node_value(ecs, entity_id, ROOT_ID), lifecycle.created_nodes[0])
	supplied.free()
	ecs.destroy_entity(entity_id)
	lifecycle.dispose()

func test_command_buffer_cancelled_temp_create_does_not_invoke_hooks() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: RecordingLifecycle = RecordingLifecycle.new()
	ecs.register_component(ROOT_ID, ECSComponent.Type.NODE2D, lifecycle)
	var buf: ECSCommandBuffer = ECSCommandBuffer.new(ecs)

	var temp_id: int = buf.create_entity([ROOT_ID])
	buf.destroy_entity(temp_id)
	buf.execute()

	assert_eq(lifecycle.create_count, 0)
	assert_eq(lifecycle.destroy_count, 0)
	lifecycle.dispose()

func test_command_buffer_remove_add_replaces_preexisting_managed_node() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: RecordingLifecycle = RecordingLifecycle.new()
	_register_position(ecs)
	ecs.register_component(ROOT_ID, ECSComponent.Type.NODE2D, lifecycle)
	var entity_id: int = ecs.create_entity([POSITION_ID, ROOT_ID])
	var old_node: Node = _node_value(ecs, entity_id, ROOT_ID)
	var replacement: Node2D = Node2D.new()
	var buf: ECSCommandBuffer = ECSCommandBuffer.new(ecs)

	buf.remove_component(entity_id, ROOT_ID)
	buf.add_component(entity_id, ROOT_ID, replacement)
	buf.execute()

	assert_eq(lifecycle.destroy_count, 1)
	assert_eq(lifecycle.destroyed_values[0], old_node)
	assert_false(is_instance_valid(old_node))
	assert_eq(lifecycle.create_count, 2)
	assert_eq(lifecycle.initial_values[1], replacement)
	assert_eq(_node_value(ecs, entity_id, ROOT_ID), replacement)
	ecs.destroy_entity(entity_id)
	lifecycle.dispose()

func test_command_buffer_remove_add_on_absent_component_only_adds() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: RecordingLifecycle = RecordingLifecycle.new()
	_register_position(ecs)
	ecs.register_component(ROOT_ID, ECSComponent.Type.NODE2D, lifecycle)
	var entity_id: int = ecs.create_entity([POSITION_ID])
	var supplied: Node2D = Node2D.new()
	var buf: ECSCommandBuffer = ECSCommandBuffer.new(ecs)

	buf.remove_component(entity_id, ROOT_ID)
	buf.add_component(entity_id, ROOT_ID, supplied)
	buf.execute()

	assert_eq(lifecycle.create_count, 1)
	assert_eq(lifecycle.destroy_count, 0)
	assert_true(ecs.has_component(entity_id, ROOT_ID))
	assert_eq(_node_value(ecs, entity_id, ROOT_ID), supplied)
	ecs.destroy_entity(entity_id)
	lifecycle.dispose()

func test_batch_destroy_captures_values_before_hooks_across_archetypes() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: MutatingDestroyLifecycle = MutatingDestroyLifecycle.new()
	lifecycle.free_on_destroy = false
	_register_position(ecs)
	ecs.register_component(HEALTH_ID, ECSComponent.Type.PACKED_INT32)
	ecs.register_component(ROOT_ID, ECSComponent.Type.NODE2D, lifecycle)
	var first_entity: int = ecs.create_entity([POSITION_ID, ROOT_ID])
	var second_entity: int = ecs.create_entity([HEALTH_ID, ROOT_ID])
	var unmanaged_entity: int = ecs.create_entity([POSITION_ID])
	var first_node: Node = _node_value(ecs, first_entity, ROOT_ID)
	var second_node: Node = _node_value(ecs, second_entity, ROOT_ID)
	var corrupt_node: Node2D = Node2D.new()
	lifecycle.entities_to_corrupt = PackedInt64Array([first_entity, second_entity])
	lifecycle.corrupt_component_id = ROOT_ID
	lifecycle.corrupt_value = corrupt_node

	ecs.destroy_entities_packed(
		PackedInt64Array([unmanaged_entity, first_entity, second_entity])
	)

	assert_eq(lifecycle.destroy_count, 2)
	assert_true(lifecycle.destroyed_values.has(first_node))
	assert_true(lifecycle.destroyed_values.has(second_node))
	assert_false(lifecycle.destroyed_values.has(corrupt_node))
	assert_false(ecs.is_alive(unmanaged_entity))
	assert_false(ecs.is_alive(first_entity))
	assert_false(ecs.is_alive(second_entity))
	if is_instance_valid(first_node):
		first_node.free()
	if is_instance_valid(second_node):
		second_node.free()
	corrupt_node.free()
	lifecycle.dispose()

func test_unmanaged_zero_lifecycle_batch_destroy_still_works() -> void:
	var ecs: ECSManager = ECSManager.new()
	_register_position(ecs)
	ecs.register_component(HEALTH_ID, ECSComponent.Type.PACKED_INT32)
	var position_ids: PackedInt64Array = ecs.create_entities_packed(
		2, PackedInt64Array([POSITION_ID])
	)
	var health_id_entity: int = ecs.create_entity([HEALTH_ID])
	var destroy_ids: PackedInt64Array = position_ids.duplicate()
	destroy_ids.append(health_id_entity)
	destroy_ids.append(position_ids[0])

	ecs.destroy_entities_packed(destroy_ids)

	for entity_id in destroy_ids:
		assert_false(ecs.is_alive(entity_id))

func test_unmanaged_batch_with_unrelated_lifecycle_uses_fast_destroy_path() -> void:
	var ecs: DestroyPathProbeManager = DestroyPathProbeManager.new()
	var lifecycle: RecordingLifecycle = RecordingLifecycle.new()
	_register_position(ecs)
	ecs.register_component(ROOT_ID, ECSComponent.Type.NODE2D, lifecycle)
	var ids: PackedInt64Array = ecs.create_entities_packed(
		3, PackedInt64Array([POSITION_ID])
	)
	var destroy_ids: PackedInt64Array = ids.duplicate()
	destroy_ids.append(ids[0])

	ecs.destroy_entities_packed(destroy_ids)

	assert_eq(ecs.membership_phase_calls, 0)
	assert_eq(ecs.fast_batch_calls, 1)
	assert_eq(lifecycle.destroy_count, 0)
	for entity_id in ids:
		assert_false(ecs.is_alive(entity_id))
	lifecycle.dispose()

func test_mixed_batch_destroy_manages_hooks_and_destroys_unmanaged_fast() -> void:
	var ecs: DestroyPathProbeManager = DestroyPathProbeManager.new()
	var lifecycle: RecordingLifecycle = RecordingLifecycle.new()
	_register_position(ecs)
	ecs.register_component(ROOT_ID, ECSComponent.Type.NODE2D, lifecycle)
	var unmanaged_ids: PackedInt64Array = ecs.create_entities_packed(
		2, PackedInt64Array([POSITION_ID])
	)
	var managed_ids: PackedInt64Array = ecs.create_entities_packed(
		2, PackedInt64Array([ROOT_ID])
	)
	var destroy_ids := PackedInt64Array([
		unmanaged_ids[0],
		managed_ids[0],
		unmanaged_ids[1],
		managed_ids[1],
		unmanaged_ids[0],
		managed_ids[0],
	])

	ecs.destroy_entities_packed(destroy_ids)

	assert_eq(ecs.membership_phase_calls, 1)
	assert_eq(ecs.fast_batch_calls, 1)
	assert_eq(lifecycle.destroy_count, 2)
	for entity_id in unmanaged_ids:
		assert_false(ecs.is_alive(entity_id))
	for entity_id in managed_ids:
		assert_false(ecs.is_alive(entity_id))
	lifecycle.dispose()

func test_reset_with_mixed_archetypes_invokes_only_managed_destroy_hooks() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: RecordingLifecycle = RecordingLifecycle.new()
	_register_position(ecs)
	ecs.register_component(ROOT_ID, ECSComponent.Type.NODE2D, lifecycle)
	ecs.create_entities_packed(2, PackedInt64Array([POSITION_ID]))
	ecs.create_entities_packed(2, PackedInt64Array([ROOT_ID]))

	ecs.reset()

	assert_eq(lifecycle.destroy_count, 2)
	assert_eq(lifecycle.destroy_reasons[0], int(ECSComponentLifecycleContext.Reason.RESET))
	assert_eq(lifecycle.destroy_reasons[1], int(ECSComponentLifecycleContext.Reason.RESET))
	lifecycle.dispose()

func test_reset_invokes_destroy_hooks_once_with_reset_reason() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: RecordingLifecycle = RecordingLifecycle.new()
	ecs.register_component(ROOT_ID, ECSComponent.Type.NODE2D, lifecycle)
	ecs.create_entities_packed(2, PackedInt64Array([ROOT_ID]))

	ecs.reset()

	assert_eq(lifecycle.destroy_count, 2)
	assert_eq(lifecycle.destroy_reasons[0], int(ECSComponentLifecycleContext.Reason.RESET))
	assert_eq(lifecycle.destroy_reasons[1], int(ECSComponentLifecycleContext.Reason.RESET))
	lifecycle.dispose()

func test_unmanaged_component_has_no_lifecycle_regression() -> void:
	var ecs: ECSManager = ECSManager.new()
	_register_position(ecs)
	ecs.register_component(HEALTH_ID, ECSComponent.Type.PACKED_INT32)
	var entity_id: int = ecs.create_entity([POSITION_ID])

	ecs.add_component(entity_id, HEALTH_ID, 7)
	assert_true(ecs.has_component(entity_id, HEALTH_ID))
	assert_eq(ecs.get_component_value(entity_id, HEALTH_ID), 7)
	ecs.remove_component(entity_id, HEALTH_ID)
	ecs.destroy_entity(entity_id)
	assert_false(ecs.is_alive(entity_id))

func test_low_level_rejects_lifecycle_for_non_node_storage_type() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: RecordingLifecycle = RecordingLifecycle.new()

	ecs.register_component(ROOT_ID, ECSComponent.Type.RESOURCE, lifecycle)

	assert_null(ecs.get_component_array(ROOT_ID))
	assert_push_error("does not support storage type")
	lifecycle.dispose()

func test_registry_strategy_validation_rejects_invalid_lifecycle_ids() -> void:
	var ecs: ECSManager = ECSManager.new()
	var strategy: InvalidLifecycleRegistryStrategy = InvalidLifecycleRegistryStrategy.new()
	strategy.invalid_lifecycle = RecordingLifecycle.new()
	strategy.valid_lifecycle = RecordingLifecycle.new()

	strategy.apply_to(ecs)

	assert_true(ecs.is_tag(TAG_ID))
	assert_null(ecs.get_component_array(SCENE_ID))
	assert_not_null(ecs.get_component_array(ROOT_ID))
	assert_eq(ecs.get_component_lifecycle(ROOT_ID), strategy.valid_lifecycle)
	assert_push_error("tag 30 cannot have a component lifecycle")
	assert_push_error("unknown component 99")
	assert_push_error("does not support storage type")

func test_profile_registry_strategy_is_lifecycle_composition_root() -> void:
	var world: ECSWorld = add_child_autofree(ECSWorld.new())
	var lifecycle: RecordingLifecycle = RecordingLifecycle.new()
	var strategy: LifecycleRegistryStrategy = LifecycleRegistryStrategy.new()
	strategy.root_lifecycle = lifecycle
	var profile: ECSWorldProfile = ECSWorldProfile.new()
	profile.component_registry_strategy = strategy

	world.apply_profile(profile)

	var ecs: ECSManager = world.get_ecs_manager()
	assert_eq(ecs.get_component_lifecycle(ROOT_ID), lifecycle)
	var entity_id: int = ecs.create_entity([POSITION_ID, ROOT_ID])
	assert_eq(lifecycle.last_world, world)
	ecs.destroy_entity(entity_id)
	lifecycle.dispose()

func test_legacy_node_lifecycles_strategy_alias_still_wires_node_adapter() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: RecordingLifecycle = RecordingLifecycle.new()
	var strategy: LegacyLifecycleRegistryStrategy = LegacyLifecycleRegistryStrategy.new()
	strategy.root_lifecycle = lifecycle

	assert_eq(strategy.get_component_lifecycles()[ROOT_ID], lifecycle)
	strategy.apply_to(ecs)

	assert_eq(ecs.get_component_lifecycle(ROOT_ID), lifecycle)
	var entity_id: int = ecs.create_entity([POSITION_ID, ROOT_ID])
	assert_eq(lifecycle.create_count, 1)
	ecs.destroy_entity(entity_id)
	lifecycle.dispose()

func test_node_specific_manager_aliases_forward_to_generic_lifecycle() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: RecordingLifecycle = RecordingLifecycle.new()
	_register_position(ecs)
	ecs.register_component(ROOT_ID, ECSComponent.Type.NODE2D, lifecycle)

	assert_eq(ecs.get_node_lifecycle(ROOT_ID), lifecycle)
	assert_true(ecs.has_node_lifecycle(ROOT_ID))
	assert_null(ecs.get_node_lifecycle(POSITION_ID))
	assert_false(ecs.has_node_lifecycle(POSITION_ID))
	assert_eq(ecs.get_component_lifecycle(ROOT_ID), lifecycle)
	lifecycle.dispose()

func test_generic_lifecycle_entries_win_and_node_fallback_fills_missing() -> void:
	var ecs: ECSManager = ECSManager.new()
	var strategy: PrecedenceLifecycleRegistryStrategy = (
		PrecedenceLifecycleRegistryStrategy.new()
	)
	var generic_lifecycle: RecordingLifecycle = RecordingLifecycle.new()
	var legacy_lifecycle: RecordingLifecycle = RecordingLifecycle.new()
	strategy.generic_lifecycle = generic_lifecycle
	strategy.legacy_lifecycle = legacy_lifecycle

	strategy.apply_to(ecs)

	assert_eq(ecs.get_component_lifecycle(ROOT_ID), generic_lifecycle)
	assert_eq(ecs.get_component_lifecycle(CHILD_ID), legacy_lifecycle)
	assert_eq(ecs.get_node_lifecycle(CHILD_ID), legacy_lifecycle)
	generic_lifecycle.dispose()
	legacy_lifecycle.dispose()

func test_reentrant_structural_mutation_inside_hook_is_rejected() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: ReentrantLifecycle = ReentrantLifecycle.new()
	lifecycle.component_to_add = HEALTH_ID
	ecs.register_component(HEALTH_ID, ECSComponent.Type.PACKED_INT32)
	ecs.register_component(ROOT_ID, ECSComponent.Type.NODE2D, lifecycle)

	var entity_id: int = ecs.create_entity([ROOT_ID])

	assert_false(ecs.has_component(entity_id, HEALTH_ID))
	assert_push_error("not allowed inside a component lifecycle hook")
	ecs.destroy_entity(entity_id)
	lifecycle.dispose()

func test_packed_scene_lifecycle_instantiates_attaches_and_frees_root() -> void:
	var world: Node = add_child_autofree(Node.new())
	var ecs: ECSManager = ECSManager.new()
	ecs.set_world(world)
	var lifecycle: ECSPackedSceneNodeLifecycle = ECSPackedSceneNodeLifecycle.new()
	lifecycle.scene = _make_visual_scene()
	lifecycle.release_mode = ECSPackedSceneNodeLifecycle.ReleaseMode.FREE
	ecs.register_component(ROOT_ID, ECSComponent.Type.NODE2D, lifecycle)

	var entity_id: int = ecs.create_entity([ROOT_ID])
	var node: Node = _node_value(ecs, entity_id, ROOT_ID)

	assert_not_null(node)
	assert_eq(node.get_parent(), world)
	assert_not_null(node.get_node_or_null("AnimationPlayer"))
	ecs.destroy_entity(entity_id)
	assert_false(is_instance_valid(node))

func test_packed_scene_lifecycle_missing_scene_is_degraded_null_member() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: ECSPackedSceneNodeLifecycle = ECSPackedSceneNodeLifecycle.new()
	ecs.register_component(ROOT_ID, ECSComponent.Type.NODE2D, lifecycle)

	var entity_id: int = ecs.create_entity([ROOT_ID])

	assert_true(ecs.has_component(entity_id, ROOT_ID))
	assert_null(_node_value(ecs, entity_id, ROOT_ID))
	assert_push_error("scene is not set")
	ecs.destroy_entity(entity_id)

func test_packed_scene_lifecycle_adopts_supplied_node_without_instantiating() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: ECSPackedSceneNodeLifecycle = ECSPackedSceneNodeLifecycle.new()
	lifecycle.release_mode = ECSPackedSceneNodeLifecycle.ReleaseMode.FREE
	_register_position(ecs)
	ecs.register_component(ROOT_ID, ECSComponent.Type.NODE2D, lifecycle)
	var entity_id: int = ecs.create_entity([POSITION_ID])
	var supplied: Node2D = Node2D.new()

	ecs.add_component(entity_id, ROOT_ID, supplied)

	assert_eq(_node_value(ecs, entity_id, ROOT_ID), supplied)
	ecs.destroy_entity(entity_id)
	assert_false(is_instance_valid(supplied))

func test_pool_lifecycle_acquires_attaches_releases_and_reuses_hierarchy() -> void:
	var world: Node = add_child_autofree(Node.new())
	var ecs: ECSManager = ECSManager.new()
	ecs.set_world(world)
	var pool: ECSNodePool = ECSNodePool.new()
	pool.node_scene = _make_visual_scene()
	var lifecycle: ECSNodePoolLifecycle = ECSNodePoolLifecycle.new()
	lifecycle.node_pool = pool
	ecs.register_component(ROOT_ID, ECSComponent.Type.NODE2D, lifecycle)

	var first_entity: int = ecs.create_entity([ROOT_ID])
	var first_node: Node = _node_value(ecs, first_entity, ROOT_ID)
	var first_child: Node = first_node.get_node_or_null("AnimationPlayer")
	assert_eq(first_node.get_parent(), world)
	assert_eq(pool.available_count(), 0)

	ecs.destroy_entity(first_entity)
	assert_eq(pool.available_count(), 1)
	assert_null(first_node.get_parent())
	assert_not_null(first_node.get_node_or_null("AnimationPlayer"))

	var second_entity: int = ecs.create_entity([ROOT_ID])
	var second_node: Node = _node_value(ecs, second_entity, ROOT_ID)
	assert_eq(second_node, first_node)
	assert_eq(second_node.get_node_or_null("AnimationPlayer"), first_child)
	assert_eq(second_node.get_parent(), world)
	ecs.destroy_entity(second_entity)
	pool.clear()

func test_simple_pool_acquire_does_not_attach_and_release_detaches_root() -> void:
	var world: Node = add_child_autofree(Node.new())
	var pool: ECSNodePool = ECSNodePool.new()
	pool.node_scene = _make_visual_scene()

	var node: Node = pool.acquire()
	assert_null(node.get_parent())
	world.add_child(node)
	pool.release(node)

	assert_null(node.get_parent())
	assert_eq(pool.available_count(), 1)
	assert_eq(pool.acquire(), node)
	pool.release(node)
	pool.clear()

func test_ordered_late_add_resolves_child_node_path_in_same_command_buffer() -> void:
	var world: Node = add_child_autofree(Node.new())
	var ecs: ECSManager = ECSManager.new()
	ecs.set_world(world)
	_register_position(ecs)
	var root_lifecycle: ECSPackedSceneNodeLifecycle = ECSPackedSceneNodeLifecycle.new()
	root_lifecycle.scene = _make_visual_scene()
	root_lifecycle.release_mode = ECSPackedSceneNodeLifecycle.ReleaseMode.FREE
	var child_lifecycle: CountingPathLifecycle = CountingPathLifecycle.new()
	child_lifecycle.root_component_id = ROOT_ID
	child_lifecycle.child_path = NodePath("AnimationPlayer")
	ecs.register_component(ROOT_ID, ECSComponent.Type.NODE2D, root_lifecycle)
	ecs.register_component(CHILD_ID, ECSComponent.Type.ANIMATION_PLAYER, child_lifecycle)
	var buf: ECSCommandBuffer = ECSCommandBuffer.new(ecs)

	var temp_id: int = buf.create_entity([POSITION_ID])
	buf.add_component(temp_id, ROOT_ID)
	buf.add_component(temp_id, CHILD_ID)
	buf.execute()
	var entity_ids: PackedInt64Array = ECSQueryBuilder.new() \
		.with_component(POSITION_ID).build(ecs).get_entity_ids()
	assert_eq(entity_ids.size(), 1)
	var entity_id: int = entity_ids[0]

	assert_ne(entity_id, 0)
	var root: Node = _node_value(ecs, entity_id, ROOT_ID)
	var child: Node = _node_value(ecs, entity_id, CHILD_ID)
	assert_not_null(root)
	assert_eq(child, root.get_node_or_null("AnimationPlayer"))
	ecs.destroy_entity(entity_id)
	assert_eq(child_lifecycle.destroy_count, 1)
	assert_false(is_instance_valid(root))

func test_node_path_missing_root_returns_null_and_reports_error() -> void:
	var ecs: ECSManager = ECSManager.new()
	_register_position(ecs)
	ecs.register_component(ROOT_ID, ECSComponent.Type.NODE2D)
	var child_lifecycle: ECSNodePathLifecycle = ECSNodePathLifecycle.new()
	child_lifecycle.root_component_id = ROOT_ID
	child_lifecycle.child_path = NodePath("AnimationPlayer")
	ecs.register_component(CHILD_ID, ECSComponent.Type.ANIMATION_PLAYER, child_lifecycle)
	var entity_id: int = ecs.create_entity([POSITION_ID])

	ecs.add_component(entity_id, CHILD_ID)

	assert_true(ecs.has_component(entity_id, CHILD_ID))
	assert_null(_node_value(ecs, entity_id, CHILD_ID))
	assert_push_error("root node is unavailable")
	ecs.destroy_entity(entity_id)

func test_node_path_missing_child_returns_null_and_reports_error() -> void:
	var world: Node = add_child_autofree(Node.new())
	var ecs: ECSManager = ECSManager.new()
	ecs.set_world(world)
	_register_position(ecs)
	var root_lifecycle: ECSPackedSceneNodeLifecycle = ECSPackedSceneNodeLifecycle.new()
	root_lifecycle.scene = _make_visual_scene(false)
	root_lifecycle.release_mode = ECSPackedSceneNodeLifecycle.ReleaseMode.FREE
	var child_lifecycle: ECSNodePathLifecycle = ECSNodePathLifecycle.new()
	child_lifecycle.root_component_id = ROOT_ID
	child_lifecycle.child_path = NodePath("AnimationPlayer")
	ecs.register_component(ROOT_ID, ECSComponent.Type.NODE2D, root_lifecycle)
	ecs.register_component(CHILD_ID, ECSComponent.Type.ANIMATION_PLAYER, child_lifecycle)
	var entity_id: int = ecs.create_entity([POSITION_ID])

	ecs.add_component(entity_id, ROOT_ID)
	ecs.add_component(entity_id, CHILD_ID)

	assert_null(_node_value(ecs, entity_id, CHILD_ID))
	assert_push_error("node not found at path")
	ecs.destroy_entity(entity_id)

func test_node_path_optional_missing_child_returns_null_without_error() -> void:
	var world: Node = add_child_autofree(Node.new())
	var ecs: ECSManager = ECSManager.new()
	ecs.set_world(world)
	_register_position(ecs)
	var root_lifecycle: ECSPackedSceneNodeLifecycle = ECSPackedSceneNodeLifecycle.new()
	root_lifecycle.scene = _make_visual_scene(false)
	root_lifecycle.release_mode = ECSPackedSceneNodeLifecycle.ReleaseMode.FREE
	var child_lifecycle: ECSNodePathLifecycle = ECSNodePathLifecycle.new()
	child_lifecycle.root_component_id = ROOT_ID
	child_lifecycle.child_path = NodePath("Missing")
	child_lifecycle.required = false
	ecs.register_component(ROOT_ID, ECSComponent.Type.NODE2D, root_lifecycle)
	ecs.register_component(CHILD_ID, ECSComponent.Type.ANIMATION_PLAYER, child_lifecycle)
	var entity_id: int = ecs.create_entity([POSITION_ID])

	ecs.add_component(entity_id, ROOT_ID)
	ecs.add_component(entity_id, CHILD_ID)

	assert_true(ecs.has_component(entity_id, CHILD_ID))
	assert_null(_node_value(ecs, entity_id, CHILD_ID))
	ecs.destroy_entity(entity_id)

func test_data_first_late_add_selects_dynamic_scene_per_entity() -> void:
	var ecs: ECSManager = ECSManager.new()
	ecs.register_component(SCENE_ID, ECSComponent.Type.INT)
	var lifecycle: SceneSelectingLifecycle = SceneSelectingLifecycle.new()
	lifecycle.scene_id_component = SCENE_ID
	lifecycle.scenes = {
		1: _make_named_scene("OrcVisual"),
		2: _make_named_scene("ElfVisual"),
	}
	ecs.register_component(ROOT_ID, ECSComponent.Type.NODE2D, lifecycle)
	var buf: ECSCommandBuffer = ECSCommandBuffer.new(ecs)

	var temp_id: int = buf.create_entity([SCENE_ID])
	buf.set_component(temp_id, SCENE_ID, 2)
	buf.add_component(temp_id, ROOT_ID)
	buf.execute()
	var entity_id: int = (
		ECSQueryBuilder.new().with_component(ROOT_ID).build(ecs).get_entity_ids()[0]
	)

	assert_eq(lifecycle.create_count, 1)
	assert_eq(_node_value(ecs, entity_id, ROOT_ID).name, "ElfVisual")
	ecs.destroy_entity(entity_id)

func test_data_first_ordering_preserves_set_value_at_lifecycle_boundary() -> void:
	var ecs: ECSManager = ECSManager.new()
	ecs.register_component(SCENE_ID, ECSComponent.Type.INT)
	var lifecycle: SceneSelectingLifecycle = SceneSelectingLifecycle.new()
	lifecycle.scene_id_component = SCENE_ID
	lifecycle.scenes = {
		1: _make_named_scene("OrcVisual"),
		2: _make_named_scene("ElfVisual"),
	}
	ecs.register_component(ROOT_ID, ECSComponent.Type.NODE2D, lifecycle)
	var buf: ECSCommandBuffer = ECSCommandBuffer.new(ecs)

	var temp_id: int = buf.create_entity([SCENE_ID])
	buf.set_component(temp_id, SCENE_ID, 1)
	buf.add_component(temp_id, ROOT_ID)
	buf.set_component(temp_id, SCENE_ID, 2)
	buf.execute()
	var entity_id: int = (
		ECSQueryBuilder.new().with_component(ROOT_ID).build(ecs).get_entity_ids()[0]
	)

	assert_eq(lifecycle.create_count, 1)
	assert_eq(lifecycle.observed_scene_ids, [1])
	assert_eq(_node_value(ecs, entity_id, ROOT_ID).name, "OrcVisual")
	assert_eq(ecs.get_component_value(entity_id, SCENE_ID), 2)
	ecs.destroy_entity(entity_id)

func test_timer_storage_accepts_correct_node_subclass() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: RecordingLifecycle = RecordingLifecycle.new()
	lifecycle.node_type = &"Timer"
	ecs.register_component(TIMER_ID, ECSComponent.Type.TIMER, lifecycle)

	var entity_id: int = ecs.create_entity([TIMER_ID])
	var value: Variant = ecs.get_component_value(entity_id, TIMER_ID)

	assert_true(value is Timer)
	ecs.destroy_entity(entity_id)
	lifecycle.dispose()

func test_timer_storage_rejects_wrong_node_subclass() -> void:
	var ecs: ECSManager = ECSManager.new()
	var lifecycle: RecordingLifecycle = RecordingLifecycle.new()
	lifecycle.node_type = &"Node2D"
	ecs.register_component(TIMER_ID, ECSComponent.Type.TIMER, lifecycle)

	var entity_id: int = ecs.create_entity([TIMER_ID])

	assert_null(ecs.get_component_value(entity_id, TIMER_ID))
	assert_engine_error_count(1)
	ecs.destroy_entity(entity_id)
	lifecycle.dispose()
