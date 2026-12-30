extends RefCounted

class_name GameComponents

const POSITION_COMPONENT_ID: int = 1

var PositionComponent: ECSComponentPackedVector2Array

func _init(ecs_manager: ECSManager) -> void:
	ecs_manager.register_component(POSITION_COMPONENT_ID, ECSComponent.Type.PACKED_VECTOR2)
	PositionComponent = ecs_manager.get_component_array(POSITION_COMPONENT_ID) as ECSComponentPackedVector2Array
