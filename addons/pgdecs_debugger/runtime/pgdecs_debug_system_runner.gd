class_name PGDECSDebugSystemRunner
extends ECSSystemRunner

## Debugger-owned runner implementation with external per-system timing.
## Production systems and ECSSystemRunner contain no metrics state or branches.
##
## Tracing is enabled by default for every registered system. Time counters are
## cumulative and reset when consume_metrics_snapshot() reads them. matched_entities
## is a current query-match count at snapshot time, never a processed-entity count.

var _tracing_enabled_by_system_id: Dictionary[int, bool] = {}
var _metrics_by_system_id: Dictionary[int, Dictionary] = {}


func set_system_tracing_enabled(system: ECSSystemBase, enabled: bool) -> void:
	if system == null:
		return
	var system_id: int = system.get_instance_id()
	var previous: bool = is_system_tracing_enabled(system)
	_tracing_enabled_by_system_id[system_id] = enabled
	if previous != enabled:
		_reset_system_metrics(system_id)


func is_system_tracing_enabled(system: ECSSystemBase) -> bool:
	if system == null:
		return false
	return bool(_tracing_enabled_by_system_id.get(system.get_instance_id(), true))


## Reads matching metric rows and resets only those rows. Omit system_instance_id
## (or pass 0) to consume all rows in runner order. matched_entities is computed
## here, not per frame, because exact query matching allocates and is snapshot data.
func consume_metrics_snapshot(system_instance_id: int = 0) -> Array:
	var rows: Array = []
	for group: StringName in get_groups():
		for system: ECSSystemBase in get_systems_in_group(group):
			var system_id: int = system.get_instance_id()
			if system_instance_id != 0 and system_id != system_instance_id:
				continue
			rows.append(_serialize_system_metrics(system))
			_reset_system_metrics(system_id)
	return rows


func remove_system(system: ECSSystemBase) -> void:
	super.remove_system(system)
	if system == null:
		return
	var system_id: int = system.get_instance_id()
	_tracing_enabled_by_system_id.erase(system_id)
	_metrics_by_system_id.erase(system_id)


func clear() -> void:
	super.clear()
	_tracing_enabled_by_system_id.clear()
	_metrics_by_system_id.clear()


func run(delta: float) -> void:
	for group: StringName in get_groups():
		run_group(group, delta)


func run_group(group: StringName, delta: float) -> void:
	var systems: Array[ECSSystemBase] = get_systems_in_group(group)
	if systems.is_empty():
		return
	for system: ECSSystemBase in systems:
		if not system.enabled:
			continue
		if is_system_tracing_enabled(system):
			var process_start_usec: int = Time.get_ticks_usec()
			system.process_system(delta)
			_record_process_metrics(system, Time.get_ticks_usec() - process_start_usec)
		else:
			system.process_system(delta)
		_flush_after_system_measured(system)
	_flush_per_group_buffers_measured(systems)


func flush_manual_command_buffers() -> void:
	for group: StringName in get_groups():
		_flush_manual_buffers_measured(get_systems_in_group(group))


func _flush_after_system_measured(system: ECSSystemBase) -> void:
	if system.command_buffer_flush_mode != ECSSystemBase.CommandBufferFlushMode.PER_SYSTEM:
		return
	_execute_command_buffer_measured(system)


func _flush_per_group_buffers_measured(systems: Array[ECSSystemBase]) -> void:
	for system: ECSSystemBase in systems:
		if system.command_buffer_flush_mode != ECSSystemBase.CommandBufferFlushMode.PER_GROUP:
			continue
		_execute_command_buffer_measured(system)


func _flush_manual_buffers_measured(systems: Array[ECSSystemBase]) -> void:
	for system: ECSSystemBase in systems:
		if system.command_buffer_flush_mode != ECSSystemBase.CommandBufferFlushMode.MANUAL:
			continue
		_execute_command_buffer_measured(system)


func _execute_command_buffer_measured(system: ECSSystemBase) -> void:
	var buffer: ECSCommandBuffer = system.get_command_buffer()
	if not buffer.has_pending_commands():
		return
	if not is_system_tracing_enabled(system):
		buffer.execute()
		return
	var flush_start_usec: int = Time.get_ticks_usec()
	buffer.execute()
	_record_flush_metrics(system, Time.get_ticks_usec() - flush_start_usec)


func _record_process_metrics(system: ECSSystemBase, elapsed_usec: int) -> void:
	var metrics: Dictionary = _metrics_for_system(system)
	metrics["invocations"] = int(metrics.get("invocations", 0)) + 1
	metrics["process_system_time_usec"] = (
		int(metrics.get("process_system_time_usec", 0)) + maxi(0, elapsed_usec)
	)


func _record_flush_metrics(system: ECSSystemBase, elapsed_usec: int) -> void:
	var metrics: Dictionary = _metrics_for_system(system)
	metrics["command_buffer_flush_time_usec"] = (
		int(metrics.get("command_buffer_flush_time_usec", 0)) + maxi(0, elapsed_usec)
	)


func _metrics_for_system(system: ECSSystemBase) -> Dictionary:
	var system_id: int = system.get_instance_id()
	if not _metrics_by_system_id.has(system_id):
		_metrics_by_system_id[system_id] = {
			"invocations": 0,
			"process_system_time_usec": 0,
			"command_buffer_flush_time_usec": 0,
		}
	return _metrics_by_system_id[system_id]


func _serialize_system_metrics(system: ECSSystemBase) -> Dictionary:
	var system_id: int = system.get_instance_id()
	var metrics: Dictionary = _metrics_by_system_id.get(system_id, {}).duplicate()
	metrics["system_instance_id"] = system_id
	metrics["tracing_enabled"] = is_system_tracing_enabled(system)
	metrics["invocations"] = int(metrics.get("invocations", 0))
	metrics["process_system_time_usec"] = int(metrics.get("process_system_time_usec", 0))
	metrics["command_buffer_flush_time_usec"] = int(metrics.get("command_buffer_flush_time_usec", 0))
	metrics["total_time_usec"] = (
		int(metrics["process_system_time_usec"]) + int(metrics["command_buffer_flush_time_usec"])
	)
	var query: ECSQuery = _public_query_for_system(system)
	metrics["matched_entities_available"] = query != null
	metrics["matched_entities"] = query.get_entity_ids().size() if query != null else null
	return metrics


func _reset_system_metrics(system_id: int) -> void:
	_metrics_by_system_id.erase(system_id)


func _public_query_for_system(system: ECSSystemBase) -> ECSQuery:
	var chunk_system: ECSSystemChunkBase = system as ECSSystemChunkBase
	if chunk_system != null:
		return chunk_system.get_query()
	if not _has_zero_arg_method(system, "get_query"):
		return null
	var query_variant: Variant = system.call("get_query")
	return query_variant as ECSQuery


func _has_zero_arg_method(object: Object, method_name: String) -> bool:
	if not object.has_method(method_name):
		return false
	for method_variant in object.get_method_list():
		var method: Dictionary = method_variant
		if str(method.get("name", "")) != method_name:
			continue
		var args: Array = method.get("args", [])
		var default_args: Array = method.get("default_args", [])
		return args.size() == default_args.size()
	return false
