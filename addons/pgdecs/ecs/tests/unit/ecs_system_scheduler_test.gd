extends GutTest
class_name ECSSystemSchedulerTest

const POSITION_ID: int = 1

class TickCountSystem extends ECSSystemBase:
	var tick_count: int = 0
	func process_system(_delta: float) -> void:
		tick_count += 1

class OrderSystem extends ECSSystemBase:
	var group_name: StringName
	var log: Array[StringName]
	func process_system(_delta: float) -> void:
		log.append(group_name)

func test_physics_and_process_hook_routing() -> void:
	var ecs: ECSManager = ECSManager.new()
	var runner := ECSSystemRunner.new()
	var scheduler := ECSSystemScheduler.new()
	scheduler.bind_runner(runner)

	scheduler.add_group(&"physics_grp", ECSSystemScheduler.ProcessHook.PHYSICS_PROCESS)
	scheduler.add_group(&"process_grp", ECSSystemScheduler.ProcessHook.PROCESS)

	var physics_sys := TickCountSystem.new(ecs)
	physics_sys.run_group = &"physics_grp"
	runner.add_system(physics_sys, &"physics_grp")

	var process_sys := TickCountSystem.new(ecs)
	process_sys.run_group = &"process_grp"
	runner.add_system(process_sys, &"process_grp")

	scheduler.tick_physics(0.016)
	assert_eq(physics_sys.tick_count, 1)
	assert_eq(process_sys.tick_count, 0)

	scheduler.tick_process(0.016)
	assert_eq(process_sys.tick_count, 1)

func test_declaration_order_within_process_hook() -> void:
	var ecs: ECSManager = ECSManager.new()
	var runner := ECSSystemRunner.new()
	var scheduler := ECSSystemScheduler.new()
	scheduler.bind_runner(runner)
	var order_log: Array[StringName] = []

	scheduler.add_group(&"first", ECSSystemScheduler.ProcessHook.PROCESS)
	scheduler.add_group(&"second", ECSSystemScheduler.ProcessHook.PROCESS)

	var first := OrderSystem.new(ecs)
	first.group_name = &"first"
	first.log = order_log
	first.run_group = &"first"
	runner.add_system(first, &"first")

	var second := OrderSystem.new(ecs)
	second.group_name = &"second"
	second.log = order_log
	second.run_group = &"second"
	runner.add_system(second, &"second")

	scheduler.tick_process(0.0)
	assert_eq(order_log.size(), 2)
	assert_eq(order_log[0], &"first")
	assert_eq(order_log[1], &"second")

func test_hz_accumulator() -> void:
	var ecs: ECSManager = ECSManager.new()
	var runner := ECSSystemRunner.new()
	var scheduler := ECSSystemScheduler.new()
	scheduler.bind_runner(runner)
	scheduler.add_group(&"throttled", ECSSystemScheduler.ProcessHook.PROCESS, 10.0)

	var sys := TickCountSystem.new(ecs)
	sys.run_group = &"throttled"
	runner.add_system(sys, &"throttled")

	scheduler.tick_process(1.0)
	assert_eq(sys.tick_count, 10)

func test_manual_fire_group() -> void:
	var ecs: ECSManager = ECSManager.new()
	var runner := ECSSystemRunner.new()
	var scheduler := ECSSystemScheduler.new()
	scheduler.bind_runner(runner)
	scheduler.add_group(&"manual_grp", ECSSystemScheduler.ProcessHook.MANUAL)

	var sys := TickCountSystem.new(ecs)
	sys.run_group = &"manual_grp"
	runner.add_system(sys, &"manual_grp")

	scheduler.tick_process(0.016)
	assert_eq(sys.tick_count, 0)
	scheduler.fire_group(&"manual_grp", 0.016)
	assert_eq(sys.tick_count, 1)

func test_set_group_hz_runtime() -> void:
	var ecs: ECSManager = ECSManager.new()
	var runner := ECSSystemRunner.new()
	var scheduler := ECSSystemScheduler.new()
	scheduler.bind_runner(runner)
	scheduler.add_group(&"net", ECSSystemScheduler.ProcessHook.PROCESS, 20.0)

	var sys := TickCountSystem.new(ecs)
	sys.run_group = &"net"
	runner.add_system(sys, &"net")

	scheduler.set_group_hz(&"net", 10.0)
	for _i in range(3):
		scheduler.tick_process(0.1)
	assert_eq(sys.tick_count, 3)

func test_disabled_group_does_not_tick() -> void:
	var ecs: ECSManager = ECSManager.new()
	var runner := ECSSystemRunner.new()
	var scheduler := ECSSystemScheduler.new()
	scheduler.bind_runner(runner)
	scheduler.add_group(&"gated", ECSSystemScheduler.ProcessHook.PROCESS)

	var sys := TickCountSystem.new(ecs)
	sys.run_group = &"gated"
	runner.add_system(sys, &"gated")

	scheduler.set_group_enabled(&"gated", false)
	scheduler.tick_process(0.016)
	assert_eq(sys.tick_count, 0)
	scheduler.set_group_enabled(&"gated", true)
	scheduler.tick_process(0.016)
	assert_eq(sys.tick_count, 1)

func test_duplicate_group_rejected() -> void:
	var scheduler := ECSSystemScheduler.new()
	scheduler.add_group(&"dup", ECSSystemScheduler.ProcessHook.PROCESS)
	scheduler.add_group(&"dup", ECSSystemScheduler.ProcessHook.PHYSICS_PROCESS)
	assert_eq(scheduler.get_physics_groups().size(), 0)
	assert_eq(scheduler.get_process_groups().size(), 1)
	assert_push_error("already registered")

func test_groups_added_before_bind_runner_replay_on_bind() -> void:
	var ecs: ECSManager = ECSManager.new()
	var scheduler := ECSSystemScheduler.new()
	scheduler.add_group(&"throttled", ECSSystemScheduler.ProcessHook.PROCESS, 10.0)
	scheduler.add_group(&"other", ECSSystemScheduler.ProcessHook.PROCESS)
	scheduler.set_group_hz(&"other", 5.0)

	var runner := ECSSystemRunner.new()
	scheduler.bind_runner(runner)
	assert_eq(runner.get_group_order(), [&"throttled", &"other"])

	var throttled := TickCountSystem.new(ecs)
	throttled.run_group = &"throttled"
	runner.add_system(throttled, &"throttled")
	var other := TickCountSystem.new(ecs)
	other.run_group = &"other"
	runner.add_system(other, &"other")

	scheduler.tick_process(1.0)
	assert_eq(throttled.tick_count, 10)
	assert_eq(other.tick_count, 5)
