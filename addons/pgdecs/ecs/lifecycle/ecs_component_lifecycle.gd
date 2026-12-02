class_name ECSComponentLifecycle extends Resource

## Generic opt-in contract for lifecycle-managed component values.
## ECSManager owns membership transition timing, capture, ordering, and exactly-once invocation.
## Hooks run synchronously on the main thread and must not perform structural ECS mutations.
##
## The base class is storage-type agnostic. Override [method supports_storage_type] together
## with the infrastructure entrypoints for a custom value kind, or use a typed convenience
## subclass such as [ECSNodeLifecycle] or [ECSRIDLifecycle].

func supports_storage_type(_storage_type: ECSComponent.Type) -> bool:
	return false

func create_component_value(
	_ctx: ECSComponentLifecycleContext,
	initial_value: Variant
) -> Variant:
	return initial_value

func destroy_component_value(
	_ctx: ECSComponentLifecycleContext,
	_value: Variant
) -> void:
	pass
