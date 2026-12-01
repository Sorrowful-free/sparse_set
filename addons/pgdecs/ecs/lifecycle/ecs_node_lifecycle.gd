class_name ECSNodeLifecycle extends Resource

## Opt-in contract владения/разрешения Node reference-компонента.
## Вызывается ECSManager при появлении и потере component membership.
## Hook выполняется синхронно на main thread и не должен делать structural ECS mutations.

func on_create(
	_ctx: ECSNodeLifecycleContext,
	initial_value: Node
) -> Node:
	return initial_value

func on_destroy(
	_ctx: ECSNodeLifecycleContext,
	_value: Node
) -> void:
	pass
