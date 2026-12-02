# PGDECS Debugger

Editor debugger addon for `addons/pgdecs` ECS worlds.

When the plugin is enabled it installs the `PGDECSDebuggerProbe` autoload in the running game and adds a **PGDECS** tab to the editor debugger. The tab supports several ECS worlds, schema inspection, filtered entity snapshots, entity mutation, entity create/destroy, an archetype explorer, a systems panel and, for worlds created as `PGDECSDebugWorld`, execution profiling.

## Entity list and inspector

The tab can:

- discover `ECSWorld` nodes in the running `SceneTree`;
- inspect registered component/tag schema, storage types and managed Node lifecycle metadata;
- build a read-only query filter from WITH/WITHOUT id lists;
- refresh a server-side sorted entity snapshot and page through it without re-running the query;
- inspect one selected entity, including archetype composition, tags and component value summaries;
- optionally poll only the selected entity at 1-5 Hz.

Object values are serialized as summaries only. Object references themselves are never sent through the debugger protocol.

## Entity surgery

The inspector stages one mutation batch for the selected entity. A batch is a list of operations:

- `add` a missing registered component or tag;
- `remove` a present component or tag;
- `set` the value of an editable component.

Bool, int, float, string, Vector2, Vector3, Vector4, Color, Rect2, Rect2i, Transform2D and Transform3D use structured controls. Other editable value storage types use validated Godot variant text. `NODEPATH` is a value type, not a Node reference, and is edited as plain path text such as `/root/world/player`; display and editing round-trip without a `NodePath("...")` wrapper. `PACKED_*` storage types represent scalar component values.

Validation uses canonical execution ordering, not staging order: adds, then sets, then removes. Therefore `[set, add]` for the same missing component is valid, just like `[add, set]`. When an add has a paired set, the mutation system passes the value to `ECSCommandBuffer.add_component(..., initial_value)` instead of adding a default and silently replacing it. This is important for managed Node lifecycle hooks.

Structural conflicts such as add+remove for the same id are rejected. Validation happens again at the execution tick against live world state, immediately before commands are enqueued. This avoids trusting a stale inspector snapshot for dead entities, final-component removal and current composition.

### Reference editing and lifecycle ownership

Unmanaged Node-derived reference components can be repointed through a text NodePath. Runtime validation resolves the path in the running world, accepts absolute paths or paths relative to the `ECSWorld`, and checks the concrete Node type against typed storage such as `NODE2D`, `TIMER` or `AREA_3D`.

Resource, PackedScene, generic Object and RefCounted storage remains read-only.

Managed Node components are different from unmanaged references. If a component id has a registered `ECSNodeLifecycle`, direct `set` replacement is rejected because replacing the reference would bypass `on_destroy` for the old owned Node. Use an intentional replacement workflow instead: remove in one validated batch, then add with the new initial value in a later batch. Removing a managed component or destroying its entity is not a lifecycle bypass: PGDECS 2.7 invokes the registered `on_destroy` automatically.

Removing an unmanaged reference component is a potential ownership bypass. The editor requires confirmation and sends `allow_reference_lifecycle_bypass=true`; runtime validation rejects the batch without it. The same runtime rule applies to unmanaged Node, Resource and Object references because core cannot know whether the object is borrowed or externally owned.

If a batch removes the final component/tag, pgdecs implicitly destroys the entity because empty entities do not exist. The editor warns and asks for confirmation, then sends `allow_implicit_destroy=true`; runtime validation rejects the batch without it. The authoritative check is performed close to execution, so a stale inspector snapshot cannot silently bypass the guard.

There is no rollback transaction. Validation is strict before enqueueing, but gameplay side effects and later command execution are not rollback-protected.

## Create entity

The **Create entity** dialog selects a composition and optional initial values in one request. Initial values use one `component_id=value` line per component. Node references use a NodePath; other values use the same variant text syntax as the inspector.

Creation is deferred through the debugger mutation system and normal command-buffer flush. The response deliberately does not resolve or report the real entity id. Refresh or filter the entity list to find the new entity.

Implementation details and limits:

- unmanaged component initial values are applied through post-create `set_component` commands in the same command buffer;
- managed Node components with explicit initial values are added after creation through `add_component(..., initial_value)`, so lifecycle `on_create` receives the value atomically;
- managed Node components without explicit values must remain in the bootstrap composition. Their `ENTITY_CREATE` hook can therefore run before post-create unmanaged initial values; this is the existing core create-API limitation, not a debugger ordering guarantee;
- a create composition cannot safely consist only of managed Node components with explicit initial values, because core `create_entity` has no initial-value map. Such a request is rejected with a clear error. Include a tag, unmanaged component, or managed component without an explicit value as the bootstrap composition;
- command ordering inside the buffer is preserved, but there is still no rollback transaction.

## Destroy entity

**Destroy entity** is a separate deferred operation with explicit editor confirmation. It is raw ECS destroy from the debugger perspective: the debugger does not implement gameplay intent lifecycle and does not release external objects itself.

Managed Node components are safe with respect to their registered contract because PGDECS 2.7 invokes `on_destroy` automatically. Unmanaged Node/Resource/Object references are only cleared from ECS storage; gameplay ownership, pooling or teardown is bypassed unless the game handles it elsewhere. Runtime destroy warnings distinguish these unmanaged references from managed lifecycle components.

Runtime validation requires explicit confirmation (`confirm_destroy=true`) and re-checks that the entity is alive at execution time.

## Archetype explorer

The **Archetypes** tab lists registered archetypes with:

- component/tag composition;
- live entity count;
- live chunk count.

Activating a row or pressing **Use as entity filter** applies the exact archetype as an entity-list query: WITH every id in the archetype and WITHOUT every other registered schema id. The explorer uses read-only public observability APIs.

## Systems panel

The **Systems** tab lists gameplay systems grouped by runner run group. For every system it shows enabled state, scheduling state (`process`, `physics`, `manual` or `unscheduled`), worker-pool configuration and, for chunk systems, the query definition. Manual-only systems are displayed as manual; the debugger does not invent scheduling for them.

The debugger-owned mutation system is hidden from this list because it is tooling infrastructure rather than gameplay.

**Use as entity filter** applies a chunk system's query WITH/WITHOUT ids to the entity list. Systems without a query honestly report `N/A`.

Enable/disable intents are available for every world. They are queued as debugger-controlled intents and are applied by the mutation system when it runs at the end of its selected ticking group. They are not written directly in the editor debugger message tick. Consequently a system earlier in the same group may run one final time before a disable intent takes effect.

## Debug world profiling

Profiling is available only when the world is created as `PGDECSDebugWorld` from the start:

```gdscript
var world := PGDECSDebugWorld.new()
```

`PGDECSDebugWorld` is a ready-made `ECSWorld` subclass in `addons/pgdecs_debugger`. It overrides the core `_create_system_runner()` factory hook and creates `PGDECSDebugSystemRunner`. There is no migration or replacement of an already running production runner. Ordinary `ECSWorld` instances use the production runner, expose no profiling payload fields, and the editor hides tracing/metrics controls for them entirely.

The production core systems and production `ECSSystemRunner` own no metrics state and perform no metrics branches. `PGDECSDebugSystemRunner` is a separate runner implementation in the debugger addon; it measures externally around the same `process_system` and command-buffer flush calls it performs itself.

Tracing is enabled per system by default. The tracing toggle is deferred through the same frame-end mutation-intent path as enable/disable and retargets the debug runner rather than mutating systems.

Metrics use a cumulative reset-on-read model. `read_system_metrics` resets every system included in that response. This assumes a single metrics consumer; running multiple independent profiler consumers will make them reset each other's data.

Returned timing fields are cumulative microseconds since the last reset:

- `invocations`;
- `process_system_time_usec`;
- `command_buffer_flush_time_usec`;
- `total_time_usec`, exactly the sum of process and flush time.

`matched_entities` is the number of entities that currently match the system's public query at snapshot serialization time. It is not the number of entities actually processed, and change detection or worker execution does not alter its meaning. It is computed only when a snapshot is serialized. For `ECSSystemChunkBase` the public `get_query()` API is used; a non-chunk system can additionally expose a compatible zero-argument public `get_query()`. If no public query exists, `matched_entities` is `null` and `matched_entities_available` is false.

The profiler intentionally does not report `entities_processed`, chunk counts, worker-lane counters or worker task counts. External measurement cannot know those values honestly for every system, so they are omitted rather than faked.

## Mutation execution architecture

Mutation code lives only in `addons/pgdecs_debugger`. `PGDECSDebuggerMutationSystem` is a runtime `ECSSystemBase` owned by the debugger addon. The probe lazily attaches one instance per `ECSWorld` to a ticking run group:

1. `frame`, when that group is scheduled in either ticking hook;
2. otherwise the last scheduled PROCESS group;
3. otherwise the last scheduled PHYSICS group.

Manual groups are not invented or used for mutation scheduling. If no ticking PROCESS/PHYSICS group exists, mutation requests fail with a clear error. The system is appended to the selected group and enqueues structural changes only into its own `ECSCommandBuffer`. It never calls `execute()`; `ECSSystemRunner` performs the flush according to normal flush semantics.

Accepted batches intentionally have no immediate success response. On the next mutation-system tick they are validated and enqueued; validation errors are emitted then. On a following tick, after the runner had an opportunity to flush, successful batches report `committed`. `committed` means the commands passed strict preconditions and were handed to the normal runner flush. It is not an all-or-nothing transaction claim and not a rollback guarantee.

At most one entity batch is pending for a world+entity. Create is conservative and allows one pending debugger create batch per world.

## Protocol

Debugger capture prefix: `pgdecs_debugger`.

Editor requests use `pgdecs_debugger:<operation>` and carry a dictionary with `request_id`, `op`, and operation-specific fields. Runtime responses use `pgdecs_debugger:response` and echo `request_id`/`op` plus `ok`, `payload` or `error`.

Read operations: `ping`, `list_worlds`, `get_schema`, `refresh_entities`, `get_entities_page`, `get_entity`, `list_archetypes`, `list_systems`, `read_system_metrics`.

Deferred operations: `apply_entity_mutation`, `create_entity`, `destroy_entity`, `set_system_enabled`, `set_system_tracing`.

### `apply_entity_mutation`

```gdscript
{
	"request_id": 123,
	"op": "apply_entity_mutation",
	"world_id": 456789,
	"entity_id": 123456789,
	"allow_implicit_destroy": false,
	"allow_reference_lifecycle_bypass": false,
	"operations": [
		{"op": "add", "component_id": 2},
		{"op": "set", "component_id": 2, "value": 42},
		{"op": "remove", "component_id": 7},
	],
}
```

Operation shapes are exactly:

```gdscript
{"op": "add", "component_id": int}
{"op": "remove", "component_id": int}
{"op": "set", "component_id": int, "value": Variant}
```

For unmanaged Node reference storage, `value` is NodePath text. It is resolved and validated in the runtime before enqueueing. Managed Node storage rejects direct set.

### `create_entity`

```gdscript
{
	"request_id": 124,
	"op": "create_entity",
	"world_id": 456789,
	"components": [
		{"component_id": 2, "has_value": true, "value": 42},
		{"component_id": 5, "has_value": true, "value": "/root/world/player"},
		{"component_id": 100},
	],
}
```

Every entry needs `component_id`. `has_value` distinguishes an explicit initial value from storage default creation. Tags cannot have values. The success payload intentionally does not contain the real entity id.

### `destroy_entity`

```gdscript
{
	"request_id": 125,
	"op": "destroy_entity",
	"world_id": 456789,
	"entity_id": 123456789,
	"confirm_destroy": true,
}
```

### Systems operations

```gdscript
{"op": "list_systems", "world_id": 456789}
{"op": "set_system_enabled", "world_id": 456789, "system_instance_id": 111, "enabled": false}
{"op": "set_system_tracing", "world_id": 456789, "system_instance_id": 111, "tracing_enabled": true}
{"op": "read_system_metrics", "world_id": 456789, "system_instance_id": 111}
```

`system_instance_id` may be omitted from `read_system_metrics` to read and reset all visible gameplay systems. Both metrics operations reject ordinary production `ECSWorld` instances; use `PGDECSDebugWorld` for profiling runs.

## Out of scope

No pause control, mutation history/event stream, undo/redo, schema mutation, universal lifecycle adapter, gameplay intent execution by the debugger, or rollback transaction.
