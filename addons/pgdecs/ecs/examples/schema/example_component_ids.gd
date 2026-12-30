class_name ExampleComponentIds extends RefCounted

## Id схемы demo-примера: enum + register_schema для переиспользования
## в профилях и тестах. Игра обычно держит свой enum и регистрирует
## прямыми вызовами в ECSWorldProfile.register_components.

enum Component {
	POSITION = 1,
	VELOCITY = 2,
}

## Пример тега для игровой схемы (не входит в [method register_schema]).
enum Tag {
	PROJECTILE = 100,
}

static func register_schema(ecs: ECSManager) -> void:
	ecs.register_component(Component.POSITION, ECSComponent.Type.PACKED_VECTOR2)
	ecs.register_component(Component.VELOCITY, ECSComponent.Type.PACKED_FLOAT32)
