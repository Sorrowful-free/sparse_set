extends Node
class_name ECSWorld

## Мир ECS: менеджер, раннер систем и scheduler по profile.
## Запуск через [@export var profile] или [method apply_profile] (один раз).
## Порядок применения profile: register_components → scene blueprint →
## register_system_groups → register_systems.

@export var profile: ECSWorldProfile
@export var scene_world_blueprint: ECSSceneWorldBlueprint

var _ecs_manager: ECSManager
var _system_runner: ECSSystemRunner
var _system_scheduler: ECSSystemScheduler
var _profile_applied: bool = false

func _ready() -> void:
	_init_runtime()
	set_physics_process(true)
	if profile != null:
		apply_profile(profile)
	elif OS.is_debug_build():
		push_warning("ECSWorld: profile is not set")

func _physics_process(delta: float) -> void:
	_system_scheduler.tick_physics(delta)

func _process(delta: float) -> void:
	_system_scheduler.tick_process(delta)
	if _system_runner != null:
		_system_runner.flush_manual_command_buffers()
	if _ecs_manager != null and _ecs_manager.auto_gc_archetypes:
		_ecs_manager.flush_archetype_gc_if_pending()

func _init_runtime() -> void:
	if _ecs_manager == null:
		_ecs_manager = ECSManager.new()
	_ecs_manager.set_world(self)
	if _system_runner == null:
		_system_runner = ECSSystemRunner.new()
	if _system_scheduler == null:
		_system_scheduler = ECSSystemScheduler.new()
	_system_scheduler.bind_runner(_system_runner)

func is_profile_applied() -> bool:
	return _profile_applied

## Регистрация component id: storage type + опциональный lifecycle.
## Канонический вызов — из ECSWorldProfile.register_components.
func register_component(
	component_id: int,
	component_type: ECSComponent.Type,
	component_lifecycle: ECSComponentLifecycle = null
) -> void:
	_init_runtime()
	_ecs_manager.register_component(component_id, component_type, component_lifecycle)

## Регистрация tag id (membership без данных).
func register_tag(tag_id: int) -> void:
	_init_runtime()
	_ecs_manager.register_tag(tag_id)

## Объявление run group: hook, частота hz (0 = каждый tick hook).
## Порядок вызовов = порядок выполнения групп внутри hook.
func add_system_group(
	group: StringName,
	hook: ECSSystemScheduler.ProcessHook,
	hz: float = 0.0
) -> void:
	_init_runtime()
	_system_scheduler.add_group(group, hook, hz)

func set_system_group_enabled(group: StringName, enabled: bool) -> void:
	_init_runtime()
	_system_scheduler.set_group_enabled(group, enabled)

func set_system_group_hz(group: StringName, hz: float) -> void:
	_init_runtime()
	_system_scheduler.set_group_hz(group, hz)

## Добавление системы в заранее объявленную run group.
## run_group = &"" → берётся system.run_group.
func add_system(system: ECSSystemBase, run_group: StringName = &"") -> void:
	_init_runtime()
	if system == null:
		push_error("ECSWorld.add_system: system is null")
		return
	var group: StringName = run_group if run_group != &"" else system.run_group
	if not _system_scheduler.has_group(group):
		push_error(
			"ECSWorld.add_system: group '%s' is not registered (add_system_group first)" % group
		)
		return
	system.run_group = group
	_system_runner.add_system(system, group)

func apply_profile(world_profile: ECSWorldProfile) -> void:
	if _profile_applied:
		if OS.is_debug_build():
			push_warning("ECSWorld.apply_profile: profile already applied, ignoring")
		return
	_init_runtime()
	profile = world_profile
	if not _ecs_manager.is_schema_registered():
		world_profile.register_components(_ecs_manager)
		_warn_empty_schema(world_profile)
	_build_scene_world()
	world_profile.register_system_groups(self)
	world_profile.register_systems(self)
	_profile_applied = true

func _build_scene_world() -> void:
	if scene_world_blueprint == null:
		return
	if scene_world_blueprint.get_parent() != self:
		push_error("ECSWorld: scene_world_blueprint must be a child of this ECSWorld")
		return
	scene_world_blueprint.build_world(_ecs_manager)

func _warn_empty_schema(world_profile: ECSWorldProfile) -> void:
	if not OS.is_debug_build():
		return
	if world_profile != null and not _ecs_manager.is_schema_registered():
		push_warning(
			"ECSWorld.apply_profile: profile registered no components or tags"
		)

func get_ecs_manager() -> ECSManager:
	return _ecs_manager

func get_system_runner() -> ECSSystemRunner:
	return _system_runner

func get_system_scheduler() -> ECSSystemScheduler:
	return _system_scheduler

## Явный запуск группы. Override: игнорирует enabled и hz группы.
func run_system_group(group: StringName, delta: float) -> void:
	if _system_scheduler != null:
		_system_scheduler.fire_group(group, delta)

func reset_world() -> void:
	if _ecs_manager != null:
		_ecs_manager.reset()
	if _system_runner != null:
		_system_runner.clear()
	if _system_scheduler != null:
		_system_scheduler.clear()
	_profile_applied = false
