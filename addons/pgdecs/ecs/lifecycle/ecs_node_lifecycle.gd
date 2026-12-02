class_name ECSNodeLifecycle extends ECSComponentLifecycle

## Typed convenience lifecycle for Node-derived reference components.
## Override [method on_create] and [method on_destroy]; the adapter performs Variant coercion.

func supports_storage_type(storage_type: ECSComponent.Type) -> bool:
	return ECSComponent.is_node_storage_type(storage_type)

func create_component_value(
	ctx: ECSComponentLifecycleContext,
	initial_value: Variant
) -> Variant:
	return on_create(ctx, _coerce_node_value(ctx, initial_value, "initial"))

func destroy_component_value(
	ctx: ECSComponentLifecycleContext,
	value: Variant
) -> void:
	on_destroy(ctx, _coerce_node_value(ctx, value, "captured"))

func on_create(
	_ctx: ECSComponentLifecycleContext,
	initial_value: Node
) -> Node:
	return initial_value

func on_destroy(
	_ctx: ECSComponentLifecycleContext,
	_value: Node
) -> void:
	pass

func _coerce_node_value(
	ctx: ECSComponentLifecycleContext,
	value: Variant,
	role: String
) -> Node:
	if value == null:
		return null
	if value is Node:
		return value as Node
	push_error(
		"ECSNodeLifecycle: %s value for component %d must be Node or null" % [
			role, ctx.component_id
		]
	)
	return null
