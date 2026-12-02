class_name ECSRIDLifecycle extends ECSComponentLifecycle

## Typed convenience lifecycle for RID components.
## This base only validates/adapts RID values. Creating or freeing server resources
## (physics bodies, navigation agents, shapes, spaces, maps, ...) belongs in
## game-specific subclasses.

func supports_storage_type(storage_type: ECSComponent.Type) -> bool:
	return storage_type == ECSComponent.Type.RID

func create_component_value(
	ctx: ECSComponentLifecycleContext,
	initial_value: Variant
) -> Variant:
	return on_create(ctx, _coerce_rid_value(ctx, initial_value, "initial"))

func destroy_component_value(
	ctx: ECSComponentLifecycleContext,
	value: Variant
) -> void:
	on_destroy(ctx, _coerce_rid_value(ctx, value, "captured"))

func on_create(
	_ctx: ECSComponentLifecycleContext,
	initial_value: RID
) -> RID:
	return initial_value

func on_destroy(
	_ctx: ECSComponentLifecycleContext,
	_value: RID
) -> void:
	pass

func _coerce_rid_value(
	ctx: ECSComponentLifecycleContext,
	value: Variant,
	role: String
) -> RID:
	if value == null:
		return RID()
	if typeof(value) == TYPE_RID:
		return value
	push_error(
		"ECSRIDLifecycle: %s value for component %d must be RID or null" % [
			role, ctx.component_id
		]
	)
	return RID()
