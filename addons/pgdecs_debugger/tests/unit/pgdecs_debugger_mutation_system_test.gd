extends GutTest
class_name PGDECSDebuggerMutationSystemTest

const MutationSystem = preload(
	"res://addons/pgdecs_debugger/runtime/pgdecs_debugger_mutation_system.gd"
)
const MockRegistry = preload(
	"res://addons/pgdecs/ecs/tests/support/ecs_test_mock_component_registry_strategy.gd"
)
const DebugWorldScript = preload("res://addons/pgdecs_debugger/runtime/pgdecs_debug_world.gd")
const DebugSystemRunner = preload(
	"res://addons/pgdecs_debugger/runtime/pgdecs_debug_system_runner.gd"
)

const POSITION_ID: int = 1
const HEALTH_ID: int = 2
const NAME_ID: int = 3
const TARGET_RESOURCE_ID: int = 4
const UNMANAGED_NODE_ID: int = 5
const MANAGED_NODE_ID: int = 6
const TAG_ID: int = 100

class AdoptNodeLifecycle extends ECSNodeLifecycle:
	var initial_values: Array[Node] = []
	var create_count: int = 0
	var destroy_count: int = 0

	func on_create(
		_ctx: ECSNodeLifecycleContext,
		initial_value: Node
	) -> Node:
		create_count += 1
		initial_values.append(initial_value)
		return initial_value

	func on_destroy(
		_ctx: ECSNodeLifecycleContext,
		_value: Node
	) -> void:
		destroy_count += 1

class OrderProbeNodeLifecycle extends ECSNodeLifecycle:
	var observed_positions: Array[Vector2] = []

	func on_create(
		ctx: ECSNodeLifecycleContext,
		initial_value: Node
	) -> Node:
		var observed_position: Vector2 = ctx.ecs.get_component_value(ctx.entity_id, POSITION_ID)
		observed_positions.append(observed_position)
		return initial_value

class PositionChunkSystem extends ECSSystemChunkBase:
	func build_query() -> ECSQuery:
		return ECSQueryBuilder.new() \
			.with_component(POSITION_ID) \
			.without_component(TAG_ID) \
			.build(get_ecs_manager())

	func process_chunk(_chunk: ECSQueryChunk, _delta: float) -> void:
		pass

class QueryBackedCountSystem extends ECSSystemBase:
	var query: ECSQuery
	var update_count: int = 0

	func _init(ecs_manager: ECSManager) -> void:
		super._init(ecs_manager)
		query = ECSQueryBuilder.new().with_component(POSITION_ID).build(ecs_manager)

	func get_query() -> ECSQuery:
		return query

	func process_system(_delta: float) -> void:
		update_count += 1


func _make_world(system_groups: Array[ECSSystemGroupConfig] = []) -> ECSWorld:
	var registry: ECSTestMockComponentRegistryStrategy = MockRegistry.new()
	registry.components_to_register = {
		POSITION_ID: ECSComponent.Type.PACKED_VECTOR2,
		HEALTH_ID: ECSComponent.Type.INT,
		NAME_ID: ECSComponent.Type.PACKED_STRING,
		TARGET_RESOURCE_ID: ECSComponent.Type.RESOURCE,
	}
	registry.tags_to_register = [TAG_ID]
	var profile := ECSWorldProfile.new()
	profile.component_registry_strategy = registry
	profile.system_groups = system_groups
	var world := ECSWorld.new()
	world.profile = profile
	add_child_autofree(world)
	return world


func _make_custom_world(
	components: Dictionary,
	tags: Array = [],
	lifecycles: Dictionary = {},
	system_groups: Array[ECSSystemGroupConfig] = []
) -> ECSWorld:
	return _make_custom_world_impl(components, tags, lifecycles, system_groups, false)


func _make_custom_debug_world(
	components: Dictionary,
	tags: Array = [],
	lifecycles: Dictionary = {},
	system_groups: Array[ECSSystemGroupConfig] = []
) -> ECSWorld:
	return _make_custom_world_impl(components, tags, lifecycles, system_groups, true)


func _make_custom_world_impl(
	components: Dictionary,
	tags: Array,
	lifecycles: Dictionary,
	system_groups: Array[ECSSystemGroupConfig],
	debug_world: bool
) -> ECSWorld:
	var registry: ECSTestMockComponentRegistryStrategy = MockRegistry.new()
	for component_id_variant in components.keys():
		registry.components_to_register[int(component_id_variant)] = components[component_id_variant]
	for tag_id_variant in tags:
		registry.tags_to_register.append(int(tag_id_variant))
	for lifecycle_id_variant in lifecycles.keys():
		registry.node_lifecycles_to_register[int(lifecycle_id_variant)] = lifecycles[lifecycle_id_variant]
	var profile := ECSWorldProfile.new()
	profile.component_registry_strategy = registry
	profile.system_groups = system_groups
	var world: ECSWorld
	if debug_world:
		world = DebugWorldScript.new()
	else:
		world = ECSWorld.new()
	world.profile = profile
	add_child_autofree(world)
	return world


func _group_config(
	group: StringName, hook: ECSSystemGroupConfig.ProcessHook, order: int
) -> ECSSystemGroupConfig:
	var config := ECSSystemGroupConfig.new()
	config.group = group
	config.process_hook = hook
	config.execution_order = order
	return config


func _make_system(world: ECSWorld) -> ECSSystemBase:
	var registry: ECSTestMockComponentRegistryStrategy = world.profile.component_registry_strategy
	var system = MutationSystem.new(world.get_ecs_manager())
	system.configure_schema(
		world.get_instance_id(),
		registry.get_components(),
		registry.get_tags(),
		ECSSystemRunGroups.FRAME,
		world.get_system_runner()
	)
	world.get_system_runner().add_system(system, ECSSystemRunGroups.FRAME)
	return system


func _submit(system, entity_id: int, operations: Array, request_id: int = 1) -> Dictionary:
	return system.submit_batch({
		"request_id": request_id,
		"entity_id": entity_id,
		"operations": operations,
	})


func _collect_results(system) -> Array:
	var results: Array = []
	system.batch_completed.connect(func(result: Dictionary) -> void:
		results.append(result)
	)
	return results


func _tick(world: ECSWorld, count: int = 1) -> void:
	for i in range(count):
		world.get_system_runner().run_group(ECSSystemRunGroups.FRAME, 0.016)


func test_add_component_then_set_value_in_one_batch_commits_on_next_tick() -> void:
	var world: ECSWorld = _make_world()
	var manager: ECSManager = world.get_ecs_manager()
	var entity_id: int = manager.create_entity([POSITION_ID])
	var system = _make_system(world)
	var results: Array = _collect_results(system)
	var submit: Dictionary = _submit(system, entity_id, [
		{"op": "add", "component_id": HEALTH_ID},
		{"op": "set", "component_id": HEALTH_ID, "value": 42},
	])
	assert_true(bool(submit.get("ok", false)), str(submit.get("error", "")))

	_tick(world)
	assert_true(manager.has_component(entity_id, HEALTH_ID))
	var health: ECSComponentBaseArray = manager.get_component_array(HEALTH_ID)
	assert_eq(health.call("get_component", entity_id), 42)
	assert_eq(results.size(), 0, "commit is reported only after the runner had a flush opportunity")

	_tick(world)
	assert_eq(results.size(), 1)
	assert_true(bool(results[0].get("ok", false)))
	assert_eq(str((results[0]["payload"] as Dictionary).get("status", "")), "committed")


func test_remove_component_and_tag() -> void:
	var world: ECSWorld = _make_world()
	var manager: ECSManager = world.get_ecs_manager()
	var entity_id: int = manager.create_entity([POSITION_ID, HEALTH_ID, TAG_ID])
	var system = _make_system(world)
	var results: Array = _collect_results(system)
	assert_true(bool(_submit(system, entity_id, [
		{"op": "remove", "component_id": HEALTH_ID},
		{"op": "remove", "component_id": TAG_ID},
	]).get("ok", false)))
	_tick(world)
	assert_false(manager.has_component(entity_id, HEALTH_ID))
	assert_false(manager.has_component(entity_id, TAG_ID))
	assert_true(manager.is_alive(entity_id))
	_tick(world)
	assert_eq(results.size(), 1)
	assert_true(bool(results[0].get("ok", false)))


func test_add_existing_component_is_strict_error() -> void:
	var world: ECSWorld = _make_world()
	var manager: ECSManager = world.get_ecs_manager()
	var entity_id: int = manager.create_entity([POSITION_ID])
	var system = _make_system(world)
	var results: Array = _collect_results(system)
	assert_true(bool(_submit(system, entity_id, [
		{"op": "add", "component_id": POSITION_ID},
	]).get("ok", false)))
	_tick(world)
	assert_eq(results.size(), 1)
	assert_false(bool(results[0].get("ok", true)))
	assert_true(str(results[0].get("error", "")).contains("add existing"))


func test_remove_missing_component_is_strict_error() -> void:
	var world: ECSWorld = _make_world()
	var manager: ECSManager = world.get_ecs_manager()
	var entity_id: int = manager.create_entity([POSITION_ID])
	var system = _make_system(world)
	var results: Array = _collect_results(system)
	assert_true(bool(_submit(system, entity_id, [
		{"op": "remove", "component_id": HEALTH_ID},
	]).get("ok", false)))
	_tick(world)
	assert_eq(results.size(), 1)
	assert_false(bool(results[0].get("ok", true)))
	assert_true(str(results[0].get("error", "")).contains("remove missing"))


func test_replacement_add_is_enqueued_before_final_remove() -> void:
	var world: ECSWorld = _make_world()
	var manager: ECSManager = world.get_ecs_manager()
	var entity_id: int = manager.create_entity([POSITION_ID])
	var system = _make_system(world)
	assert_true(bool(_submit(system, entity_id, [
		{"op": "remove", "component_id": POSITION_ID},
		{"op": "add", "component_id": HEALTH_ID},
		{"op": "set", "component_id": HEALTH_ID, "value": 7},
	]).get("ok", false)))
	_tick(world)
	assert_true(manager.is_alive(entity_id), "temporary empty composition must not destroy the entity")
	assert_false(manager.has_component(entity_id, POSITION_ID))
	assert_true(manager.has_component(entity_id, HEALTH_ID))
	var health: ECSComponentBaseArray = manager.get_component_array(HEALTH_ID)
	assert_eq(health.call("get_component", entity_id), 7)


func test_dead_entity_is_strict_error_at_execution_time() -> void:
	var world: ECSWorld = _make_world()
	var manager: ECSManager = world.get_ecs_manager()
	var entity_id: int = manager.create_entity([POSITION_ID])
	var system = _make_system(world)
	var results: Array = _collect_results(system)
	assert_true(bool(_submit(system, entity_id, [
		{"op": "set", "component_id": POSITION_ID, "value": Vector2(2, 3)},
	]).get("ok", false)))
	manager.destroy_entity(entity_id)
	_tick(world)
	assert_eq(results.size(), 1)
	assert_false(bool(results[0].get("ok", true)))
	assert_true(str(results[0].get("error", "")).contains("Entity is dead"))


func test_conflicting_add_remove_is_rejected() -> void:
	var world: ECSWorld = _make_world()
	var manager: ECSManager = world.get_ecs_manager()
	var entity_id: int = manager.create_entity([POSITION_ID])
	var system = _make_system(world)
	var results: Array = _collect_results(system)
	assert_true(bool(_submit(system, entity_id, [
		{"op": "add", "component_id": HEALTH_ID},
		{"op": "remove", "component_id": HEALTH_ID},
	]).get("ok", false)))
	_tick(world)
	assert_eq(results.size(), 1)
	assert_false(bool(results[0].get("ok", true)))
	assert_true(str(results[0].get("error", "")).contains("Conflicting add/remove"))


func test_reference_object_set_is_rejected() -> void:
	var world: ECSWorld = _make_world()
	var manager: ECSManager = world.get_ecs_manager()
	var entity_id: int = manager.create_entity([POSITION_ID, TARGET_RESOURCE_ID])
	var system = _make_system(world)
	var results: Array = _collect_results(system)
	assert_true(bool(_submit(system, entity_id, [
		{"op": "set", "component_id": TARGET_RESOURCE_ID, "value": Resource.new()},
	]).get("ok", false)))
	_tick(world)
	assert_eq(results.size(), 1)
	assert_false(bool(results[0].get("ok", true)))
	assert_true(str(results[0].get("error", "")).contains("read-only"))


func test_only_one_pending_batch_per_entity() -> void:
	var world: ECSWorld = _make_world()
	var manager: ECSManager = world.get_ecs_manager()
	var entity_id: int = manager.create_entity([POSITION_ID])
	var system = _make_system(world)
	assert_true(bool(_submit(system, entity_id, [
		{"op": "set", "component_id": POSITION_ID, "value": Vector2(1, 1)},
	], 1).get("ok", false)))
	var second: Dictionary = _submit(system, entity_id, [
		{"op": "set", "component_id": POSITION_ID, "value": Vector2(2, 2)},
	], 2)
	assert_false(bool(second.get("ok", true)))
	assert_true(str(second.get("error", "")).contains("already pending"))
	_tick(world)
	var during_flush: Dictionary = _submit(system, entity_id, [
		{"op": "set", "component_id": POSITION_ID, "value": Vector2(3, 3)},
	], 3)
	assert_false(bool(during_flush.get("ok", true)))
	assert_true(str(during_flush.get("error", "")).contains("already pending"))


func test_final_component_removal_commits_with_destruction_warning() -> void:
	var world: ECSWorld = _make_world()
	var manager: ECSManager = world.get_ecs_manager()
	var entity_id: int = manager.create_entity([POSITION_ID])
	var system = _make_system(world)
	var results: Array = _collect_results(system)
	assert_true(bool(system.submit_batch({
		"request_id": 1,
		"entity_id": entity_id,
		"operations": [
			{"op": "remove", "component_id": POSITION_ID},
		],
		"allow_implicit_destroy": true,
	}).get("ok", false)))
	_tick(world)
	assert_false(manager.is_alive(entity_id), "empty pgdecs entities are impossible")
	_tick(world)
	assert_eq(results.size(), 1)
	assert_true(bool(results[0].get("ok", false)))
	var warnings: Array = (results[0]["payload"] as Dictionary).get("warnings", [])
	assert_eq(warnings.size(), 1)
	assert_true(str(warnings[0]).contains("implicitly destroys the entity"))


func test_unregistered_id_is_strict_error() -> void:
	var world: ECSWorld = _make_world()
	var manager: ECSManager = world.get_ecs_manager()
	var entity_id: int = manager.create_entity([POSITION_ID])
	var system = _make_system(world)
	var results: Array = _collect_results(system)
	assert_true(bool(_submit(system, entity_id, [
		{"op": "add", "component_id": 999},
	]).get("ok", false)))
	_tick(world)
	assert_eq(results.size(), 1)
	assert_false(bool(results[0].get("ok", true)))
	assert_true(str(results[0].get("error", "")).contains("Unregistered component/tag id"))


func test_tag_set_is_rejected() -> void:
	var world: ECSWorld = _make_world()
	var manager: ECSManager = world.get_ecs_manager()
	var entity_id: int = manager.create_entity([POSITION_ID, TAG_ID])
	var system = _make_system(world)
	var results: Array = _collect_results(system)
	assert_true(bool(_submit(system, entity_id, [
		{"op": "set", "component_id": TAG_ID, "value": true},
	]).get("ok", false)))
	_tick(world)
	assert_eq(results.size(), 1)
	assert_false(bool(results[0].get("ok", true)))
	assert_true(str(results[0].get("error", "")).contains("Tags cannot have set-value"))


func test_duplicate_set_is_rejected_but_set_before_add_uses_canonical_order() -> void:
	var world: ECSWorld = _make_world()
	var manager: ECSManager = world.get_ecs_manager()
	var entity_id: int = manager.create_entity([POSITION_ID])
	var system = _make_system(world)
	var duplicate_results: Array = _collect_results(system)
	assert_true(bool(_submit(system, entity_id, [
		{"op": "set", "component_id": POSITION_ID, "value": Vector2(1, 1)},
		{"op": "set", "component_id": POSITION_ID, "value": Vector2(2, 2)},
	], 1).get("ok", false)))
	_tick(world)
	assert_eq(duplicate_results.size(), 1)
	assert_false(bool(duplicate_results[0].get("ok", true)))
	assert_true(str(duplicate_results[0].get("error", "")).contains("At most one set"))

	assert_true(bool(_submit(system, entity_id, [
		{"op": "set", "component_id": HEALTH_ID, "value": 10},
		{"op": "add", "component_id": HEALTH_ID},
	], 2).get("ok", false)))
	_tick(world)
	assert_true(manager.has_component(entity_id, HEALTH_ID))
	var health: ECSComponentBaseArray = manager.get_component_array(HEALTH_ID)
	assert_eq(health.call("get_component", entity_id), 10)
	_tick(world)
	assert_eq(duplicate_results.size(), 2)
	assert_true(bool(duplicate_results[1].get("ok", false)))


func test_runtime_variant_type_validation_rejects_wrong_set_type() -> void:
	var world: ECSWorld = _make_world()
	var manager: ECSManager = world.get_ecs_manager()
	var entity_id: int = manager.create_entity([POSITION_ID, HEALTH_ID])
	var system = _make_system(world)
	var results: Array = _collect_results(system)
	assert_true(bool(_submit(system, entity_id, [
		{"op": "set", "component_id": HEALTH_ID, "value": 1.5},
	]).get("ok", false)))
	_tick(world)
	assert_eq(results.size(), 1)
	assert_false(bool(results[0].get("ok", true)))
	assert_true(str(results[0].get("error", "")).contains("does not match"))


func test_commit_is_not_reported_while_command_buffer_is_unflushed() -> void:
	var world: ECSWorld = _make_world()
	var manager: ECSManager = world.get_ecs_manager()
	var entity_id: int = manager.create_entity([POSITION_ID])
	var system = _make_system(world)
	var results: Array = _collect_results(system)
	assert_true(bool(_submit(system, entity_id, [
		{"op": "set", "component_id": POSITION_ID, "value": Vector2(8, 9)},
	]).get("ok", false)))
	system.process_system(0.016)
	assert_true(system.get_command_buffer().has_pending_commands())
	system.process_system(0.016)
	assert_eq(results.size(), 0, "manual process_system without runner flush must not report commit")
	_tick(world)
	assert_eq(results.size(), 0, "the first runner tick performs the missing flush")
	_tick(world)
	assert_eq(results.size(), 1)
	assert_true(bool(results[0].get("ok", false)))


func test_probe_lazily_attaches_mutation_system_to_frame_group() -> void:
	var world: ECSWorld = _make_world()
	var probe = add_child_autofree(
		load("res://addons/pgdecs_debugger/runtime/pgdecs_debugger_probe.gd").new()
	)
	var manager: ECSManager = world.get_ecs_manager()
	var entity_id: int = manager.create_entity([POSITION_ID])
	var result: Dictionary = probe.handle_apply_entity_mutation_request({
		"request_id": 99,
		"world_id": world.get_instance_id(),
		"entity_id": entity_id,
		"operations": [
			{"op": "set", "component_id": POSITION_ID, "value": Vector2(4, 5)},
		],
	})
	assert_true(bool(result.get("ok", false)), str(result.get("error", "")))
	assert_true(bool(result.get("async", false)))
	var frame_systems: Array[ECSSystemBase] = world.get_system_runner().get_systems_in_group(
		ECSSystemRunGroups.FRAME
	)
	var found: bool = false
	for system in frame_systems:
		if system.get_script() == MutationSystem:
			found = true
	assert_true(found, "mutation system should be attached to the scheduled frame group")
	_tick(world, 2)
	var positions: ECSComponentBaseArray = manager.get_component_array(POSITION_ID)
	assert_eq(positions.call("get_component", entity_id), Vector2(4, 5))


func _apply_probe_set(world: ECSWorld, probe, entity_id: int) -> Dictionary:
	return probe.handle_apply_entity_mutation_request({
		"request_id": 99,
		"world_id": world.get_instance_id(),
		"entity_id": entity_id,
		"operations": [
			{"op": "set", "component_id": POSITION_ID, "value": Vector2(4, 5)},
		],
	})


func _has_mutation_system_in_group(world: ECSWorld, group: StringName) -> bool:
	var systems: Array[ECSSystemBase] = world.get_system_runner().get_systems_in_group(group)
	for system in systems:
		if system.get_script() == MutationSystem:
			return true
	return false


func test_probe_falls_back_to_last_process_group_when_frame_is_missing() -> void:
	var world: ECSWorld = _make_world([
		_group_config(&"alpha", ECSSystemGroupConfig.ProcessHook.PROCESS, 0),
		_group_config(&"omega", ECSSystemGroupConfig.ProcessHook.PROCESS, 10),
	])
	var probe = add_child_autofree(
		load("res://addons/pgdecs_debugger/runtime/pgdecs_debugger_probe.gd").new()
	)
	var entity_id: int = world.get_ecs_manager().create_entity([POSITION_ID])
	var result: Dictionary = _apply_probe_set(world, probe, entity_id)
	assert_true(bool(result.get("ok", false)), str(result.get("error", "")))
	assert_true(_has_mutation_system_in_group(world, &"omega"))
	assert_false(_has_mutation_system_in_group(world, &"alpha"))


func test_probe_falls_back_to_last_physics_group_when_process_is_missing() -> void:
	var world: ECSWorld = _make_world([
		_group_config(&"physics_a", ECSSystemGroupConfig.ProcessHook.PHYSICS_PROCESS, 0),
		_group_config(&"physics_b", ECSSystemGroupConfig.ProcessHook.PHYSICS_PROCESS, 10),
	])
	var probe = add_child_autofree(
		load("res://addons/pgdecs_debugger/runtime/pgdecs_debugger_probe.gd").new()
	)
	var entity_id: int = world.get_ecs_manager().create_entity([POSITION_ID])
	var result: Dictionary = _apply_probe_set(world, probe, entity_id)
	assert_true(bool(result.get("ok", false)), str(result.get("error", "")))
	assert_true(_has_mutation_system_in_group(world, &"physics_b"))
	assert_false(_has_mutation_system_in_group(world, &"physics_a"))


func test_probe_rejects_manual_only_schedule_without_inventing_a_group() -> void:
	var world: ECSWorld = _make_world([
		_group_config(&"manual", ECSSystemGroupConfig.ProcessHook.MANUAL, 0),
	])
	var probe = add_child_autofree(
		load("res://addons/pgdecs_debugger/runtime/pgdecs_debugger_probe.gd").new()
	)
	var entity_id: int = world.get_ecs_manager().create_entity([POSITION_ID])
	var result: Dictionary = _apply_probe_set(world, probe, entity_id)
	assert_false(bool(result.get("ok", true)))
	assert_true(str(result.get("error", "")).contains("No ticking PROCESS or PHYSICS"))
	assert_false(_has_mutation_system_in_group(world, &"manual"))

func test_probe_create_and_destroy_requests_use_the_same_deferred_mutation_path() -> void:
	var world: ECSWorld = _make_world()
	var probe = add_child_autofree(
		load("res://addons/pgdecs_debugger/runtime/pgdecs_debugger_probe.gd").new()
	)
	var create_result: Dictionary = probe.handle_create_entity_request({
		"request_id": 100,
		"world_id": world.get_instance_id(),
		"components": [
			{"component_id": POSITION_ID, "has_value": true, "value": Vector2(5, 6)},
			{"component_id": TAG_ID},
		],
	})
	assert_true(bool(create_result.get("ok", false)), str(create_result.get("error", "")))
	assert_true(bool(create_result.get("async", false)))
	_tick(world)
	var query: ECSQuery = ECSQueryBuilder.new() \
		.with_component(POSITION_ID) \
		.with_component(TAG_ID) \
		.build(world.get_ecs_manager())
	var ids: PackedInt64Array = query.get_entity_ids()
	assert_eq(ids.size(), 1)
	var destroy_result: Dictionary = probe.handle_destroy_entity_request({
		"request_id": 101,
		"world_id": world.get_instance_id(),
		"entity_id": ids[0],
		"confirm_destroy": true,
	})
	assert_true(bool(destroy_result.get("ok", false)), str(destroy_result.get("error", "")))
	_tick(world)
	assert_false(world.get_ecs_manager().is_alive(ids[0]))


func test_create_entity_commits_composition_and_initial_values_without_reporting_real_id() -> void:
	var world: ECSWorld = _make_custom_world({
		POSITION_ID: ECSComponent.Type.PACKED_VECTOR2,
		HEALTH_ID: ECSComponent.Type.INT,
	}, [TAG_ID])
	var system = _make_system(world)
	var results: Array = _collect_results(system)
	var submit: Dictionary = system.submit_create_batch({
		"request_id": 41,
		"components": [
			{"component_id": POSITION_ID, "has_value": true, "value": Vector2(3, 4)},
			{"component_id": HEALTH_ID, "has_value": true, "value": 42},
			{"component_id": TAG_ID},
		],
	})
	assert_true(bool(submit.get("ok", false)), str(submit.get("error", "")))
	_tick(world)
	var query: ECSQuery = ECSQueryBuilder.new() \
		.with_component(POSITION_ID) \
		.with_component(HEALTH_ID) \
		.with_component(TAG_ID) \
		.build(world.get_ecs_manager())
	var ids: PackedInt64Array = query.get_entity_ids()
	assert_eq(ids.size(), 1)
	var positions: ECSComponentBaseArray = world.get_ecs_manager().get_component_array(POSITION_ID)
	var health: ECSComponentBaseArray = world.get_ecs_manager().get_component_array(HEALTH_ID)
	assert_eq(positions.call("get_component", ids[0]), Vector2(3, 4))
	assert_eq(health.call("get_component", ids[0]), 42)
	_tick(world)
	assert_eq(results.size(), 1)
	assert_true(bool(results[0].get("ok", false)))
	assert_eq(str((results[0]["payload"] as Dictionary).get("batch_kind", "")), "create_entity")
	assert_eq(int((results[0]["payload"] as Dictionary).get("entity_id", -1)), 0)


func test_create_entity_passes_managed_node_initial_value_atomically_when_possible() -> void:
	var lifecycle: AdoptNodeLifecycle = AdoptNodeLifecycle.new()
	var world: ECSWorld = _make_custom_world({
		POSITION_ID: ECSComponent.Type.PACKED_VECTOR2,
		MANAGED_NODE_ID: ECSComponent.Type.NODE2D,
	}, [TAG_ID], {MANAGED_NODE_ID: lifecycle})
	var visual: Node2D = Node2D.new()
	visual.name = "VisualRoot"
	world.add_child(visual)
	var system = _make_system(world)
	assert_true(bool(system.submit_create_batch({
		"request_id": 42,
		"components": [
			{"component_id": POSITION_ID},
			{"component_id": MANAGED_NODE_ID, "has_value": true, "value": "VisualRoot"},
		],
	}).get("ok", false)))
	_tick(world)
	assert_eq(lifecycle.create_count, 1)
	assert_eq(lifecycle.initial_values.size(), 1)
	assert_eq(lifecycle.initial_values[0], visual)
	_tick(world)


func test_create_entity_applies_initial_values_in_request_order_before_managed_hook() -> void:
	var lifecycle: OrderProbeNodeLifecycle = OrderProbeNodeLifecycle.new()
	var world: ECSWorld = _make_custom_world({
		POSITION_ID: ECSComponent.Type.PACKED_VECTOR2,
		MANAGED_NODE_ID: ECSComponent.Type.NODE2D,
	}, [], {MANAGED_NODE_ID: lifecycle})
	var visual: Node2D = Node2D.new()
	visual.name = "VisualRoot"
	world.add_child(visual)
	var system = _make_system(world)
	assert_true(bool(system.submit_create_batch({
		"request_id": 44,
		"components": [
			{"component_id": POSITION_ID, "has_value": true, "value": Vector2(7, 8)},
			{"component_id": MANAGED_NODE_ID, "has_value": true, "value": "VisualRoot"},
		],
	}).get("ok", false)))
	_tick(world)
	assert_eq(lifecycle.observed_positions.size(), 1)
	assert_eq(lifecycle.observed_positions[0], Vector2(7, 8))


func test_create_rejects_only_managed_initial_components_without_core_adopt() -> void:
	var lifecycle: AdoptNodeLifecycle = AdoptNodeLifecycle.new()
	var world: ECSWorld = _make_custom_world({
		MANAGED_NODE_ID: ECSComponent.Type.NODE2D,
	}, [], {MANAGED_NODE_ID: lifecycle})
	var visual: Node2D = Node2D.new()
	visual.name = "VisualRoot"
	world.add_child(visual)
	var system = _make_system(world)
	var results: Array = _collect_results(system)
	assert_true(bool(system.submit_create_batch({
		"request_id": 43,
		"components": [
			{"component_id": MANAGED_NODE_ID, "has_value": true, "value": "VisualRoot"},
		],
	}).get("ok", false)))
	_tick(world)
	assert_eq(results.size(), 1)
	assert_false(bool(results[0].get("ok", true)))
	assert_true(str(results[0].get("error", "")).contains("cannot safely consist"))


func test_unmanaged_node_reference_can_be_repointed_through_validated_node_path() -> void:
	var world: ECSWorld = _make_custom_world({
		POSITION_ID: ECSComponent.Type.PACKED_VECTOR2,
		UNMANAGED_NODE_ID: ECSComponent.Type.NODE2D,
	}, [TAG_ID])
	var target: Node2D = Node2D.new()
	target.name = "TargetVisual"
	world.add_child(target)
	var manager: ECSManager = world.get_ecs_manager()
	var entity_id: int = manager.create_entity([POSITION_ID, UNMANAGED_NODE_ID])
	var system = _make_system(world)
	var results: Array = _collect_results(system)
	assert_true(bool(_submit(system, entity_id, [
		{"op": "set", "component_id": UNMANAGED_NODE_ID, "value": str(target.get_path())},
	]).get("ok", false)))
	_tick(world)
	var nodes: ECSComponentBaseArray = manager.get_component_array(UNMANAGED_NODE_ID)
	assert_eq(nodes.call("get_component", entity_id), target)
	_tick(world)
	assert_eq(results.size(), 1)
	assert_true(bool(results[0].get("ok", false)))


func test_unmanaged_node_reference_rejects_missing_or_wrong_typed_path() -> void:
	var world: ECSWorld = _make_custom_world({
		POSITION_ID: ECSComponent.Type.PACKED_VECTOR2,
		UNMANAGED_NODE_ID: ECSComponent.Type.NODE2D,
	}, [TAG_ID])
	var wrong_type: Node = Node.new()
	wrong_type.name = "WrongType"
	world.add_child(wrong_type)
	var manager: ECSManager = world.get_ecs_manager()
	var entity_id: int = manager.create_entity([POSITION_ID, UNMANAGED_NODE_ID])
	var system = _make_system(world)
	var results: Array = _collect_results(system)
	assert_true(bool(_submit(system, entity_id, [
		{"op": "set", "component_id": UNMANAGED_NODE_ID, "value": "MissingPath"},
	], 1).get("ok", false)))
	_tick(world)
	assert_eq(results.size(), 1)
	assert_false(bool(results[0].get("ok", true)))
	assert_true(str(results[0].get("error", "")).contains("does not resolve"))
	assert_true(bool(_submit(system, entity_id, [
		{"op": "set", "component_id": UNMANAGED_NODE_ID, "value": "WrongType"},
	], 2).get("ok", false)))
	_tick(world)
	assert_eq(results.size(), 2)
	assert_false(bool(results[1].get("ok", true)))
	assert_true(str(results[1].get("error", "")).contains("does not match"))


func test_managed_node_reference_direct_set_is_rejected() -> void:
	var lifecycle: AdoptNodeLifecycle = AdoptNodeLifecycle.new()
	var world: ECSWorld = _make_custom_world({
		POSITION_ID: ECSComponent.Type.PACKED_VECTOR2,
		MANAGED_NODE_ID: ECSComponent.Type.NODE2D,
	}, [TAG_ID], {MANAGED_NODE_ID: lifecycle})
	var target: Node2D = Node2D.new()
	target.name = "TargetVisual"
	world.add_child(target)
	var manager: ECSManager = world.get_ecs_manager()
	var entity_id: int = manager.create_entity([POSITION_ID, MANAGED_NODE_ID])
	var system = _make_system(world)
	var results: Array = _collect_results(system)
	assert_true(bool(_submit(system, entity_id, [
		{"op": "set", "component_id": MANAGED_NODE_ID, "value": "TargetVisual"},
	]).get("ok", false)))
	_tick(world)
	assert_eq(results.size(), 1)
	assert_false(bool(results[0].get("ok", true)))
	assert_true(str(results[0].get("error", "")).contains("managed Node"))


func test_add_plus_set_passes_initial_value_to_managed_node_lifecycle() -> void:
	var lifecycle: AdoptNodeLifecycle = AdoptNodeLifecycle.new()
	var world: ECSWorld = _make_custom_world({
		POSITION_ID: ECSComponent.Type.PACKED_VECTOR2,
		MANAGED_NODE_ID: ECSComponent.Type.NODE2D,
	}, [TAG_ID], {MANAGED_NODE_ID: lifecycle})
	var target: Node2D = Node2D.new()
	target.name = "TargetVisual"
	world.add_child(target)
	var manager: ECSManager = world.get_ecs_manager()
	var entity_id: int = manager.create_entity([POSITION_ID])
	var system = _make_system(world)
	assert_true(bool(_submit(system, entity_id, [
		{"op": "set", "component_id": MANAGED_NODE_ID, "value": "TargetVisual"},
		{"op": "add", "component_id": MANAGED_NODE_ID},
	]).get("ok", false)))
	_tick(world)
	assert_eq(lifecycle.create_count, 1)
	assert_eq(lifecycle.initial_values[0], target)
	var nodes: ECSComponentBaseArray = manager.get_component_array(MANAGED_NODE_ID)
	assert_eq(nodes.call("get_component", entity_id), target)


func test_reference_removal_requires_explicit_bypass_confirmation() -> void:
	var world: ECSWorld = _make_custom_world({
		POSITION_ID: ECSComponent.Type.PACKED_VECTOR2,
		UNMANAGED_NODE_ID: ECSComponent.Type.NODE2D,
	}, [TAG_ID])
	var manager: ECSManager = world.get_ecs_manager()
	var entity_id: int = manager.create_entity([POSITION_ID, UNMANAGED_NODE_ID])
	var system = _make_system(world)
	var results: Array = _collect_results(system)
	assert_true(bool(_submit(system, entity_id, [
		{"op": "remove", "component_id": UNMANAGED_NODE_ID},
	], 1).get("ok", false)))
	_tick(world)
	assert_eq(results.size(), 1)
	assert_false(bool(results[0].get("ok", true)))
	assert_true(str(results[0].get("error", "")).contains("allow_reference_lifecycle_bypass"))
	assert_true(manager.has_component(entity_id, UNMANAGED_NODE_ID))
	assert_true(bool(system.submit_batch({
		"request_id": 2,
		"entity_id": entity_id,
		"operations": [
			{"op": "remove", "component_id": UNMANAGED_NODE_ID},
		],
		"allow_reference_lifecycle_bypass": true,
	}).get("ok", false)))
	_tick(world)
	assert_false(manager.has_component(entity_id, UNMANAGED_NODE_ID))
	assert_true(manager.is_alive(entity_id))


func test_implicit_destroy_requires_explicit_confirmation_flag() -> void:
	var world: ECSWorld = _make_world()
	var manager: ECSManager = world.get_ecs_manager()
	var entity_id: int = manager.create_entity([POSITION_ID])
	var system = _make_system(world)
	var results: Array = _collect_results(system)
	assert_true(bool(_submit(system, entity_id, [
		{"op": "remove", "component_id": POSITION_ID},
	]).get("ok", false)))
	_tick(world)
	assert_eq(results.size(), 1)
	assert_false(bool(results[0].get("ok", true)))
	assert_true(str(results[0].get("error", "")).contains("allow_implicit_destroy"))
	assert_true(manager.is_alive(entity_id))


func test_destroy_entity_requires_confirmation_and_warns_for_unmanaged_references() -> void:
	var world: ECSWorld = _make_custom_world({
		POSITION_ID: ECSComponent.Type.PACKED_VECTOR2,
		UNMANAGED_NODE_ID: ECSComponent.Type.NODE2D,
	}, [TAG_ID])
	var manager: ECSManager = world.get_ecs_manager()
	var entity_id: int = manager.create_entity([POSITION_ID, UNMANAGED_NODE_ID])
	var system = _make_system(world)
	var results: Array = _collect_results(system)
	assert_true(bool(system.submit_destroy_batch({
		"request_id": 50,
		"entity_id": entity_id,
	}).get("ok", false)))
	_tick(world)
	assert_eq(results.size(), 1)
	assert_false(bool(results[0].get("ok", true)))
	assert_true(str(results[0].get("error", "")).contains("explicit confirmation"))
	assert_true(manager.is_alive(entity_id))
	assert_true(bool(system.submit_destroy_batch({
		"request_id": 51,
		"entity_id": entity_id,
		"confirm_destroy": true,
	}).get("ok", false)))
	_tick(world)
	assert_false(manager.is_alive(entity_id))
	_tick(world)
	assert_eq(results.size(), 2)
	assert_true(bool(results[1].get("ok", false)))
	var warnings: Array = (results[1]["payload"] as Dictionary).get("warnings", [])
	assert_eq(warnings.size(), 1)
	assert_true(str(warnings[0]).contains("unmanaged reference"))


func test_destroy_entity_runs_managed_on_destroy_without_unmanaged_bypass_warning() -> void:
	var lifecycle: AdoptNodeLifecycle = AdoptNodeLifecycle.new()
	var world: ECSWorld = _make_custom_world({
		POSITION_ID: ECSComponent.Type.PACKED_VECTOR2,
		MANAGED_NODE_ID: ECSComponent.Type.NODE2D,
	}, [], {MANAGED_NODE_ID: lifecycle})
	var manager: ECSManager = world.get_ecs_manager()
	var entity_id: int = manager.create_entity([POSITION_ID, MANAGED_NODE_ID])
	assert_eq(lifecycle.create_count, 1)
	var system = _make_system(world)
	var results: Array = _collect_results(system)
	assert_true(bool(system.submit_destroy_batch({
		"request_id": 52,
		"entity_id": entity_id,
		"confirm_destroy": true,
	}).get("ok", false)))
	_tick(world)
	assert_false(manager.is_alive(entity_id))
	assert_eq(lifecycle.destroy_count, 1)
	_tick(world)
	assert_eq(results.size(), 1)
	assert_true(bool(results[0].get("ok", false)))
	var payload: Dictionary = results[0].get("payload", {})
	assert_eq(int(payload.get("managed_reference_count", 0)), 1)
	assert_eq(int(payload.get("unmanaged_reference_count", -1)), 0)
	assert_true((payload.get("warnings", []) as Array).is_empty())


func test_system_enabled_and_tracing_intents_apply_at_frame_end() -> void:
	var world: ECSWorld = _make_custom_debug_world({
		POSITION_ID: ECSComponent.Type.PACKED_VECTOR2,
	}, [TAG_ID])
	var count_system: QueryBackedCountSystem = QueryBackedCountSystem.new(world.get_ecs_manager())
	world.get_system_runner().add_system(count_system, ECSSystemRunGroups.FRAME)
	var debug_runner = world.get_system_runner() as DebugSystemRunner
	assert_not_null(debug_runner)
	assert_true(
		debug_runner.is_system_tracing_enabled(count_system),
		"debug runner traces systems by default"
	)
	var mutation_system = _make_system(world)
	var intent_results: Array = []
	mutation_system.system_intent_completed.connect(func(result: Dictionary) -> void:
		intent_results.append(result)
	)
	assert_true(bool(mutation_system.submit_system_intent(
		count_system, 60, false, null, "set_system_enabled"
	).get("ok", false)))
	assert_true(count_system.enabled, "intent must not mutate enabled in the editor/message tick")
	_tick(world)
	assert_false(count_system.enabled)
	assert_eq(
		count_system.update_count,
		1,
		"the earlier system still ran before frame-end intent application"
	)
	assert_eq(intent_results.size(), 1)
	_tick(world)
	assert_eq(count_system.update_count, 1)

	assert_true(bool(mutation_system.submit_system_intent(
		count_system, 61, true, false, "set_system_tracing"
	).get("ok", false)))
	_tick(world)
	assert_true(count_system.enabled)
	assert_false(debug_runner.is_system_tracing_enabled(count_system))
	_tick(world)
	assert_eq(count_system.update_count, 2)
	var untraced_rows: Array = debug_runner.consume_metrics_snapshot(count_system.get_instance_id())
	assert_eq(int((untraced_rows[0] as Dictionary).get("invocations", -1)), 0)

	assert_true(bool(mutation_system.submit_system_intent(
		count_system, 62, null, true, "set_system_tracing"
	).get("ok", false)))
	_tick(world)
	assert_true(debug_runner.is_system_tracing_enabled(count_system))
	_tick(world)
	var traced_rows: Array = debug_runner.consume_metrics_snapshot(count_system.get_instance_id())
	assert_eq(int((traced_rows[0] as Dictionary).get("invocations", -1)), 1)


func test_system_intent_fails_if_system_is_removed_before_deferred_application() -> void:
	var world: ECSWorld = _make_custom_world({
		POSITION_ID: ECSComponent.Type.PACKED_VECTOR2,
	}, [TAG_ID])
	var count_system: QueryBackedCountSystem = QueryBackedCountSystem.new(world.get_ecs_manager())
	world.get_system_runner().add_system(count_system, ECSSystemRunGroups.FRAME)
	var mutation_system = _make_system(world)
	var intent_results: Array = []
	mutation_system.system_intent_completed.connect(func(result: Dictionary) -> void:
		intent_results.append(result)
	)
	assert_true(bool(mutation_system.submit_system_intent(
		count_system, 62, false, null, "set_system_enabled"
	).get("ok", false)))
	world.get_system_runner().remove_system(count_system)
	_tick(world)
	assert_eq(intent_results.size(), 1)
	assert_false(bool(intent_results[0].get("ok", true)))
	assert_true(str(intent_results[0].get("error", "")).contains("no longer registered"))
	assert_true(count_system.enabled, "removed system must not be mutated as a false success")


func test_archetype_listing_contains_exact_filter_counts_and_chunks() -> void:
	var world: ECSWorld = _make_custom_world({
		POSITION_ID: ECSComponent.Type.PACKED_VECTOR2,
		HEALTH_ID: ECSComponent.Type.INT,
	}, [TAG_ID])
	var manager: ECSManager = world.get_ecs_manager()
	manager.create_entity([POSITION_ID])
	manager.create_entity([POSITION_ID, HEALTH_ID])
	manager.create_entity([POSITION_ID, HEALTH_ID, TAG_ID])
	var probe = add_child_autofree(
		load("res://addons/pgdecs_debugger/runtime/pgdecs_debugger_probe.gd").new()
	)
	var result: Dictionary = probe.handle_list_archetypes_request({
		"world_id": world.get_instance_id(),
	})
	assert_true(bool(result.get("ok", false)), str(result.get("error", "")))
	var rows: Array = (result.get("payload", {}) as Dictionary).get("archetypes", [])
	assert_eq(rows.size(), 3)
	var target_row: Dictionary = {}
	for row_variant in rows:
		var row: Dictionary = row_variant
		if row.get("component_ids", []) == [POSITION_ID, HEALTH_ID]:
			target_row = row
	assert_false(target_row.is_empty())
	assert_eq(int(target_row.get("live_count", 0)), 1)
	assert_eq(int(target_row.get("chunk_count", 0)), 1)
	assert_eq(target_row.get("filter_with", []), [POSITION_ID, HEALTH_ID])
	assert_eq(target_row.get("filter_without", []), [TAG_ID])


func test_systems_listing_exposes_queries_manual_state_and_hides_debugger_mutation_system() -> void:
	var world: ECSWorld = _make_custom_world({
		POSITION_ID: ECSComponent.Type.PACKED_VECTOR2,
	}, [TAG_ID], {}, [
		_group_config(ECSSystemRunGroups.FRAME, ECSSystemGroupConfig.ProcessHook.PROCESS, 0),
		_group_config(&"manual_test", ECSSystemGroupConfig.ProcessHook.MANUAL, 10),
	])
	var chunk_system: PositionChunkSystem = PositionChunkSystem.new(world.get_ecs_manager())
	world.get_system_runner().add_system(chunk_system, ECSSystemRunGroups.FRAME)
	var manual_system: QueryBackedCountSystem = QueryBackedCountSystem.new(world.get_ecs_manager())
	world.get_system_runner().add_system(manual_system, &"manual_test")
	_make_system(world)
	var probe = add_child_autofree(
		load("res://addons/pgdecs_debugger/runtime/pgdecs_debugger_probe.gd").new()
	)
	var result: Dictionary = probe.handle_list_systems_request({
		"world_id": world.get_instance_id(),
	})
	assert_true(bool(result.get("ok", false)), str(result.get("error", "")))
	var payload: Dictionary = result.get("payload", {})
	assert_false(bool(payload.get("profiling_available", true)))
	var systems: Array = payload.get("systems", [])
	assert_eq(systems.size(), 2)
	for system_variant in systems:
		var info: Dictionary = system_variant
		assert_false(str(info.get("name", "")).contains("Mutation"))
		assert_false(info.has("tracing_enabled"), "production worlds do not expose profiling controls")
	var chunk_info: Dictionary = {}
	var manual_info: Dictionary = {}
	for system_variant in systems:
		var info: Dictionary = system_variant
		if bool(info.get("chunk_system", false)):
			chunk_info = info
		if str(info.get("schedule_state", "")) == "manual":
			manual_info = info
	assert_false(chunk_info.is_empty())
	assert_eq(chunk_info.get("query_with", []), [POSITION_ID])
	assert_eq(chunk_info.get("query_without", []), [TAG_ID])
	assert_false(manual_info.is_empty())
	assert_true(bool(manual_info.get("manual_only", false)))


func test_metrics_endpoint_reset_on_read_and_reports_current_query_matches() -> void:
	var world: ECSWorld = _make_custom_debug_world({
		POSITION_ID: ECSComponent.Type.PACKED_VECTOR2,
	}, [TAG_ID])
	var manager: ECSManager = world.get_ecs_manager()
	manager.create_entity([POSITION_ID])
	var count_system: QueryBackedCountSystem = QueryBackedCountSystem.new(manager)
	world.get_system_runner().add_system(count_system, ECSSystemRunGroups.FRAME)
	_tick(world)
	var probe = add_child_autofree(
		load("res://addons/pgdecs_debugger/runtime/pgdecs_debugger_probe.gd").new()
	)
	var result: Dictionary = probe.handle_read_system_metrics_request({
		"world_id": world.get_instance_id(),
		"system_instance_id": count_system.get_instance_id(),
	})
	assert_true(bool(result.get("ok", false)), str(result.get("error", "")))
	var rows: Array = (result.get("payload", {}) as Dictionary).get("systems", [])
	assert_eq(rows.size(), 1)
	var metrics: Dictionary = rows[0]
	assert_eq(int(metrics.get("invocations", 0)), 1)
	assert_false(metrics.has("entities_processed"), "processed counts are intentionally not faked")
	assert_false(metrics.has("chunks_processed"), "chunk counts are intentionally not faked")
	assert_true(bool(metrics.get("matched_entities_available", false)))
	assert_eq(int(metrics.get("matched_entities", -1)), 1)
	assert_eq(
		int(metrics.get("total_time_usec", -1)),
		int(metrics.get("process_system_time_usec", 0))
		+ int(metrics.get("command_buffer_flush_time_usec", 0))
	)
	var second: Dictionary = probe.handle_read_system_metrics_request({
		"world_id": world.get_instance_id(),
		"system_instance_id": count_system.get_instance_id(),
	})
	var second_rows: Array = (second.get("payload", {}) as Dictionary).get("systems", [])
	assert_eq(int((second_rows[0] as Dictionary).get("invocations", -1)), 0)


func test_metrics_and_tracing_requests_are_rejected_for_production_worlds() -> void:
	var world: ECSWorld = _make_custom_world({
		POSITION_ID: ECSComponent.Type.PACKED_VECTOR2,
	}, [TAG_ID])
	var count_system: QueryBackedCountSystem = QueryBackedCountSystem.new(world.get_ecs_manager())
	world.get_system_runner().add_system(count_system, ECSSystemRunGroups.FRAME)
	var probe = add_child_autofree(
		load("res://addons/pgdecs_debugger/runtime/pgdecs_debugger_probe.gd").new()
	)
	var metrics_result: Dictionary = probe.handle_read_system_metrics_request({
		"world_id": world.get_instance_id(),
	})
	assert_false(bool(metrics_result.get("ok", true)))
	assert_true(str(metrics_result.get("error", "")).contains("PGDECSDebugWorld"))
	var tracing_result: Dictionary = probe.handle_set_system_tracing_request({
		"world_id": world.get_instance_id(),
		"system_instance_id": count_system.get_instance_id(),
		"tracing_enabled": false,
	})
	assert_false(bool(tracing_result.get("ok", true)))
	assert_true(str(tracing_result.get("error", "")).contains("PGDECSDebugWorld"))
