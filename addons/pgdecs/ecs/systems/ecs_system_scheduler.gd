class_name ECSSystemScheduler extends RefCounted

## Маршрутизирует run_group по hook: PHYSICS_PROCESS / PROCESS / MANUAL, частота hz.
## Порядок групп = порядок вызовов add_group.

enum ProcessHook { PHYSICS_PROCESS, PROCESS, MANUAL }

var _runner: ECSSystemRunner = null
var _group_order: Array[StringName] = []
var _physics_groups: Array[StringName] = []
var _process_groups: Array[StringName] = []
var _manual_groups: Dictionary = {}
var _group_enabled: Dictionary = {}
var _group_hz: Dictionary = {}
var _tickers: Dictionary = {}

func bind_runner(runner: ECSSystemRunner) -> void:
	_runner = runner
	if _runner == null:
		return
	_runner.set_group_order(_group_order)
	for group: StringName in _group_order:
		var hz: float = _group_hz.get(group, 0.0)
		if hz > 0.0 and not _tickers.has(group):
			_tickers[group] = ECSSystemGroupTicker.new(group, hz, _runner)

func add_group(group: StringName, hook: ProcessHook, hz: float = 0.0) -> void:
	if _group_enabled.has(group):
		push_error("ECSSystemScheduler.add_group: group '%s' already registered" % group)
		return
	_group_enabled[group] = true
	_group_hz[group] = hz
	_group_order.append(group)
	match hook:
		ProcessHook.PHYSICS_PROCESS:
			_physics_groups.append(group)
		ProcessHook.PROCESS:
			_process_groups.append(group)
		ProcessHook.MANUAL:
			_manual_groups[group] = true
	if hz > 0.0 and _runner != null:
		_tickers[group] = ECSSystemGroupTicker.new(group, hz, _runner)
	if _runner != null:
		_runner.set_group_order(_group_order)

func has_group(group: StringName) -> bool:
	return _group_enabled.has(group)

func set_group_enabled(group: StringName, enabled: bool) -> void:
	if not has_group(group):
		push_error("ECSSystemScheduler.set_group_enabled: unknown group '%s'" % group)
		return
	_group_enabled[group] = enabled

func is_group_enabled(group: StringName) -> bool:
	return _group_enabled.get(group, false)

func set_group_hz(group: StringName, hz: float) -> void:
	if not has_group(group):
		push_error("ECSSystemScheduler.set_group_hz: unknown group '%s'" % group)
		return
	_group_hz[group] = hz
	if hz <= 0.0:
		_tickers.erase(group)
	elif _tickers.has(group):
		(_tickers[group] as ECSSystemGroupTicker).set_hz(hz)
	elif _runner != null:
		_tickers[group] = ECSSystemGroupTicker.new(group, hz, _runner)

func tick_physics(delta: float) -> void:
	for group: StringName in _physics_groups:
		if not _group_enabled[group]:
			continue
		_tick_group(group, delta)

func tick_process(delta: float) -> void:
	for group: StringName in _process_groups:
		if not _group_enabled[group]:
			continue
		_tick_group(group, delta)

## Явный запуск группы — override: игнорирует enabled и hz.
## enabled влияет только на tick-пути (tick_physics / tick_process).
func fire_group(group: StringName, delta: float) -> void:
	if _runner == null:
		return
	if not _manual_groups.has(group):
		if OS.is_debug_build():
			push_warning("ECSSystemScheduler.fire_group: group '%s' is not MANUAL or not installed" % group)
		_runner.run_group(group, delta)
		return
	_tick_group(group, delta)

func get_physics_groups() -> Array[StringName]:
	return _physics_groups.duplicate()

func get_process_groups() -> Array[StringName]:
	return _process_groups.duplicate()

func get_manual_groups() -> Array[StringName]:
	var keys: Array[StringName] = []
	for key: Variant in _manual_groups.keys():
		keys.append(key as StringName)
	return keys

func clear() -> void:
	_group_order.clear()
	_physics_groups.clear()
	_process_groups.clear()
	_manual_groups.clear()
	_group_enabled.clear()
	_group_hz.clear()
	_tickers.clear()

func _tick_group(group: StringName, delta: float) -> void:
	if _tickers.has(group):
		(_tickers[group] as ECSSystemGroupTicker).tick(delta)
	elif _runner != null:
		_runner.run_group(group, delta)
