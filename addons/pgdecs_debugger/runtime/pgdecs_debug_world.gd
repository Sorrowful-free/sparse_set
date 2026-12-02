class_name PGDECSDebugWorld
extends ECSWorld

## Ready-made world for debugger/profiling runs. Create the world as this class
## from the start; there is no migration or replacement of an existing production runner.

const DebugSystemRunner = preload(
	"res://addons/pgdecs_debugger/runtime/pgdecs_debug_system_runner.gd"
)


func _create_system_runner() -> ECSSystemRunner:
	return DebugSystemRunner.new()
