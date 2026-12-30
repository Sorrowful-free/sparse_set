# Changelog

## [3.0.0] — 2026-12-30

### Removed (breaking)

- Strategy-слой удалён целиком: `ECSSystemStrategy`, `ECSChunkSystemStrategy`, `ECSComponentRegistryStrategy`. На каждую систему больше не нужен парный класс-фабрика; валидация схемы живёт целиком в `ECSManager.register_*`.
- `ECSSystemGroupConfig` удалён: `ECSSystemGroupConfig.ProcessHook` переехал на `ECSSystemScheduler.ProcessHook`.
- `ECSWorldProfile.component_registry_strategy`, `.system_groups`, `.system_strategies`, `resolve_system_groups()` и `ECSWorld.install_system_schedule()` удалены.
- `ECSSystemRunGroups.default_group_configs()` удалён: базовые методы профиля пустые, группы объявляются явно.
- `get_node_lifecycles()` compatibility fallback из 2.6.4/2.6.5 удалён вместе со strategy-классом.
- Fallback `runner.run(delta)` в `ECSWorld._process` удалён: системы, добавленные в runner мимо `world.add_system`, больше не выполняются.

### Added

- Регистрация кодом: `ECSWorldProfile` — composition root с виртуальными методами `register_components(ecs)`, `register_system_groups(world)`, `register_systems(world)`. Порядок `apply_profile` зафиксирован: components → scene blueprint → groups → systems.
- Плоский API мира: `world.register_component(id, type, lifecycle)`, `world.register_tag(id)`, `world.add_system_group(name, hook, hz)`, `world.add_system(system, run_group)`, `world.set_system_group_enabled(name, enabled)`, `world.set_system_group_hz(name, hz)`.
- Зависимости системам — через конструктор из `@export`-полей игрового профиля (`GameWorldProfile` держит subresource-контейнер и пробрасывает в `MySystem.new(ecs, deps)`).
- `ECSSystemScheduler.add_group` / `has_group` / `bind_runner` / `set_group_enabled`; порядок групп = порядок вызовов.
- `ECSScheduler`-валидация `add_system`: система в необъявленную группу — `push_error`, не добавляется.
- GLOSSARY.md с каноническими терминами и ADR `ecs/adr/0001-code-registration-no-strategies.md`.

### Changed

- Порядок групп = порядок вызовов `add_system_group`; `execution_order` удалён.
- `world.run_system_group` — явный override: игнорирует `enabled`/`hz` группы (флаги действуют только на автоматические tick-пути).
- `ECSSystemScheduler.bind_runner` воспроизводит состояние: группы и hz, добавленные до биндинга, получают tickers и порядок при bind.
- Настройки chunk-систем (`use_worker_pool`, `change_detection`, `parallel_settings`) — поля на `ECSSystemChunkBase`, выставляются в `register_systems` или конструкторе системы.
- Примеры переписаны: registry-стратегии заменены id-классами (`ExampleComponentIds`, `ExampleIntentIds`, `ExampleNodeComponentIds`, `ExampleInstantiateNodeComponentIds`); `DemoWorldProfile` и обновлённые `ECSExampleWorldProfile` / `ExampleIntentWorldProfile` / `ExampleLifecycleWorldProfile` показывают кодовую регистрацию.

### Motivation

Контроль состава мира в коде и в одном месте (профиль обязателен — порядок вызовов не может рассинхронизироваться), тестируемость без `.tres`-ресурсов, удаление прослоек: стратегия была неизменяемой обёрткой над `new()` системы, а её валидация дублировала `ECSManager`.

### Migration

См. [MIGRATION.md](MIGRATION.md#30--регистрация-через-код-strategy-слой-удалён).

## [2.6.5] — 2026-12-02

### Added

- Generalized component lifecycle contract: `ECSComponentLifecycle` и type-neutral `ECSComponentLifecycleContext`. Core вызывает инфраструктурные entrypoints `create_component_value` / `destroy_component_value` с `Variant`, не зная о конкретном server/resource type.
- Storage compatibility validation через `ECSComponentLifecycle.supports_storage_type(storage_type)`. Несовместимая регистрация отклоняется в `ECSManager` и `ECSComponentRegistryStrategy`.
- Typed RID convenience base `ECSRIDLifecycle` для `ECSComponent.Type.RID`: validate/adapt RID и typed `on_create(ctx, RID) -> RID` / `on_destroy(ctx, RID)`. Создание/освобождение physics/navigation/server resources остаётся ответственностью game-specific subclasses.
- `ECSComponentRegistryStrategy.get_component_lifecycles()` как generalized composition-root wiring. `get_node_lifecycles()` сохранён как compatibility fallback для Node-only strategies из 2.6.4; generic entries win per component id, Node entries fill missing ids.
- `ECSManager.get_component_lifecycle()` / `has_component_lifecycle()` для generalized introspection.

### Changed

- `ECSNodeLifecycle` теперь typed adapter над generic contract. Он по-прежнему поддерживает только Node-derived storage types и предоставляет typed `on_create(ctx, Node) -> Node` / `on_destroy(ctx, Node)`.
- Lifecycle context type заменён на `ECSComponentLifecycleContext`; существующие custom Node lifecycles должны обновить тип параметра с `ECSNodeLifecycleContext` на `ECSComponentLifecycleContext`.
- `ECSManager.register_component(component_id, component_type, component_lifecycle = null)` принимает generic lifecycle. Internal registry/caches и destroy capture стали type-neutral; invocation path один для всех lifecycle types. Node-specific lookup aliases forwarding сохранены для compatibility; canonical API — `get_component_lifecycle()` / `has_component_lifecycle()`.
- Lifecycle semantics сохранены: exactly-once on real membership transitions, atomic returned initial value, destroy capture before hooks, batch capture across archetypes, command ordering, replacement through remove+add и reset reason.

### Compatibility

- Компоненты без lifecycle не получают hook overhead и сохраняют прежнее поведение.
- Node-only registration через `get_node_lifecycles()` продолжает работать как fallback, но новые стратегии должны использовать `get_component_lifecycles()`.
- Core не реализует automatic physics body/shape или navigation region/agent creation. Такие adapters принадлежат игре, потому что требуют server-specific configuration, spaces/maps и ownership policy.

## [2.6.4] — 2026-12-01

### Added

- Синхронные lifecycle hooks для Node-derived reference-компонентов: `ECSNodeLifecycle` и `ECSNodeLifecycleContext`. `on_create` вызывается при create/add component membership, `on_destroy` — при remove/destroy/reset перед очисткой storage.
- `ECSManager.register_component(component_id, component_type, node_lifecycle = null)`: регистрация storage и handler атомарна для одного component id. Низкоуровневый API предназначен для тестов, bootstrap и специальных случаев.
- `ECSComponentRegistryStrategy.get_node_lifecycles() -> Dictionary[int, ECSNodeLifecycle]`: полный игровой pipeline регистрации идёт через profile + registry strategy как composition root, где adapters получают pools/dependencies.
- `ECSManager.get_component_value(entity_id, component_id)`: additive untyped accessor для resolver lifecycle и tooling. Typed generated arrays остаются hot-path API.
- Example adapters: `ECSPackedSceneNodeLifecycle` (direct static PackedScene root creation), `ECSNodePoolLifecycle` (pool-backed root creation через настроенный `ECSNodePool`) и `ECSNodePathLifecycle` (resolver borrowed child Node по `NodePath`). Owner/factory adapters используют `resolve_attachment_parent()`, а `ECSNodePathLifecycle.resolve_root_node()` остаётся search-root resolver. Пример wiring: `ExampleLifecycleComponentRegistryStrategy`.
- Command buffer передаёт `add_component(..., value)` в `ECSManager.add_component` как initial value атомарно: `on_create` видит supplied Node, returned Node не перезаписывается отдельной командой.
- `ECSNodePool.acquire()` теперь возвращает generic `Node`, поэтому один simple pool может обслуживать Node2D/Node3D/specialized root scenes. Игровой код, которому нужен конкретный subclass, использует `as Node2D`/`as Node3D` на границе.

### Lifecycle semantics

- Exactly-once: repeated add/remove/destroy по absent component/entity не вызывает hooks; final-component implicit destroy, batch destroy и reset не создают double-destroy. Для batch destroy все managed Node values захватываются до первого `on_destroy`, затем вызываются hooks, и только после этого storage очищается; это сохраняется для entities из разных archetypes.
- Command buffer сохраняет точный порядок lifecycle-visible команд: ADD/REMOVE и SET больше не coalesce'ятся. Поэтому documented replacement pattern `remove_component(C); add_component(C, node)` вызывает `on_destroy` для старого Node и `on_create` для нового, а data-first `set`; `add`; `set` видит значение, актуальное на момент add. Безопасная отмена create+destroy для temp entity и merge destroys сохраняются.
- Root ownership: root lifecycle владеет всей Node hierarchy. Child Node components внутри этой hierarchy являются borrowed references; `ECSNodePathLifecycle` только резолвит их и по умолчанию no-op в `on_destroy`.
- Ordered late add: automatic `NodePath` resolution требует, чтобы root component добавлялся раньше dependent child components в command stream. Core не сортирует lifecycle dependency graph.
- Simple pool: `ECSNodePool` instantiate'ит только когда нет reusable instance, переиспользует root вместе с hierarchy, `release` отсоединяет root от parent. Pool не знает про ECS, не хранит per-entity state и не сбрасывает gameplay state автоматически.

### Scope and limitations

- Lifecycle registration разрешена только для storage types, чьи значения наследуют `Node` (`NODE`, `NODE2D`, `NODE3D`, `ANIMATION_PLAYER`, physics bodies/areas, collision nodes, navigation agents, `TIMER` и т.д.). Tags не поддерживаются.
- `RESOURCE`, `PACKED_SCENE`, `REFCOUNTED`, generic `OBJECT`, `TWEEN`, `SHAPE_2D`/`SHAPE_3D`, value и packed storage types не являются lifecycle-managed. `PackedScene` при этом разрешён как factory configuration внутри Node lifecycle или pool.
- Managed Node value считается lifecycle-owned после create и не должен заменяться generic `set_component`; замена reference выполняется как remove + add.
- Hooks синхронные и main-thread only. Structural ECS mutations внутри hook дают debug error. Async loading, deferred/batch instantiate, universal dynamic scene factory и dependency-graph sorting не входят в версию.
- Для complex asynchronous lifecycle, delayed release ordering, death/despawn states и shared ownership intent pipeline остаётся рекомендуемым механизмом.

### Compatibility

- API additive: компоненты без lifecycle сохраняют прежнее поведение, generated component storage classes не изменены. Lifecycle ownership contract меняет рекомендуемый способ управления Node references, но не требует миграции unmanaged components.

## [2.6.3] — 2026-10-02

### Changed

- Blueprint-конфигурации перенесены в `config/blueprints/`, конфигурации систем — в `config/systems/`.

## [2.6.2] — 2026-10-02

### Changed

- `ECSSceneEntityBlueprint` хранит scene-данные самостоятельно; `spawn_from_scene()` больше не принимает `source_node`.

## [2.6.1] — 2026-10-02

### Added

- Сборка ECS-сущностей из сцены через `ECSSceneEntityBlueprint` и `ECSSceneWorldBlueprint`.

## [2.6.0] — 2026-10-01

### Changed (breaking)

- `ECSCommandBuffer.set_component_value` переименован в `set_component`.
- `ECSCommandBuffer.add_component` принимает необязательное `value: Variant = null`, чтобы добавлять компонент и сразу задавать значение; без значения подходит для тегов.
- Создание нод из `PackedScene` выполняется отдельной системой после `spawn_one` / `spawn_batch`: система инстанцирует `Node3D`, удаляет `PACKED_SCENE` и добавляет компонент ноды.

### Tests and documentation

- Обновлены тесты command buffer, blueprint и intent pipeline для нового API.
- Документация переведена с удалённого blueprint node-binding API на отдельную систему конвертации `PackedScene` → `Node3D`.

## [2.5.1] — 2026-09-24

### Removed

- Удалены `ECSBlueprintNodeBinding` и пример `example_node_binding_blueprint.gd`: создание нод больше не настраивается через bindings в entity blueprint.

### Added

- Пример создания нод из `PackedScene`, хранящихся в компоненте `ECSComponent.Type.PACKED_SCENE`: `examples/node_entities/example_instantiate_node_system.gd` и `examples/schema/example_instantiate_node_component_registry.gd`.

### Documentation

- README описывает создание нод в системе на основе `PackedScene`-компонента вместо node-binding blueprint API.

## [2.5.0] — 2026-09-16

### Removed (breaking)

- Slot-реестры (`*_SLOT` + Resource side-table) удалены: `ECSNodeRegistry` (каталог `examples/registries/`) и константы `NODE_SLOT` / `INVALID_SLOT` (`ExampleIntentIds`) больше не существуют.

### Changed (breaking)

- Внешние объекты — **reference-компонент**: `ExampleIntentIds.NODE` регистрируется как `ECSComponent.Type.NODE2D` (было `NODE_SLOT` как `PACKED_INT32`, `-1` = нет).
- `ExampleEcsDependencies.node_registry: ECSNodeRegistry` → `node_pool: ECSNodePool`; release = `pool.release(node)` + `remove_component(NODE)`.
- `ExampleRegistrySyncSystem` → `ExampleNodeSyncSystem`; `ExampleRegistrySyncStrategy` → `ExampleNodeSyncStrategy`.
- Примеры: layout `examples/registries/` → `examples/services/`.
- Наличие объекта выражается членством в архетипе (`with_component(NODE)` / `without_component(NODE)`): один источник правды (нет инварианта release между slot и side-table) и нет `registry.get_node(slot)` indirection.

### Added

- `ECSNodePool` (`examples/services/ecs_node_pool.gd`) — тонкий Resource-**сервис** (не реестр): `acquire() -> Node2D`, `release(node)`, `clear()`, `@export var node_scene: PackedScene`. Сервис ядру неизвестен — при `ecs.reset()` его `clear()` вызывает игровой код.
- Нод-биндинг в blueprint: `ECSEntityBlueprint.build_node_bindings()` + `ECSBlueprintNodeBinding` (`config/ecs_blueprint_node_binding.gd`); `spawn_one_bound` / `spawn_batch_bound(buf, count, host)` — по инстансу на сущность, `component_id` из bindings добавляются в архетип автоматически, binding без сцены — no-op. Пример: `examples/schema/example_node_binding_blueprint.gd`, схема `examples/schema/example_node_component_registry.gd`.

### Documentation

- NAMING, DESIGN, MIGRATION: slot-реестры заменены на reference-компонент + Resource-сервис.

### Migration

См. [MIGRATION.md](MIGRATION.md#25--slot-реестры-удалены).

## [2.4.0]

### Breaking

- `ECSSystemBase.update(delta)` → `ECSSystemBase.process_system(delta)`; `ECSSystemChunkBase._build_query()` → `ECSSystemChunkBase.build_query()`. Обновите сигнатуры в наследниках и прямые вызовы `system.update(...)`. Имя `process_system` выбрано, чтобы не путаться со штатным `Node._process` и с `ECSSystemGroupConfig.ProcessHook`.
- `ECSSystemBase` и `ECSSystemChunkBase` объявлены `@abstract`, а `process_system` / `build_query` / `process_chunk` — абстрактные методы: забытый или написанный с опечаткой хук теперь ошибка парсера, а не тихий no-op.

### Documentation

- `ECSSystemChunkBase`: зафиксирован инвариант порядка в `_init` наследника — `build_query()` вызывается внутри `super(...)`, поэтому поля, читаемые в нём, нужно присваивать до `super(...)` (класс, `FRAMEWORK.md`, `AGENTS.md`, `AI_CODE_PATTERNS.md`).

## [2.3.1]

### Added

- Физика — тела: `STATIC_BODY_2D` / `_3D` (набор тел теперь полный: Rigid / Character / Static / Area).
- Физика — шейпы: `COLLISION_SHAPE_2D` / `_3D`, `COLLISION_POLYGON_2D` / `_3D` (Node) и `SHAPE_2D` / `SHAPE_3D` (Resource-база — один тип на все конкретные формы: `BoxShape3D`, `SphereShape3D`, `CircleShape2D`, …). Всего 64 типа (было 56).
- Цикл: после обновления перегенерировать компоненты — появятся 8 новых пар файлов.

### Documentation

- OBJECT_COMPONENTS: таблица расширена до 64 типов.

## [2.3.0]

### Added

- Новые типы хранилищ (enum + фабрика + codegen): `RECT2I`, `PROJECTION`, `TWEEN`, `ANIMATION_PLAYER`, `ANIMATION_TREE`, `MESH_INSTANCE_2D`/`_3D`, `MULTI_MESH_INSTANCE_2D`/`_3D`, `RIGID_BODY_2D`/`_3D`, `CHARACTER_BODY_2D`/`_3D`, `AREA_2D`/`_3D`, `NAVIGATION_AGENT_2D`/`_3D`, `TIMER`. Всего 56 типов (было 38).
- Цикл: после обновления нужно перегенерировать компоненты — появятся 18 новых пар файлов.

### Changed

- Порядок групп в `ECSComponent.Type` сделан каноническим: список кодогенерации (`ecs_code_gen.gd` и `run_codegen_headless.gd`) идёт в том же порядке.

### Documentation

- OBJECT_COMPONENTS: таблица расширена до 56 типов; пояснение, что типизированные Node/RefCounted-подтипы — только типизация (`NODE` покрывает любые подклассы), а не новые возможности.

## [2.2.1]

### Changed

- Codegen: папки/файлы сгенерированных компонентов — snake_case (`generated/packedvector4/` → `generated/packed_vector4/`, `ecs_component_packed_vector4_array.gd`; также `nodepath` → `node_path`, `stringname` → `string_name`, `packedscene` → `packed_scene`, `refcounted` → `ref_counted`). Имена классов (`ECSComponentPackedVector4Array`) **не меняются** — только пути.

## [2.2.0]

### Added

- Новые строготипизированные хранилища `Array[T]`: `BOOL`, `INT`, `FLOAT`, `PLANE`, `VECTOR2`, `VECTOR3`, `VECTOR4`, `COLOR`, `STRINGNAME`, `STRING`, `NODEPATH`, `RID` — в `ECSComponent.Type`, `ECSComponentFactory` и codegen. Всего 38 типов хранилищ.
- `ECSComponent.Type`: порядок групп повторяет список кодогенерации; `Object` остаётся generic (untyped `Array`).

### Changed (breaking)

- Сгенерированные классы packed-компонентов переименованы: `ECSComponent<X>Array` → `ECSComponentPacked<X>Array` (Byte, Int32, Int64, Float32, Float64, Vector2, Vector3, Vector4, Color, String) и их `…ArrayChunk`. Имена `ECSComponentVector2/3/4Array`, `ECSComponentColorArray`, `ECSComponentStringArray` теперь закреплены за непакованными `Array[T]`-типами.
- Codegen: ключ конфигурации `packed_type` → `array_type` (тип буфера: `Packed*Array` или `Array[T]`); шаблон чанка `{packed_type}` → `{array_type}`.

### Fixed

- Codegen defaults: `NodePath` `@""` → `^""` (синтаксис Godot 4; `@""` — Godot 3), `StringName` `""` → `&""`.

### Documentation

- OBJECT_COMPONENTS: полная таблица 38 типов (packed / value / reference), пометка о дублях packed ↔ `Array[T]`, RID, `StringName`/`NodePath`.
- MIGRATION: раздел 2.2 (переименование классов, новые типы, `array_type`).
- FRAMEWORK / DESIGN: списки типов приведены к текущим.

### Migration

См. [MIGRATION.md](MIGRATION.md#22--packed-компоненты-переименование-классов--новые-типы-breaking).

## [2.1.1]

### Fixed

- Перф-бенчмарк больше не зависит от аддона gecs: `preload` общего `CompareMetricNames` заменён локальными константами имён метрик. pgdecs парсится и запускает перф-тесты автономно.

### Documentation

- PERFORMANCE: сравнение с GECS помечено как требующее аддон gecs.

## [2.1.0]

### Added

- `ECSComponent.Type` — собственный enum типов хранилищ вместо `Variant.Type`; различает Object-подтипы и value-типы без `Packed*Array`.
- Строготипизированные компоненты: `AABB`, `RECT2`, `QUATERNION`, `BASIS`, `TRANSFORM2D`, `TRANSFORM3D`, `VECTOR2I`, `VECTOR3I`, `VECTOR4I` (буфер `Array[T]`); `NODE`, `NODE2D`, `NODE3D`, `RESOURCE`, `PACKED_SCENE`, `REF_COUNTED` (буфер `Array[T]`, default `null`); generic `OBJECT`.
- Codegen: конфигурации новых типов и инициализация буфера через `{buffer_init}` (`Packed*Array()` для packed, `[]` для `Array[T]`).

### Changed (breaking)

- `ECSManager.register_component(id, component_type)` принимает `ECSComponent.Type`, а не `Variant.Type`.
- `ECSComponentRegistryStrategy.get_components()` → `Dictionary[int, ECSComponent.Type]`.

### Documentation

- OBJECT_COMPONENTS: таблица всех типов хранилищ, семантика по ссылке и `duplicate(true)`, производительность `Array[T]`.
- MIGRATION: раздел 2.1.

## [2.0.2]

### Changed

- `ExampleEcsServices` → `ExampleEcsDependencies`; поле `services` → `dependencies` в intent-примерах и strategies.
- Примеры: layout `examples/{demo,schema,intent,dependencies,registries}/`; `object_registry_demo.gd` → `registries/ecs_node_registry.gd`.

### Documentation

- FRAMEWORK: малый vs модульный layout игры (`R_<Module>Dependencies`), profile как wiring hub.
- NAMING: мостик `ExampleEcsDependencies` / `GameEcsDependencies` / `R_*Dependencies`.
- OBJECT_COMPONENTS: slot-based vs handle-based реестры.
- README, AGENTS, INTENT_PIPELINE, AI_CODE_PATTERNS — синхронизация терминологии.

## [2.0.0]

### Removed (breaking)

- Весь bridge-слой: `ECSBridgeHost`, `ECSBridgeBackend`, `ECSBridgeRegistry`, orchestrator/sync systems и bridge strategies.
- `ECSWorld.get_bridge_registry()` / `set_bridge_registry()`.
- `ECSWorldProfile.bridge_registry_strategy`; `apply_to_world(world, bridge_host)` → `apply_to_world(world)`.

### Added

- [INTENT_PIPELINE.md](INTENT_PIPELINE.md) — паттерн Intent-теги + Resource-реестры.
- Stub examples: bind / sync / release / destroy sweep (`examples/intent/`).

### Migration

См. [MIGRATION.md](MIGRATION.md#20--bridge-layer-removed-breaking).
