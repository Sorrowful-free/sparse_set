class_name ExampleNodeComponentIds extends RefCounted

## Схема абстрактного примера: данные (POSITION) + reference-компоненты нод.
## Точные типы: `VISUAL` → `Node3D`, `BODY` → `RigidBody3D`, `ANIMATION` → `AnimationPlayer`.

enum Component {
	POSITION = 1,
	VISUAL = 20,
	BODY = 21,
	ANIMATION = 22,
}

static func register_schema(ecs: ECSManager) -> void:
	ecs.register_component(Component.POSITION, ECSComponent.Type.PACKED_VECTOR3)
	ecs.register_component(Component.VISUAL, ECSComponent.Type.NODE3D)
	ecs.register_component(Component.BODY, ECSComponent.Type.RIGID_BODY_3D)
	ecs.register_component(Component.ANIMATION, ECSComponent.Type.ANIMATION_PLAYER)
