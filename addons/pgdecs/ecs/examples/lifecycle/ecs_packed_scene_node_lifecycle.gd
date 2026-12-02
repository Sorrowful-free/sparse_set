class_name ECSPackedSceneNodeLifecycle extends ECSNodeLifecycle

## Convenience owner/factory lifecycle для случая «один component id → одна PackedScene».
## PackedScene здесь является factory configuration handler, а не lifecycle-managed component value.

enum ReleaseMode {
	QUEUE_FREE,
	FREE,
}

@export var scene: PackedScene
@export var root_path: NodePath
@export var attach_to_world_if_no_parent: bool = true
@export var release_mode: ReleaseMode = ReleaseMode.QUEUE_FREE

func on_create(
	ctx: ECSComponentLifecycleContext,
	initial_value: Node
) -> Node:
	if initial_value != null:
		return initial_value
	if scene == null:
		push_error("ECSPackedSceneNodeLifecycle: scene is not set")
		return null
	var node: Node = scene.instantiate()
	if node == null:
		push_error("ECSPackedSceneNodeLifecycle: scene did not instantiate a Node")
		return null
	var parent: Node = resolve_attachment_parent(ctx)
	if parent != null and node.get_parent() == null:
		parent.add_child(node)
	return node

func on_destroy(
	_ctx: ECSComponentLifecycleContext,
	value: Node
) -> void:
	if value == null or not is_instance_valid(value):
		return
	match release_mode:
		ReleaseMode.FREE:
			value.free()
		_:
			value.queue_free()

func resolve_attachment_parent(ctx: ECSComponentLifecycleContext) -> Node:
	if ctx.world == null:
		return null
	if not root_path.is_empty():
		return ctx.world.get_node_or_null(root_path)
	if attach_to_world_if_no_parent:
		return ctx.world
	return null
