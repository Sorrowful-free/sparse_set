extends GutTest
class_name PGDECSDebuggerMutationSystemTest

const MutationSystem = preload(
	"res://addons/pgdecs_debugger/runtime/pgdecs_debugger_mutation_system.gd"
)
const MockRegistry = preload(
	"res://addons/pgdecs/ecs/tests/support/ecs_test_mock_component_registry_strategy.gd"
)

const POSITION_ID: int = 1
const HEALTH_ID: int = 2
const NAME_ID: int = 3
const TARGET_RESOURCE_ID: int = 4
const TAG_ID: int = 100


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
		ECSSystemRunGroups.FRAME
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
	assert_true(bool(_submit(system, entity_id, [
		{"op": "remove", "component_id": POSITION_ID},
	]).get("ok", false)))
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


func test_duplicate_set_and_set_before_add_are_rejected() -> void:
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
	assert_eq(duplicate_results.size(), 2)
	assert_false(bool(duplicate_results[1].get("ok", true)))
	assert_true(str(duplicate_results[1].get("error", "")).contains("Cannot set missing"))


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
