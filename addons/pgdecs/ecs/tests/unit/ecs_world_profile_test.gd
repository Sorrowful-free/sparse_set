extends GutTest
class_name ECSWorldProfileTest

const _MOCK_PROFILE = preload(
	"res://addons/pgdecs/ecs/tests/support/ecs_test_mock_world_profile.gd"
)

const POSITION_ID: int = 1

func _make_mock_profile() -> ECSTestMockWorldProfile:
	var world_profile := _MOCK_PROFILE.new()
	world_profile.components_to_register = {POSITION_ID: ECSComponent.Type.PACKED_VECTOR2}
	return world_profile

func _make_simulation_profile() -> ECSTestMockWorldProfile:
	var world_profile := _make_mock_profile()
	world_profile.groups_to_add = [
		[ECSSystemRunGroups.SIMULATION, ECSSystemScheduler.ProcessHook.PHYSICS_PROCESS],
	]
	return world_profile

func test_register_component_via_world() -> void:
	var world: ECSWorld = add_child_autofree(ECSWorld.new())
	world.register_component(POSITION_ID, ECSComponent.Type.PACKED_VECTOR2)
	var ecs: ECSManager = world.get_ecs_manager()
	ecs.create_entity([POSITION_ID])
	var query: ECSQuery = ECSQueryBuilder.new().with_component(POSITION_ID).build(ecs)
	assert_eq(query.get_entity_ids().size(), 1)

func test_profile_install() -> void:
	var world: ECSWorld = add_child_autofree(ECSWorld.new())
	var world_profile := _make_simulation_profile()
	world_profile.systems_to_add = [ECSTestCountSystem.new(world.get_ecs_manager())]
	world.apply_profile(world_profile)
	assert_true(world.get_system_scheduler().get_physics_groups().has(ECSSystemRunGroups.SIMULATION))
	var systems: Array[ECSSystemBase] = world.get_system_runner().get_systems()
	assert_eq(systems.size(), 1)
	world.get_system_runner().run(0.0)
	var sys: ECSTestCountSystem = systems[0] as ECSTestCountSystem
	assert_eq(sys.update_count, 1)

func test_add_system_to_unknown_group_rejected() -> void:
	var world: ECSWorld = add_child_autofree(ECSWorld.new())
	world.add_system_group(&"known", ECSSystemScheduler.ProcessHook.PROCESS)
	world.add_system(ECSTestCountSystem.new(world.get_ecs_manager()), &"unknown")
	assert_eq(world.get_system_runner().get_systems().size(), 0)
	assert_push_error("is not registered")

func test_disabled_system_does_not_tick() -> void:
	var world: ECSWorld = add_child_autofree(ECSWorld.new())
	var world_profile := _make_simulation_profile()
	var sys := ECSTestCountSystem.new(world.get_ecs_manager())
	sys.enabled = false
	world_profile.systems_to_add = [sys]
	world.apply_profile(world_profile)
	world.get_system_runner().run(0.0)
	assert_eq(sys.update_count, 0)

func test_world_apply_profile() -> void:
	var world: ECSWorld = add_child_autofree(ECSWorld.new())
	var world_profile := _make_mock_profile()
	world.apply_profile(world_profile)
	assert_eq(world.get_ecs_manager() != null, true)
	assert_eq(world.get_system_runner() != null, true)

func test_apply_profile_twice_does_not_duplicate_systems() -> void:
	var world: ECSWorld = add_child_autofree(ECSWorld.new())
	var world_profile := _make_simulation_profile()
	world_profile.systems_to_add = [ECSTestCountSystem.new(world.get_ecs_manager())]
	world.apply_profile(world_profile)
	world.apply_profile(world_profile)
	assert_eq(world.get_system_runner().get_systems().size(), 1)

func test_reset_world_allows_reapply_profile() -> void:
	var world: ECSWorld = add_child_autofree(ECSWorld.new())
	var world_profile := _make_simulation_profile()
	world_profile.systems_to_add = [ECSTestCountSystem.new(world.get_ecs_manager())]
	world.apply_profile(world_profile)
	world.reset_world()
	var world_profile_two := _make_simulation_profile()
	world_profile_two.systems_to_add = [ECSTestCountSystem.new(world.get_ecs_manager())]
	world.apply_profile(world_profile_two)
	assert_eq(world.get_system_runner().get_systems().size(), 1)
	assert_true(world.is_profile_applied())
