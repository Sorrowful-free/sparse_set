class_name ExampleIntentIds extends RefCounted

## Соглашение об id intent-тегов, данных и ссылочного компонента (пример; игра — свой enum).

const POSITION: int = 1

## Reference-компонент: в SoA лежит сама ссылка (`ECSComponent.Type.NODE2D`), без int-slot.
const NODE: int = 20

const INTENT_BIND_NODE: int = 110
const INTENT_RELEASE: int = 111
const INTENT_DESTROY: int = 112

static func register_schema(ecs: ECSManager) -> void:
	ecs.register_component(POSITION, ECSComponent.Type.PACKED_VECTOR2)
	ecs.register_component(NODE, ECSComponent.Type.NODE2D)
	ecs.register_tag(INTENT_BIND_NODE)
	ecs.register_tag(INTENT_RELEASE)
	ecs.register_tag(INTENT_DESTROY)
