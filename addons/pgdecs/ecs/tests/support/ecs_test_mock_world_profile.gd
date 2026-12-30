class_name ECSTestMockWorldProfile extends ECSWorldProfile

## Mock profile для тестов: регистрирует заданные id, группы и готовые системы.

var tags_to_register: Array[int] = []
var components_to_register: Dictionary[int, ECSComponent.Type] = {}
## Элементы: [group: StringName, hook: ECSSystemScheduler.ProcessHook, hz: float].
var groups_to_add: Array = []
var systems_to_add: Array[ECSSystemBase] = []

func register_components(ecs: ECSManager) -> void:
	for tag_id: int in tags_to_register:
		ecs.register_tag(tag_id)
	for component_id: int in components_to_register:
		ecs.register_component(component_id, components_to_register[component_id])

func register_system_groups(world: ECSWorld) -> void:
	for entry: Array in groups_to_add:
		var hz: float = entry[2] if entry.size() > 2 else 0.0
		world.add_system_group(entry[0], entry[1], hz)

func register_systems(world: ECSWorld) -> void:
	for system: ECSSystemBase in systems_to_add:
		world.add_system(system)
