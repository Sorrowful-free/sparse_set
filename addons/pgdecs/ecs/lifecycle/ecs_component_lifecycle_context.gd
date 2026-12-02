class_name ECSComponentLifecycleContext extends RefCounted

## Type-neutral context of one synchronous component lifecycle event.
## Handler must not keep entity_id longer than the lifetime of component membership.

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
var storage_type: ECSComponent.Type = ECSComponent.Type.OBJECT
var reason: Reason = Reason.ENTITY_CREATE
