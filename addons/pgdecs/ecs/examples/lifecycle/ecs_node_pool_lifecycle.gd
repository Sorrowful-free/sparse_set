class_name ECSNodePoolLifecycle extends ECSNodeLifecycle

## Тонкий adapter между ECS lifecycle и уже настроенным простым ECSNodePool.
## Pool передаётся composition root; lifecycle не выбирает PackedScene и не знает о каталогах.

@export var node_pool: ECSNodePool
@export var root_path: NodePath
@export var attach_to_world_if_no_parent: bool = true

func on_create(
	ctx: ECSComponentLifecycleContext,
	initial_value: Node
) -> Node:
	if initial_value != null:
		return initial_value
	if node_pool == null:
		push_error("ECSNodePoolLifecycle: node_pool is not set")
		return null
	var node: Node = node_pool.acquire()
	if node == null:
		push_error("ECSNodePoolLifecycle: node_pool returned null")
		return null
	var parent: Node = resolve_attachment_parent(ctx)
	if parent != null and node.get_parent() == null:
		parent.add_child(node)
	return node

func on_destroy(
	_ctx: ECSComponentLifecycleContext,
	value: Node
) -> void:
	if node_pool == null or value == null or not is_instance_valid(value):
		return
	node_pool.release(value)

func resolve_attachment_parent(ctx: ECSComponentLifecycleContext) -> Node:
	if ctx.world == null:
		return null
	if not root_path.is_empty():
		return ctx.world.get_node_or_null(root_path)
	if attach_to_world_if_no_parent:
		return ctx.world
	return null
