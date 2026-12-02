# PGDECS Debugger

Editor debugger addon for `addons/pgdecs` ECS worlds.

## Iteration 1: Observable Core

When the plugin is enabled it installs the `PGDECSDebuggerProbe` autoload in the running game and adds a **PGDECS** tab to the editor debugger. The tab can:

- discover `ECSWorld` nodes in the running `SceneTree`;
- inspect registered component/tag schema and storage types;
- build a read-only query filter from WITH/WITHOUT id lists;
- refresh a server-side sorted entity snapshot and page through it without re-running the query;
- inspect one selected entity, including archetype composition, tags and component value summaries;
- optionally poll only the selected entity at 1-5 Hz.

## Iteration 2: Entity Surgery

The tab can stage one mutation batch for the selected entity. A batch is a list of operations:

- `add` a missing registered component or tag;
- `remove` a present component or tag;
- `set` the value of an editable component.

Selecting a present component/tag row or a missing schema row in the inspector shows the composition action below the inspector. Selecting a component row also shows a value editor. Bool, int, float, string, Vector2, Vector3, Vector4, Color, Rect2, Rect2i, Transform2D and Transform3D use structured controls. Other editable value storage types use validated Godot variant text. Reference/object storage (`RESOURCE`, `NODE`, `OBJECT`, `REFCOUNTED` and typed object subtypes) is read-only in this iteration. `NODEPATH` is a value type and is editable through validated text. `PACKED_*` storage types represent scalar component values; for example `PACKED_VECTOR2` is one Vector2, not a PackedVector2Array.

Component add uses the storage default value. To initialize it, stage `add` first and then stage a separate `set` for the same component in the same batch. The editor replaces an existing staged `set` instead of creating duplicates. Structural conflicts such as add+remove for the same id are rejected by runtime validation. At command execution the system orders adds before sets and removes, preserving the required add-before-set dependency while avoiding a temporary empty composition when a batch replaces the final component/tag.

The batch panel lists staged operations and supports Apply, Discard and removing a selected staged operation. Apply is disabled while a mutation response is pending. If the batch removes the final component/tag, the editor shows a warning and asks for confirmation because pgdecs does not allow empty entities: the removal implicitly destroys the entity. After a successful response the selected entity snapshot is refreshed; if it died, the inspector says so.

## Mutation execution architecture

Mutation code lives only in `addons/pgdecs_debugger`. `PGDECSDebuggerMutationSystem` is a runtime `ECSSystemBase` owned by the debugger addon. The probe lazily attaches one instance per `ECSWorld` to a ticking run group:

1. `frame`, when that group is scheduled in either ticking hook;
2. otherwise the last scheduled PROCESS group;
3. otherwise the last scheduled PHYSICS group.

Manual groups are not invented or used. If no ticking PROCESS/PHYSICS group exists, `apply_entity_mutation` fails with a clear error. The system is appended to the selected group and enqueues structural changes only into its own `ECSCommandBuffer`. It never calls `execute()`; `ECSSystemRunner` performs the flush after `process_system` according to the normal PER_SYSTEM mode.

Execution is strictly validated at the execution tick, immediately before commands are enqueued. Validation uses the full int64 entity handle and current world state. Errors include a dead entity, unregistered id, adding an existing id, removing a missing id, setting a missing id without an earlier `add` in the same batch, setting a tag, duplicate sets, conflicting add/remove structural operations, read-only reference/object values and Variant type mismatches.

There is no rollback transaction. Validation is strict before enqueueing, but gameplay intent side effects are outside the debugger and later command execution is not rollback-protected.

Managed and unmanaged Node components are not equivalent. A managed Node component has a registered `ECSNodeLifecycle`; removing it or destroying its entity invokes `on_destroy`, so debugger removal is not a lifecycle bypass. An unmanaged Node/reference component has no such hook: removing the component or destroying the entity only clears the ECS reference and can bypass gameplay ownership such as pool release or explicit teardown. Treat those mutations as an explicit bypass and ensure the gameplay owner releases the object separately.

## Protocol

Debugger capture prefix: `pgdecs_debugger`.

Editor requests use `pgdecs_debugger:<operation>` and carry a dictionary with `request_id`, `op`, and operation-specific fields. Runtime responses use `pgdecs_debugger:response` and echo `request_id`/`op` plus `ok`, `payload` or `error`.

Read operations: `ping`, `list_worlds`, `get_schema`, `refresh_entities`, `get_entities_page`, `get_entity`.

`get_entity` component entries include a raw `value` field only for editable non-reference value storage. Objects are still serialized as read-only summaries and are never sent as object references.

### `apply_entity_mutation`

Request shape:

```gdscript
{
	"request_id": 123,
	"op": "apply_entity_mutation",
	"world_id": 456789,
	"entity_id": 123456789,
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

Malformed requests and a second pending batch for the same world+entity can be rejected immediately with `ok: false`. Once a batch is accepted into the mutation system there is deliberately **no immediate success response**. The editor request remains pending and the probe stores its `request_id`.

On the next mutation-system tick the system validates and enqueues newly accepted batches. Validation errors are emitted then as asynchronous `ok: false` responses. On the following tick, after the runner has had the opportunity to flush the command buffer, successful batches produce:

```gdscript
{
	"request_id": 123,
	"op": "apply_entity_mutation",
	"ok": true,
	"payload": {
		"status": "committed",
		"committed": true,
		"world_id": 456789,
		"entity_id": 123456789,
		"warnings": [],
		"semantics": "Commands were accepted by the command buffer and handed to the runner flush; there is no rollback guarantee",
	},
	"error": "",
}
```

Here `committed` means the batch passed strict preconditions and its commands were handed to the normal runner flush. It is not an all-or-nothing transaction claim and not a rollback guarantee. If final component/tag removal is part of the batch, `warnings` contains a message explaining that applying it implicitly destroys the entity.

## Out of scope in iteration 2

No create-entity operation, no explicit destroy-entity operation, no Node reference value editing, no archetype explorer, no systems panel, no profiling, no pause control and no mutation history. `addons/pgdecs` does not contain debugger mutation UI.
