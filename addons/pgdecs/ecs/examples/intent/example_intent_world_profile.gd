extends ECSWorldProfile
class_name ExampleIntentWorldProfile

## Пример profile: intent pipeline в run_group=frame (порядок add_system = порядок систем).
## [member dependencies] на profile — wiring для inspector (игровой слой); ядро
## ECSWorldProfile этого не объявляет.
## Назначьте subresource ExampleEcsDependencies (+ ECSNodePool с node_scene) в inspector.

@export var dependencies: ExampleEcsDependencies

func register_components(ecs: ECSManager) -> void:
	ExampleIntentIds.register_schema(ecs)

func register_system_groups(world: ECSWorld) -> void:
	world.add_system_group(ECSSystemRunGroups.FRAME, ECSSystemScheduler.ProcessHook.PROCESS)

func register_systems(world: ECSWorld) -> void:
	var ecs: ECSManager = world.get_ecs_manager()
	world.add_system(ExampleBindIntentSystem.new(ecs, dependencies), ECSSystemRunGroups.FRAME)
	world.add_system(ExampleNodeSyncSystem.new(ecs, dependencies), ECSSystemRunGroups.FRAME)
	world.add_system(ExampleReleaseIntentSystem.new(ecs, dependencies), ECSSystemRunGroups.FRAME)
	world.add_system(ExampleDestroySweepSystem.new(ecs), ECSSystemRunGroups.FRAME)
