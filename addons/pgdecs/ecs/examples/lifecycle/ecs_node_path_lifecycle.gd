class_name ECSNodePathLifecycle extends ECSNodeLifecycle

## Resolver borrowed child Node внутри root-owned hierarchy.
## Resolver ничего не создаёт и не освобождает: lifetime принадлежит root lifecycle.

@export var root_component_id: int = 0
@export var child_path: NodePath
@export var required: bool = true

func on_create(
	ctx: ECSComponentLifecycleContext,
	initial_value: Node
) -> Node:
	if initial_value != null:
		return initial_value
	var root_node: Node = resolve_root_node(ctx)
	if root_node == null:
		if required:
			push_error("ECSNodePathLifecycle: root node is unavailable")
		return null
	if child_path.is_empty():
		if required:
			push_error("ECSNodePathLifecycle: child_path is empty")
		return null
	var node: Node = root_node.get_node_or_null(child_path)
	if node == null and required:
		push_error(
			"ECSNodePathLifecycle: node not found at path '%s'" % child_path
		)
	return node

func on_destroy(
	_ctx: ECSComponentLifecycleContext,
	_value: Node
) -> void:
	# Borrowed reference: root-owned hierarchy освобождается root lifecycle.
	pass

func resolve_root_node(ctx: ECSComponentLifecycleContext) -> Node:
	if root_component_id == 0 or ctx.ecs == null:
		return null
	if not ctx.ecs.has_component(ctx.entity_id, root_component_id):
		return null
	return ctx.ecs.get_component_value(ctx.entity_id, root_component_id) as Node
