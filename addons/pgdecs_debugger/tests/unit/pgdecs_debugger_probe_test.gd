extends GutTest
class_name PGDECSDebuggerProbeTest

const ProbeScript = preload("res://addons/pgdecs_debugger/runtime/pgdecs_debugger_probe.gd")
const MockRegistry = preload(
	"res://addons/pgdecs/ecs/tests/support/ecs_test_mock_component_registry_strategy.gd"
)

const POSITION_ID: int = 1
const VELOCITY_ID: int = 2


func _make_world() -> ECSWorld:
	var registry: ECSTestMockComponentRegistryStrategy = MockRegistry.new()
	registry.components_to_register = {
		POSITION_ID: ECSComponent.Type.PACKED_VECTOR2,
		VELOCITY_ID: ECSComponent.Type.PACKED_VECTOR2,
	}
	var profile := ECSWorldProfile.new()
	profile.component_registry_strategy = registry
	var world := ECSWorld.new()
	world.profile = profile
	add_child_autofree(world)
	return world


func _make_probe() -> PGDECSDebuggerRuntimeProbe:
	return add_child_autofree(ProbeScript.new()) as PGDECSDebuggerRuntimeProbe


func test_refresh_rejects_filter_overlap_before_querying() -> void:
	var world: ECSWorld = _make_world()
	var probe: PGDECSDebuggerRuntimeProbe = _make_probe()
	var result: Dictionary = probe.handle_refresh_entities_request({
		"world_id": world.get_instance_id(),
		"with": [POSITION_ID],
		"without": [POSITION_ID],
	})
	assert_false(bool(result.get("ok", true)))
	assert_true(str(result.get("error", "")).contains("both WITH and WITHOUT"))


func test_only_latest_query_snapshot_is_pageable() -> void:
	var world: ECSWorld = _make_world()
	var manager: ECSManager = world.get_ecs_manager()
	manager.create_entity([POSITION_ID])
	manager.create_entity([VELOCITY_ID])
	var probe: PGDECSDebuggerRuntimeProbe = _make_probe()
	var first_refresh: Dictionary = probe.handle_refresh_entities_request({
		"world_id": world.get_instance_id(),
		"with": [POSITION_ID],
		"without": [],
	})
	assert_true(bool(first_refresh.get("ok", false)), str(first_refresh.get("error", "")))
	var second_refresh: Dictionary = probe.handle_refresh_entities_request({
		"world_id": world.get_instance_id(),
		"with": [VELOCITY_ID],
		"without": [],
	})
	assert_true(bool(second_refresh.get("ok", false)), str(second_refresh.get("error", "")))

	var stale_page: Dictionary = probe.handle_get_entities_page_request({
		"world_id": world.get_instance_id(),
		"with": [POSITION_ID],
		"without": [],
		"page": 0,
	})
	assert_false(bool(stale_page.get("ok", true)))
	assert_true(str(stale_page.get("error", "")).contains("another world/filter"))

	var latest_page: Dictionary = probe.handle_get_entities_page_request({
		"world_id": world.get_instance_id(),
		"with": [VELOCITY_ID],
		"without": [],
		"page": 0,
	})
	assert_true(bool(latest_page.get("ok", false)), str(latest_page.get("error", "")))
	var payload: Dictionary = latest_page.get("payload", {})
	assert_eq(int(payload.get("total", 0)), 1)
	assert_eq(payload.get("with", []), [VELOCITY_ID])
