extends ECSWorldProfile
class_name ECSExampleWorldProfile

## Пример профиля: схема demo + канонические группы (simulation / network / frame).

func register_components(ecs: ECSManager) -> void:
	ExampleComponentIds.register_schema(ecs)

func register_system_groups(world: ECSWorld) -> void:
	world.add_system_group(
		ECSSystemRunGroups.SIMULATION, ECSSystemScheduler.ProcessHook.PHYSICS_PROCESS
	)
	world.add_system_group(ECSSystemRunGroups.NETWORK, ECSSystemScheduler.ProcessHook.PROCESS, 20.0)
	world.add_system_group(ECSSystemRunGroups.FRAME, ECSSystemScheduler.ProcessHook.PROCESS)
