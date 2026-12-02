# PGDECS debugger boundary

Мы делаем ECS debugger отдельным addon `addons/pgdecs_debugger`, а не частью `addons/pgdecs`. Editor side использует `EditorDebuggerPlugin` и custom debugger tab; runtime side использует autoload Runtime Probe в процессе игры и Godot `EngineDebugger` messages для обмена snapshots, query results и mutation intents. Такой boundary выбран потому, что ECS world живёт только в runtime process, а editor plugin сам по себе не имеет к нему доступа.

`pgdecs` остаётся независимым от debugger UI. В ядро разрешены только маленькие additive observability API там, где иначе пришлось бы зависеть от private-by-convention полей или где внешний код физически не может получить честные данные: `ECSArchetype.get_component_ids()` для read-only inspector, а позже opt-in execution metrics в runner/chunk systems для tracing. Mutations не требуют paused SceneTree: они передаются как staged batches и применяются debugger-owned mutation system в конце выбранной run group через `ECSCommandBuffer`. Это deferred commit, а не rollback transaction.

## Consequences

- Runtime Probe автоматически регистрируется как autoload editor plugin и симметрично удаляется при выключении plugin.
- Debugger поддерживает несколько `ECSWorld`, но работает только с registered component/tag ids из world schema.
- Entity list строится через ad hoc `ECSQuery` filter; значения всех entities массово не передаются.
- Destroy в итерации 3 остаётся raw ECS destroy: debugger не выполняет gameplay intent lifecycle и не освобождает unmanaged external Node/Resource/Object сам. PGDECS 2.7 managed Node components не являются таким bypass, потому что core автоматически вызывает registered `on_destroy`.
- История изменений ECS не реализуется, потому что честный event stream потребовал бы глубокой интеграции в ядро.
