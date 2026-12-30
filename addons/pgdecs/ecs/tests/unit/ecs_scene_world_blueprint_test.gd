extends GutTest
class_name ECSSceneWorldBlueprintTest

const DEFAULT_VALUE_ID: int = 101
const SCENE_VALUE_ID: int = 102


class _SceneEntity extends ECSSceneEntityBlueprint:
	var scene_position: Vector2 = Vector2(4.0, 6.0)

	func build_component_ids() -> PackedInt64Array:
		return PackedInt64Array([DEFAULT_VALUE_ID, SCENE_VALUE_ID])

	func build_default_values() -> Dictionary:
		return {DEFAULT_VALUE_ID: 13.0}

	func apply_defaults(buf: ECSCommandBuffer, entity_id: int) -> void:
		super.apply_defaults(buf, entity_id)
		buf.set_component(entity_id, SCENE_VALUE_ID, scene_position)


class _SceneWorldProfile extends ECSWorldProfile:
	var entity_count_when_systems_registered: int = -1

	func register_components(ecs: ECSManager) -> void:
		ecs.register_component(DEFAULT_VALUE_ID, ECSComponent.Type.PACKED_FLOAT32)
		ecs.register_component(SCENE_VALUE_ID, ECSComponent.Type.PACKED_VECTOR2)

	func register_system_groups(world: ECSWorld) -> void:
		world.add_system_group(
			ECSSystemRunGroups.SIMULATION, ECSSystemScheduler.ProcessHook.PROCESS
		)

	func register_systems(world: ECSWorld) -> void:
		entity_count_when_systems_registered = ECSQueryBuilder.new().with_component(
			SCENE_VALUE_ID
		).build(world.get_ecs_manager()).get_entity_ids().size()
		world.add_system(ECSTestCountSystem.new(world.get_ecs_manager()))


func _make_scene_world(assign_coordinator: bool) -> Dictionary:
	var root := Node.new()
	var world := ECSWorld.new()
	var coordinator := ECSSceneWorldBlueprint.new()
	coordinator.scene_root = root
	world.add_child(coordinator)
	if assign_coordinator:
		world.scene_world_blueprint = coordinator

	var container := Node.new()
	var marker := _SceneEntity.new()
	container.add_child(marker)
	root.add_child(world)
	root.add_child(container)
	var world_profile := _SceneWorldProfile.new()
	world.apply_profile(world_profile)
	return {"root": root, "world": world, "marker": marker, "profile": world_profile}


func _scene_entity_ids(ecs: ECSManager) -> PackedInt64Array:
	return ECSQueryBuilder.new().with_component(SCENE_VALUE_ID).build(ecs).get_entity_ids()


func test_unassigned_coordinator_disables_scene_build() -> void:
	var setup: Dictionary = _make_scene_world(false)
	var root: Node = setup["root"]
	var world: ECSWorld = setup["world"]
	add_child_autofree(root)
	assert_eq(_scene_entity_ids(world.get_ecs_manager()).size(), 0)


func test_scene_marker_creates_entity_and_applies_marker_value_and_defaults() -> void:
	var setup: Dictionary = _make_scene_world(true)
	var root: Node = setup["root"]
	var marker: _SceneEntity = setup["marker"]
	var world: ECSWorld = setup["world"]
	add_child_autofree(root)

	var entity_ids: PackedInt64Array = _scene_entity_ids(world.get_ecs_manager())
	assert_eq(entity_ids.size(), 1)
	var entity_id: int = entity_ids[0]
	var default_values: ECSComponentPackedFloat32Array = world.get_ecs_manager().get_component_array(
		DEFAULT_VALUE_ID
	) as ECSComponentPackedFloat32Array
	var scene_values: ECSComponentPackedVector2Array = world.get_ecs_manager().get_component_array(
		SCENE_VALUE_ID
	) as ECSComponentPackedVector2Array
	assert_eq(default_values.get_component(entity_id), 13.0)
	assert_eq(scene_values.get_component(entity_id), marker.scene_position)


func test_scene_bootstrap_precedes_system_creation_and_first_tick() -> void:
	var setup: Dictionary = _make_scene_world(true)
	var root: Node = setup["root"]
	var world: ECSWorld = setup["world"]
	var world_profile: _SceneWorldProfile = setup["profile"]
	add_child_autofree(root)

	assert_eq(world_profile.entity_count_when_systems_registered, 1)
	var systems: Array[ECSSystemBase] = world.get_system_runner().get_systems()
	assert_eq(systems.size(), 1)
	world.get_system_runner().run(0.0)
	assert_eq((systems[0] as ECSTestCountSystem).update_count, 1)


func test_reapplying_profile_does_not_duplicate_scene_entities() -> void:
	var setup: Dictionary = _make_scene_world(true)
	var root: Node = setup["root"]
	var world: ECSWorld = setup["world"]
	var profile: ECSWorldProfile = world.profile
	add_child_autofree(root)

	world.apply_profile(profile)
	assert_eq(_scene_entity_ids(world.get_ecs_manager()).size(), 1)
