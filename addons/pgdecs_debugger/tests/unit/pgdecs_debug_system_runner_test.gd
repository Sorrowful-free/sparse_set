extends GutTest
class_name PGDECSDebugSystemRunnerTest

const DebugSystemRunner = preload(
	"res://addons/pgdecs_debugger/runtime/pgdecs_debug_system_runner.gd"
)
const DebugWorldScript = preload("res://addons/pgdecs_debugger/runtime/pgdecs_debug_world.gd")

const POSITION_ID: int = 1


class SpawnSystem extends ECSSystemBase:
	func process_system(_delta: float) -> void:
		get_command_buffer().create_entity([POSITION_ID])


class PlainCountSystem extends ECSSystemBase:
	var update_count: int = 0

	func process_system(_delta: float) -> void:
		update_count += 1


class PositionChunkSystem extends ECSSystemChunkBase:
	func build_query() -> ECSQuery:
		return ECSQueryBuilder.new().with_component(POSITION_ID).build(get_ecs_manager())

	func process_chunk(_chunk: ECSQueryChunk, _delta: float) -> void:
		pass


func _make_manager() -> ECSManager:
	var ecs: ECSManager = ECSManager.new()
	ecs.register_component(POSITION_ID, ECSComponent.Type.PACKED_VECTOR2)
	return ecs


func test_debug_world_factory_creates_debug_runner_and_production_world_does_not() -> void:
	var debug_world: ECSWorld = add_child_autofree(DebugWorldScript.new())
	var production_world: ECSWorld = add_child_autofree(ECSWorld.new())
	assert_not_null(debug_world.get_system_runner() as DebugSystemRunner)
	assert_null(production_world.get_system_runner() as DebugSystemRunner)


func test_debug_runner_measures_process_plus_flush_and_resets_on_read() -> void:
	var ecs: ECSManager = _make_manager()
	var system: SpawnSystem = SpawnSystem.new(ecs)
	var runner = DebugSystemRunner.new()
	runner.add_system(system)
	assert_true(runner.is_system_tracing_enabled(system), "tracing is enabled by default")

	runner.run(0.0)
	var rows: Array = runner.consume_metrics_snapshot(system.get_instance_id())
	assert_eq(rows.size(), 1)
	var metrics: Dictionary = rows[0]
	assert_eq(int(metrics.get("invocations", 0)), 1)
	assert_true(metrics.has("process_system_time_usec"))
	assert_true(metrics.has("command_buffer_flush_time_usec"))
	assert_eq(
		int(metrics.get("total_time_usec", -1)),
		int(metrics.get("process_system_time_usec", 0))
		+ int(metrics.get("command_buffer_flush_time_usec", 0))
	)
	assert_false(metrics.has("entities_processed"))
	assert_false(metrics.has("chunks_processed"))

	var reset_rows: Array = runner.consume_metrics_snapshot(system.get_instance_id())
	assert_eq(int((reset_rows[0] as Dictionary).get("invocations", -1)), 0)


func test_debug_runner_tracing_toggle_stops_and_resumes_time_measurement() -> void:
	var ecs: ECSManager = _make_manager()
	var system: PlainCountSystem = PlainCountSystem.new(ecs)
	var runner = DebugSystemRunner.new()
	runner.add_system(system)

	runner.set_system_tracing_enabled(system, false)
	runner.run(0.0)
	var disabled_rows: Array = runner.consume_metrics_snapshot(system.get_instance_id())
	assert_eq(system.update_count, 1)
	assert_eq(int((disabled_rows[0] as Dictionary).get("invocations", -1)), 0)

	runner.set_system_tracing_enabled(system, true)
	runner.run(0.0)
	var enabled_rows: Array = runner.consume_metrics_snapshot(system.get_instance_id())
	assert_eq(system.update_count, 2)
	assert_eq(int((enabled_rows[0] as Dictionary).get("invocations", -1)), 1)


func test_matched_entities_is_current_query_match_count_when_public_query_exists() -> void:
	var ecs: ECSManager = _make_manager()
	ecs.create_entity([POSITION_ID])
	ecs.create_entity([POSITION_ID])
	var chunk_system: PositionChunkSystem = PositionChunkSystem.new(ecs)
	var plain_system: PlainCountSystem = PlainCountSystem.new(ecs)
	var runner = DebugSystemRunner.new()
	runner.add_system(chunk_system)
	runner.add_system(plain_system)

	runner.run(0.0)
	var rows: Array = runner.consume_metrics_snapshot()
	var chunk_metrics: Dictionary = {}
	var plain_metrics: Dictionary = {}
	for row_variant in rows:
		var row: Dictionary = row_variant
		if int(row.get("system_instance_id", 0)) == chunk_system.get_instance_id():
			chunk_metrics = row
		if int(row.get("system_instance_id", 0)) == plain_system.get_instance_id():
			plain_metrics = row
	assert_false(chunk_metrics.is_empty())
	assert_true(bool(chunk_metrics.get("matched_entities_available", false)))
	assert_eq(int(chunk_metrics.get("matched_entities", -1)), 2)
	assert_false(plain_metrics.is_empty())
	assert_false(bool(plain_metrics.get("matched_entities_available", true)))
	assert_null(plain_metrics.get("matched_entities"))
