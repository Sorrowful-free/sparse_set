class_name ExampleLifecycleComponentRegistryStrategy extends ECSComponentRegistryStrategy

## Composition-root example для Node lifecycle: strategy собирает schema и уже настроенные adapters.
## Pool/PackedScene/root_path задаются на lifecycle objects перед ECSWorld.apply_profile.

enum Component {
	POSITION = 1,
	VISUAL_ROOT = 50,
	ANIMATION = 51,
}

@export var visual_root_lifecycle: ECSNodeLifecycle
@export var animation_lifecycle: ECSNodeLifecycle

func get_tags() -> Array[int]:
	return []

func get_components() -> Dictionary[int, ECSComponent.Type]:
	return {
		Component.POSITION: ECSComponent.Type.PACKED_VECTOR2,
		Component.VISUAL_ROOT: ECSComponent.Type.NODE2D,
		Component.ANIMATION: ECSComponent.Type.ANIMATION_PLAYER,
	}

func get_component_lifecycles() -> Dictionary[int, ECSComponentLifecycle]:
	var result: Dictionary[int, ECSComponentLifecycle] = {}
	if visual_root_lifecycle != null:
		result[Component.VISUAL_ROOT] = visual_root_lifecycle
	if animation_lifecycle != null:
		result[Component.ANIMATION] = animation_lifecycle
	return result
