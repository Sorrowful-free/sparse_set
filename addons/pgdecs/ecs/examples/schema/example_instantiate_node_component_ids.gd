class_name ExampleInstantiateNodeComponentIds extends RefCounted

## Схема примера PackedScene → Node3D: данные, целевая нода и компонент-фабрика.

enum Component {
	POSITION = 1,
	VISUAL = 20,
	PACKED_SCENE = 30,
}

static func register_schema(ecs: ECSManager) -> void:
	ecs.register_component(Component.POSITION, ECSComponent.Type.PACKED_VECTOR3)
	ecs.register_component(Component.VISUAL, ECSComponent.Type.NODE3D)
	ecs.register_component(Component.PACKED_SCENE, ECSComponent.Type.PACKED_SCENE)
