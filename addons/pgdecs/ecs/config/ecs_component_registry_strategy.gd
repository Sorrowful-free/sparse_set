@abstract
class_name ECSComponentRegistryStrategy extends Resource

## Стратегия регистрации схемы ECS: теги и component_id → storage type.
## Переопределите [method get_tags] и [method get_components] в игре (enum, @export, кастомная логика).
@export var enabled: bool = true

@abstract func get_tags() -> Array[int]

@abstract func get_components() -> Dictionary[int, ECSComponent.Type]

## Additive lifecycle wiring для Node-derived component ids.
## Strategy/profile являются composition root: создавайте adapters и их pools/dependencies здесь.
func get_node_lifecycles() -> Dictionary[int, ECSNodeLifecycle]:
	return {}

func apply_to(ecs: ECSManager) -> void:
	var tags: Array[int] = get_tags()
	var tag_lookup: Dictionary[int, bool] = {}
	for tag_id: int in tags:
		tag_lookup[tag_id] = true
		ecs.register_tag(tag_id)
	var components: Dictionary[int, ECSComponent.Type] = get_components()
	var lifecycles: Dictionary[int, ECSNodeLifecycle] = get_node_lifecycles()
	var invalid_component_ids: Dictionary[int, bool] = {}
	for lifecycle_id: int in lifecycles:
		if tag_lookup.has(lifecycle_id):
			push_error(
				"ECSComponentRegistryStrategy: tag %d cannot have a node lifecycle" % lifecycle_id
			)
			invalid_component_ids[lifecycle_id] = true
			continue
		if not components.has(lifecycle_id):
			push_error(
				"ECSComponentRegistryStrategy: node lifecycle registered for unknown component %d" % lifecycle_id
			)
			continue
		if not ECSComponent.is_node_storage_type(components[lifecycle_id]):
			push_error(
				"ECSComponentRegistryStrategy: component %d storage type is not Node-derived" % lifecycle_id
			)
			invalid_component_ids[lifecycle_id] = true
	for component_id: int in components:
		if tag_lookup.has(component_id):
			push_error(
				"ECSComponentRegistryStrategy: id %d is both tag and component" % component_id
			)
			continue
		if invalid_component_ids.has(component_id):
			continue
		var lifecycle: ECSNodeLifecycle = lifecycles.get(component_id, null)
		ecs.register_component(component_id, components[component_id], lifecycle)
