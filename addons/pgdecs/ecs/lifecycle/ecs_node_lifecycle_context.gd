class_name ECSNodeLifecycleContext extends RefCounted

## Контекст одного synchronous lifecycle-события Node-компонента.
## Handler не должен сохранять entity_id дольше lifetime membership.

enum Reason {
	ENTITY_CREATE,
	COMPONENT_ADD,
	COMPONENT_REMOVE,
	ENTITY_DESTROY,
	RESET,
}

var ecs: ECSManager
var world: Node
var entity_id: int = 0
var component_id: int = 0
var storage_type: ECSComponent.Type = ECSComponent.Type.NODE
var reason: Reason = Reason.ENTITY_CREATE
