@abstract
class_name ECSComponentRegistryStrategy extends Resource

## Стратегия регистрации схемы ECS: теги и component_id → storage type.
## Переопределите [method get_tags] и [method get_components] в игре (enum, @export, кастомная логика).
@export var enabled: bool = true

@abstract func get_tags() -> Array[int]

@abstract func get_components() -> Dictionary[int, ECSComponent.Type]

## Generalized lifecycle wiring для component ids.
## Strategy/profile являются composition root: создавайте adapters и их pools/dependencies здесь.
## Canonical extension point. Entries here win over legacy Node entries for the same id.
## The base implementation mirrors legacy Node-only wiring so older strategies keep working
## when this generalized method is called directly.
func get_component_lifecycles() -> Dictionary[int, ECSComponentLifecycle]:
	var result: Dictionary[int, ECSComponentLifecycle] = {}
	var legacy_node_lifecycles: Dictionary[int, ECSNodeLifecycle] = get_node_lifecycles()
	for component_id: int in legacy_node_lifecycles:
		result[component_id] = legacy_node_lifecycles[component_id]
	return result

## Compatibility fallback для Node lifecycle wiring из 2.6.4.
## These entries are used only where get_component_lifecycles() has no entry.
func get_node_lifecycles() -> Dictionary[int, ECSNodeLifecycle]:
	return {}

func _get_effective_component_lifecycles() -> Dictionary[int, ECSComponentLifecycle]:
	var result: Dictionary[int, ECSComponentLifecycle] = {}
	var legacy_node_lifecycles: Dictionary[int, ECSNodeLifecycle] = get_node_lifecycles()
	for component_id: int in legacy_node_lifecycles:
		result[component_id] = legacy_node_lifecycles[component_id]
	var component_lifecycles: Dictionary[int, ECSComponentLifecycle] = (
		get_component_lifecycles()
	)
	for component_id: int in component_lifecycles:
		result[component_id] = component_lifecycles[component_id]
	return result

func apply_to(ecs: ECSManager) -> void:
	var tags: Array[int] = get_tags()
	var tag_lookup: Dictionary[int, bool] = {}
	for tag_id: int in tags:
		tag_lookup[tag_id] = true
		ecs.register_tag(tag_id)
	var components: Dictionary[int, ECSComponent.Type] = get_components()
	var lifecycles: Dictionary[int, ECSComponentLifecycle] = (
		_get_effective_component_lifecycles()
	)
	var invalid_component_ids: Dictionary[int, bool] = {}
	for lifecycle_id: int in lifecycles:
		if tag_lookup.has(lifecycle_id):
			push_error(
				"ECSComponentRegistryStrategy: tag %d cannot have a component lifecycle" % lifecycle_id
			)
			invalid_component_ids[lifecycle_id] = true
			continue
		if not components.has(lifecycle_id):
			push_error(
				"ECSComponentRegistryStrategy: lifecycle registered for unknown component %d" % lifecycle_id
			)
			continue
		var lifecycle_for_validation: ECSComponentLifecycle = lifecycles[lifecycle_id]
		if not lifecycle_for_validation.supports_storage_type(components[lifecycle_id]):
			push_error(
				"ECSComponentRegistryStrategy: lifecycle for component %d does not support storage type %d" % [
					lifecycle_id, components[lifecycle_id]
				]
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
		var lifecycle: ECSComponentLifecycle = lifecycles.get(component_id, null)
		ecs.register_component(component_id, components[component_id], lifecycle)
