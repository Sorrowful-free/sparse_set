# Migration Guide (Breaking API)

Этот документ покрывает API создания сущностей в `ECSManager`.

> **Внимание:** секции ниже 3.0 описывают исторические миграции — API, которые в них
> фигурируют как «стало» (стратегии, `system_groups`, `execution_order`), удалены в 3.0.
> Миграция на актуальную версию — сразу по секции 3.0.

## 3.0 — регистрация через код, strategy-слой удалён

Resource-стратегии и конфиги групп удалены. Схема, run groups и системы регистрируются кодом в виртуальных методах `ECSWorldProfile`.

```gdscript
# было (2.6.x)
class_name GameWorldProfile extends ECSWorldProfile

func _init() -> void:
	system_groups = ECSSystemRunGroups.default_group_configs()
	component_registry_strategy = GameComponentRegistryStrategy.new()
	var move := MoveSystemStrategy.new()
	move.run_group = ECSSystemRunGroups.SIMULATION
	move.dependencies = dependencies
	system_strategies = [move]

# стало (3.0)
class_name GameWorldProfile extends ECSWorldProfile

func register_components(ecs: ECSManager) -> void:
	ecs.register_component(GameIds.POSITION, ECSComponent.Type.PACKED_VECTOR2)
	ecs.register_component(GameIds.VISUAL_ROOT, ECSComponent.Type.NODE2D, visual_root_lifecycle)
	ecs.register_tag(GameIds.PROJECTILE)

func register_system_groups(world: ECSWorld) -> void:
	world.add_system_group(ECSSystemRunGroups.SIMULATION, ECSSystemScheduler.ProcessHook.PHYSICS_PROCESS)
	world.add_system_group(ECSSystemRunGroups.NETWORK, ECSSystemScheduler.ProcessHook.PROCESS, 20.0)
	world.add_system_group(ECSSystemRunGroups.FRAME, ECSSystemScheduler.ProcessHook.PROCESS)

func register_systems(world: ECSWorld) -> void:
	world.add_system(MoveSystem.new(world.get_ecs_manager(), dependencies))
```

| Было (2.6.x) | Стало (3.0) |
|---|---|
| `ECSComponentRegistryStrategy.get_tags()` / `get_components()` | `register_components(ecs)`: `ecs.register_tag` / `ecs.register_component(id, type)` |
| `get_component_lifecycles()` / `get_node_lifecycles()` | lifecycle третьим аргументом `ecs.register_component(id, type, lifecycle)` |
| `strategy.enabled = false` | не регистрировать компонент; `system.enabled` остаётся на системе |
| `ECSWorldProfile.system_groups = [...]` | `register_system_groups(world)`: `world.add_system_group(name, hook, hz)` |
| `ECSSystemGroupConfig.execution_order` | порядок вызовов `add_system_group` |
| `ECSSystemGroupConfig.enabled` | не объявлять группу; runtime — `world.set_system_group_enabled(name, false)` |
| `ECSSystemStrategy` + `create_system(ecs, world)` | `register_systems(world)`: `world.add_system(MySystem.new(ecs, deps), run_group)` |
| `strategy.run_group` | аргумент `run_group` в `add_system` (или `system.run_group`) |
| `ECSChunkSystemStrategy` (`use_worker_pool`, `parallel_settings`) | поля на `ECSSystemChunkBase` после `new()` |
| `ECSSystemGroupConfig.ProcessHook` | `ECSSystemScheduler.ProcessHook` |
| `ECSSystemRunGroups.default_group_configs()` | явные строки `add_system_group` (магии нет) |
| `world.install_system_schedule(configs)` | удалён; scheduler заполняется через `add_system_group` |

Примечания:

- `world.add_system(system, group)` в необъявленную группу — `push_error`, система не добавляется: группу объявляйте до систем.
- Enum/const id компонентов переезжают в ваш id-класс (`ExampleComponentIds` вместо `ExampleComponentRegistryStrategy.Component`).
- Валидация схемы (tag↔component конфликт, lifecycle↔storage) теперь целиком в `ECSManager.register_*`.
- `is_schema_registered()` guard сохранён: повторный `apply_profile` после `reset_world` не перерегистрирует схему.
- Fallback `runner.run(delta)` в `ECSWorld._process` удалён: системы, добавленные напрямую через `world.get_system_runner().add_system()` мимо `world.add_system`, больше не выполняются. Канонический путь — `world.add_system` в объявленную группу.
- `world.run_system_group(group, delta)` — явный override: игнорирует `enabled` и `hz` группы (флаги действуют только на автоматические tick-пути).

## 2.6.5 — generalized component lifecycle с RID support

Lifecycle contract обобщён: canonical wiring теперь `get_component_lifecycles()`, context type — `ECSComponentLifecycleContext`, а manager принимает `ECSComponentLifecycle`. `ECSNodeLifecycle` остаётся typed convenience adapter для Node-derived storage; добавлен `ECSRIDLifecycle` для `ECSComponent.Type.RID`.

```gdscript
func get_component_lifecycles() -> Dictionary[int, ECSComponentLifecycle]:
	return {
		GameIds.VISUAL_ROOT: visual_root_lifecycle,  # ECSNodeLifecycle
		GameIds.BODY: body_lifecycle,                # game-specific ECSRIDLifecycle
	}
```

Миграция custom Node lifecycle из 2.6.4: замените тип context parameter с `ECSNodeLifecycleContext` на `ECSComponentLifecycleContext` в `on_create` / `on_destroy` и resolver methods. Стратегии, переопределяющие `get_node_lifecycles()`, продолжают работать через compatibility fallback, но новый код должен использовать `get_component_lifecycles()`. Node-specific manager lookup `get_node_lifecycle()` / `has_node_lifecycle()` сохранён как compatibility forwarding; canonical API — type-neutral `get_component_lifecycle()` / `has_component_lifecycle()`. Lifecycle wiring precedence is explicit per component id: generic entries win, Node entries fill missing ids.

`ECSRIDLifecycle` только validate/adapt'ит RID. Он не создаёт и не освобождает physics/navigation/server resources сам: bodies, shapes, spaces, maps, regions и agents требуют game-specific subclass с конкретной configuration и ownership policy. Семантика exactly-once, batch capture, command ordering, remove+add replacement и reset reason сохранена.

## 2.6.4 — Node lifecycle hooks (additive)

Версия 2.6.4 не ломает существующие компоненты: без `node_lifecycle` поведение прежнее. Переход на managed Node lifecycle опционален и подходит для простого synchronous ownership.

```gdscript
# было: ручной/intent release перед destroy
pool.release(node)
cb.remove_component(entity_id, NODE)
cb.destroy_entity(entity_id)

# стало: lifecycle registration в registry strategy composition root
func get_node_lifecycles() -> Dictionary[int, ECSNodeLifecycle]:
	return { GameIds.VISUAL_ROOT: visual_root_lifecycle }
```

После регистрации `destroy_entity`, batch destroy и `reset()` вызывают `on_destroy` ровно один раз. Не оставляйте ручной release на том же component id, иначе возможен double-release. Root lifecycle владеет всей hierarchy; child NodePath components являются borrowed references.

Замена managed Node reference выполняется как `remove_component(C)` затем `add_component(C, node)` в этом порядке. Command buffer не coalesce'ит такую пару: первый вызов выпускает старый Node через `on_destroy`, второй создаёт/adopt'ит новый через `on_create`. SET-команды тоже не переупорядочиваются, поэтому data-first late add наблюдает данные именно на момент добавления visual component. Если `C` является последним component/tag сущности, обычное правило no-empty-entities всё ещё действует: такой remove implicitly destroy'ит сущность, поэтому replacement требует другого удерживающего component/tag либо future explicit replacement API.

`RESOURCE`, `PACKED_SCENE`, `REFCOUNTED`, generic `OBJECT`, `TWEEN` и shape Resource types не получили lifecycle в этой версии. Complex async/deferred lifecycle остаётся на intent pipeline.

## 2.5 — slot-реестры удалены

Внешний объект хранится не как `Int32`-slot в side-table, а как **reference-компонент**: в SoA лежит сама ссылка (`ECSComponent.Type.NODE2D`).

```gdscript
# было (2.0)
var registry: ECSNodeRegistry = dependencies.node_registry
var slot: int = registry.acquire()                 # -1 = нет привязки
slots.set_component(entity_id, slot)               # NODE_SLOT (PACKED_INT32)
# ... и при sync: registry.get_node(slot)

# стало (2.5)
cb.add_component(entity_id, ExampleIntentIds.NODE, dependencies.node_pool.acquire()) # NODE2D
```

| Шаг | Было (slot + реестр) | Стало (reference-компонент) |
|-----|----------------------|------------------------------|
| Схема | `NODE_SLOT` (`PACKED_INT32`) + `INVALID_SLOT` (`-1` = нет) | `ExampleIntentIds.NODE` → `ECSComponent.Type.NODE2D` |
| Зависимости | `dependencies.node_registry: ECSNodeRegistry` | `dependencies.node_pool: ECSNodePool` |
| Bind | `registry.acquire()` → slot → `slots.set_component(...)` | `add_component(NODE, pool.acquire())` |
| Sync | `registry.get_node(slot)` на каждую сущность | ссылка из буфера компонента напрямую |
| Release | `registry.release(slot)` + slot = `INVALID_SLOT` | `pool.release(node)` + `remove_component(NODE)` |
| «Есть привязка» | не выражается через query (нужен `slot >= 0`) | `with_component(NODE)` / `without_component(NODE)` |
| Сброс мира | `registry.clear()` | `pool.clear()` — сервис ядру неизвестен, `ecs.reset()` его не чистит |

Удалено: `examples/registries/` (`ECSNodeRegistry`). Добавлено: `examples/services/ecs_node_pool.gd` (`ECSNodePool`). Переименовано: `ExampleRegistrySyncSystem` / `ExampleRegistrySyncStrategy` → `ExampleNodeSyncSystem` / `ExampleNodeSyncStrategy`.

## 2.2.1 — snake_case имён папок/файлов кодогенерации

Папки и файлы сгенерированных компонентов переименованы в snake_case (`ECSComponent.file_slug()`): `generated/packedvector4/` → `generated/packed_vector4/`, `ecs_component_packed_vector4_array.gd`. Также `nodepath` → `node_path`, `stringname` → `string_name`, `packedscene` → `packed_scene`, `refcounted` → `ref_counted`. Имена классов (`ECSComponentPackedVector4Array`) **не меняются** — переименовываются только пути.

Проще всего: удалить каталог `components/generated/` целиком и перегенерировать.

## 2.2 — Packed-компоненты: переименование классов + новые типы (breaking)

### Классы packed-компонентов

Сгенерированные классы packed-хранилищ получили префикс `Packed` (согласовано с `PACKED_*` в `ECSComponent.Type`):

| Было | Стало |
|------|-------|
| `ECSComponentByteArray` | `ECSComponentPackedByteArray` |
| `ECSComponentInt32Array` | `ECSComponentPackedInt32Array` |
| `ECSComponentInt64Array` | `ECSComponentPackedInt64Array` |
| `ECSComponentFloat32Array` | `ECSComponentPackedFloat32Array` |
| `ECSComponentFloat64Array` | `ECSComponentPackedFloat64Array` |
| `ECSComponentVector2Array` | `ECSComponentPackedVector2Array` |
| `ECSComponentVector3Array` | `ECSComponentPackedVector3Array` |
| `ECSComponentVector4Array` | `ECSComponentPackedVector4Array` |
| `ECSComponentColorArray` | `ECSComponentPackedColorArray` |
| `ECSComponentStringArray` | `ECSComponentPackedStringArray` |

Чанки — аналогично (`…ArrayChunk`). Значения enum (`ECSComponent.Type.PACKED_*`) и API `register_component` **не менялись** — меняются только имена классов и папок сгенерированных файлов (`generated/byte/` → `generated/packed_byte/`; см. 2.2.1 про snake_case).

> Важно: имена `ECSComponentVector2Array`, `ECSComponentVector3Array`, `ECSComponentVector4Array`, `ECSComponentColorArray`, `ECSComponentStringArray` **заняты новыми непакованными типами** (`Array[Vector2]`, `Array[Color]`, `Array[String]`). Если код/сцены ссылались на них как на packed — замените на `…Packed…`.

### Новые типы

Добавлены строгие хранилища `Array[T]`: `BOOL`, `INT`, `FLOAT`, `PLANE`, `VECTOR2`, `VECTOR3`, `VECTOR4`, `COLOR`, `STRINGNAME`, `STRING`, `NODEPATH`, `RID`. Полный список и буферы — [OBJECT_COMPONENTS.md](OBJECT_COMPONENTS.md).

### Codegen

- Ключ `packed_type` → `array_type` (значение — тип буфера: `Packed*Array` или `Array[T]`).
- Шаблон чанка: `{packed_type}` → `{array_type}`; инициализация буфера — `{buffer_init}` (`Packed*Array()` для packed, `[]` для `Array[T]`).

После обновления проще всего удалить каталог `components/generated/` целиком и перегенерировать (меню `PGDECS: Regenerate Components` или headless-скрипт `tests/run_codegen_headless.gd`).

## 2.1 — Тип компонента: enum вместо Variant.Type (breaking)

`register_component` и `ECSComponentRegistryStrategy.get_components()` используют `ECSComponent.Type` вместо `Variant.Type`.

```gdscript
# было
ecs.register_component(POSITION_ID, TYPE_PACKED_VECTOR2_ARRAY)

# стало
ecs.register_component(POSITION_ID, ECSComponent.Type.PACKED_VECTOR2)
```

| Было (Variant.Type) | Стало (ECSComponent.Type) |
|---------------------|----------------------------------|
| `TYPE_PACKED_BYTE_ARRAY` | `PACKED_BYTE` |
| `TYPE_PACKED_INT32_ARRAY` | `PACKED_INT32` |
| `TYPE_PACKED_INT64_ARRAY` | `PACKED_INT64` |
| `TYPE_PACKED_FLOAT32_ARRAY` | `PACKED_FLOAT32` |
| `TYPE_PACKED_FLOAT64_ARRAY` | `PACKED_FLOAT64` |
| `TYPE_PACKED_VECTOR2_ARRAY` | `PACKED_VECTOR2` |
| `TYPE_PACKED_VECTOR3_ARRAY` | `PACKED_VECTOR3` |
| `TYPE_PACKED_VECTOR4_ARRAY` | `PACKED_VECTOR4` |
| `TYPE_PACKED_COLOR_ARRAY` | `PACKED_COLOR` |
| `TYPE_PACKED_STRING_ARRAY` | `PACKED_STRING` |
| `TYPE_OBJECT` / `TYPE_ARRAY` (generic Object) | `OBJECT` |

Новые типы (строгие хранилища `Array[T]`): `AABB`, `RECT2`, `QUATERNION`, `BASIS`, `TRANSFORM2D`, `TRANSFORM3D`, `VECTOR2I`, `VECTOR3I`, `VECTOR4I`, `NODE`, `NODE2D`, `NODE3D`, `RESOURCE`, `PACKED_SCENE`, `REF_COUNTED`. См. [OBJECT_COMPONENTS.md](OBJECT_COMPONENTS.md).

`get_components()`:

```gdscript
# было
func get_components() -> Dictionary[int, int]:
	return { Component.POSITION: TYPE_PACKED_VECTOR2_ARRAY }

# стало
func get_components() -> Dictionary[int, ECSComponent.Type]:
	return { Component.POSITION: ECSComponent.Type.PACKED_VECTOR2 }
```

## Текущая модель (два слоя)

| Слой | Методы | Когда |
|---|---|---|
| **Внешний** | `create_entity`, `create_entities`, `destroy_entities`, `precache_archetype` (`Array[int]`) | Игровой код, setup, разовые вызовы |
| **Hot path** | `create_entity_packed`, `create_entities_packed`, `destroy_entities_packed`, `precache_archetype_packed` | Циклы, батчи, command buffer execute |
| **Предефайн** | `prepare_archetype([...])` → `PackedInt64Array` | Один раз в `_setup`, дальше `*_packed` |

## Быстрые замены

```gdscript
# Удобный внешний API
var e := ecs.create_entity([POSITION_ID, HEALTH_ID])
var ids := ecs.create_entities(1000, [POSITION_ID])
ecs.destroy_entities([id_a, id_b])
ecs.precache_archetype([POSITION_ID, HEALTH_ID])

# Hot path (без аллокации Array на каждый вызов)
var player_arch := ecs.prepare_archetype([POSITION_ID, HEALTH_ID])
ecs.create_entity_packed(player_arch)
ecs.create_entities_packed(100, player_arch)
ecs.destroy_entities_packed(survivor_ids)
```

## Историческая заметка

Ранее существовали varargs `create_entity(a, b, c)` — заменены на явный `Array[int]` + внутренний `PackedInt64Array` для предсказуемости типов и hot path.

## Safety refactor (архетипы, query, reset)

| Изменение | Детали |
|---|---|
| Ключи архетипов | Реестр по `PackedInt64Array` component ids, не по `bit_hash()` |
| `ECSManager.reset()` | Уничтожает все сущности и архетипы; `register_component` сохраняется |
| `auto_gc_archetypes` | По умолчанию `true`: GC один раз в конце кадра `ECSWorld._process` |
| `flush_archetype_gc()` | Ручной сброс отложенного GC (бенчмарки без раннера) |
| `get_chunks()` | Pooled views текущего run — **не** кэшировать между вызовами |
| `for_each_chunk()` | Тот же пул; Callable на границе callback — для скриптов/тестов |
| `begin_chunk_run()` | Предпочтительно в ручной итерации; системы используют через `ECSSystemChunkBase` |
| `get_entity_archetype()` | Не кэшировать `ECSArchetype` между кадрами после destroy/GC |

## 2.0 — Bridge layer removed (breaking)

В **PGDECS 2.0** удалён весь bridge-слой. Это осознанный шаг: ядро остаётся SoA + systems + profile; связь с Node/RID/variable data — через **Intent-теги + reference-компоненты (`NODE2D`, `RESOURCE`) и Resource-сервисы** в игровом коде. См. [INTENT_PIPELINE.md](INTENT_PIPELINE.md).

### Удалённые классы

| Категория | Классы |
|-----------|--------|
| Bridge core | `ECSBridgeHost`, `ECSBridgeBackend`, `ECSBridgeRegistry` |
| Systems | `ECSBridgeOrchestratorSystem`, `ECSBridgeSyncSystem` |
| Config | `ECSBridgeRegistryStrategy`, `ECSBridgeBackendStrategy`, `ECSBridgeComponentIds`, `ECSBridgeOrchestratorStrategy`, `ECSBridgeSyncStrategy` |
| ECSWorld API | `get_bridge_registry()`, `set_bridge_registry()` |
| ECSWorldProfile | `bridge_registry_strategy`, `apply_to_world(world, bridge_host)` → `apply_to_world(world)` |

### Быстрая замена

```gdscript
# было (1.x bridge)
profile.bridge_registry_strategy = bridge_strategy
profile.system_strategies = [
    ECSBridgeOrchestratorStrategy.new(),
    ECSBridgeSyncStrategy.new(),
]

# стало (2.0) — игровой код
# Resource-сервисы через @export в ECSSystemStrategy (ExampleEcsDependencies)
# Intent-теги: INTENT_BIND_*, INTENT_RELEASE, INTENT_DESTROY
# Системы: bind → sync → release → destroy sweep
# См. ecs/examples/intent/example_intent_world_profile.gd и INTENT_PIPELINE.md
```

### Таблица: bridge → intent

| 1.x | 2.0 |
|-----|-----|
| `BRIDGE_TYPE` + `BRIDGE_HANDLE` | reference-компонент на домен (`NODE2D`, `NODE`, `RESOURCE`) |
| `TAG_BRIDGE_PENDING_ACQUIRE` | `INTENT_BIND_*` |
| `TAG_BRIDGE_PENDING_RELEASE` | `INTENT_RELEASE` |
| `ECSBridgeOrchestratorSystem` | `ExampleBindIntentSystem` + `ExampleReleaseIntentSystem` |
| `ECSBridgeSyncSystem` | `ExampleNodeSyncSystem` (игра) |
| `bridge_registry_strategy` | `@export dependencies: ExampleEcsDependencies` |

Историческая заметка: в 1.x до bridge существовали `ECSVisual*` / `visual_registry_strategy` — они были удалены ранее.
