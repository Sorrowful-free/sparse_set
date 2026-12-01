# PGDECS Debugger

Read-only editor debugger addon for `addons/pgdecs` ECS worlds.

## Iteration 1: Observable Core

When the plugin is enabled it installs the `PGDECSDebuggerProbe` autoload in the running game and adds a **PGDECS** tab to the editor debugger. The tab can:

- discover `ECSWorld` nodes in the running `SceneTree`;
- inspect registered component/tag schema and storage types;
- build a read-only query filter from WITH/WITHOUT id lists;
- refresh a server-side sorted entity snapshot and page through it without re-running the query;
- inspect one selected entity, including archetype composition, tags and read-only component value summaries;
- optionally poll only the selected entity at 1-5 Hz.

The addon intentionally has no mutation UI: no create/destroy, no component editing, no system controls, no profiling and no history.

## Protocol

Debugger capture prefix: `pgdecs_debugger`.

Editor requests use `pgdecs_debugger:<operation>` and carry a dictionary with `request_id`, `op`, `world_id` and operation-specific fields. Runtime responses use `pgdecs_debugger:response` and echo `request_id`/`op` plus `ok`, `payload` or `error`.

Operations in iteration 1: `ping`, `list_worlds`, `get_schema`, `refresh_entities`, `get_entities_page`, `get_entity`.
