class_name DemoWorldProfile extends ECSWorldProfile

## Профиль demo: схема ExampleComponentIds, группа simulation и movement-система.

@export var speed_multiplier: float = 1.0

func register_components(ecs: ECSManager) -> void:
	ExampleComponentIds.register_schema(ecs)

func register_system_groups(world: ECSWorld) -> void:
	world.add_system_group(
		ECSSystemRunGroups.SIMULATION, ECSSystemScheduler.ProcessHook.PHYSICS_PROCESS
	)

func register_systems(world: ECSWorld) -> void:
	world.add_system(
		DemoMovementSystem.new(world.get_ecs_manager(), speed_multiplier),
		ECSSystemRunGroups.SIMULATION
	)
