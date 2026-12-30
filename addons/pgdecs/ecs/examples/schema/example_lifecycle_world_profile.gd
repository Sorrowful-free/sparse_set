class_name ExampleLifecycleWorldProfile extends ECSWorldProfile

## Composition-root example для component lifecycle: профиль собирает schema
## и уже настроенные adapters. Pool/PackedScene/root_path задаются на
## lifecycle objects в inspector до ECSWorld.apply_profile.

enum Component {
	POSITION = 1,
	VISUAL_ROOT = 50,
	ANIMATION = 51,
}

@export var visual_root_lifecycle: ECSNodeLifecycle
@export var animation_lifecycle: ECSNodeLifecycle

func register_components(ecs: ECSManager) -> void:
	ecs.register_component(Component.POSITION, ECSComponent.Type.PACKED_VECTOR2)
	ecs.register_component(
		Component.VISUAL_ROOT, ECSComponent.Type.NODE2D, visual_root_lifecycle
	)
	ecs.register_component(
		Component.ANIMATION, ECSComponent.Type.ANIMATION_PLAYER, animation_lifecycle
	)

func register_system_groups(world: ECSWorld) -> void:
	world.add_system_group(
		ECSSystemRunGroups.SIMULATION, ECSSystemScheduler.ProcessHook.PHYSICS_PROCESS
	)
