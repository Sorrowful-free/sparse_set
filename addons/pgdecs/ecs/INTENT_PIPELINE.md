# Intent pipeline + reference-компоненты (PGDECS 2.0)

Ядро PGDECS: **SoA + query + systems + command buffer + profile**.
Связь с Node, RID, variable-length data и пулами — **в игровом коде** через:

1. **Reference-компоненты** (`NODE2D`, `NODE`, `RESOURCE`, `REFCOUNTED`) — ссылка хранится в SoA
2. **Resource-сервисы** (пул нод, navmesh, audio bus, сетевой маппинг) — `@export` на игровом профиле, конструкторный инжект в системы
3. **Intent-теги** (marker components)
4. **Упорядоченные системы** в `run_group`

См. также: [OBJECT_COMPONENTS.md](OBJECT_COMPONENTS.md), [examples/](examples/).

---

## Философия v2

- Ядро **не владеет** внешними ресурсами само по себе. Для managed components оно вызывает зарегистрированный `ECSComponentLifecycle` (typed `ECSNodeLifecycle` / `ECSRIDLifecycle` или custom); unmanaged Node/`Resource`/`RefCounted` по-прежнему требуют игрового release.
- Ссылка на объект живёт в **reference-компоненте** (`NODE2D`/`NODE`/`RESOURCE`/`REFCOUNTED`); int-slot в side-table не нужен.
- **Сервисы** (пулы, фабрики, navmesh) — `Resource` в игре, передаются в системы через конструктор из `@export`-полей игрового профиля.
- **Bridge-слой удалён в 2.0** — один `BRIDGE_HANDLE` на entity не покрывал визуал + звук + nav.
- **Slot-реестры удалены** (`ECSNodeRegistry` + `*_SLOT`): при reference-компонентах это лишний слой индирекции, а признак «нет привязки» (`-1`) не выражается через query. Подробнее — [OBJECT_COMPONENTS.md](OBJECT_COMPONENTS.md#почему-нет-slot-реестров).

---

## Reference-компонент вместо slot-реестра

| | Было (slot + реестр) | Стало (reference-компонент) |
|---|----------------------|-----------------------------|
| Что в SoA | `NODE_SLOT` (`Int32`), `-1` = нет | сама ссылка (`ECSComponent.Type.NODE2D`) |
| Где объект | side-table `ECSNodeRegistry` вне SoA | там же, где компонент |
| «Есть нода» | не выражается (компонент есть и при `-1`) | `with_component(NODE)` / `without_component(NODE)` |
| Всего источников правды | два (slot + реестр), нужен инвариант release | один (компонент) |
| Лишняя индирекция в sync | `registry.get_node(slot)` на каждую сущность | `node_buf[slot]` напрямую |
| Bind | value-мутация `slot` | структурное `add_component(NODE)` |
| Release | `registry.release(slot)` + `slot = -1` | `pool.release(node)` + `remove_component(NODE)` |

Сервис (пул/фабрика) остаётся, но **без ключей-слотов**: контракт `acquire() -> Node` / `release(node)`.

---

## Lifecycle hooks против intent pipeline

С версии 2.6.5 у component id может быть зарегистрирован `ECSComponentLifecycle`. Это **другой механизм**, не замена intent pipeline:

|| Component lifecycle hook | Intent pipeline |
|---|---|---|
| Модель | synchronous ownership в момент structural mutation | многофазный gameplay pipeline через tags/systems |
| Подходит для | create/acquire Node или server RID, attach/configuration, release/free при remove/destroy/reset | async loading, deferred release, death/despawn states, shared ownership, сложный ordering/batching |
| Где настраивается | `register_components` профиля (composition root) | dependencies + упорядоченные `add_system` в `register_systems` профиля |
| Destroy entity | ядро вызывает destroy hook exactly-once | игра должна выполнить release до destroy/sweep |

Не используйте оба механизма на одном component id без сознательной интеграции: иначе release может произойти дважды. Для managed component ручной `pool.release(node)` или server free перед `destroy_entity` не нужен — это делает destroy hook зарегистрированного handler. Для unmanaged components правила этого документа остаются прежними.

Полный pipeline регистрации lifecycle идёт через `ECSWorldProfile.register_components` — lifecycle adapter третьим аргументом `ecs.register_component(id, type, lifecycle)`. Низкоуровневые прямые вызовы — для tests/bootstrap/special cases. `ECSNodeLifecycle` — typed adapter для Node-derived storage; `ECSRIDLifecycle` — typed adapter для RID, но server-specific creation/freeing остаётся в game-specific subclass.

---

## Создание Node3D из PackedScene

Blueprint создаёт сущность обычным `spawn_one` / `spawn_batch` с компонентом `PACKED_SCENE`. После spawn отдельная main-thread система читает сцену и инстанцирует `Node3D`; затем через command buffer удаляет `PACKED_SCENE` и добавляет компонент `NODE3D` со ссылкой на созданную ноду. До выполнения буфера сущность хранит сцену, после flush — ноду.

Пример: [`examples/node_entities/example_instantiate_node_system.gd`](examples/node_entities/example_instantiate_node_system.gd). Не выполняй инстанцирование и структурные изменения в `process_chunk`.

---

## Resource-сервисы

Контейнер зависимостей (пример [`example_ecs_dependencies.gd`](examples/dependencies/example_ecs_dependencies.gd)):

```gdscript
class_name GameEcsDependencies extends Resource

@export var node_pool: ECSNodePool        # сервис: acquire() / release(node)
@export var nav_mesh: NavigationMesh      # сервис
```

Профиль инжектит зависимости в конструктор системы:

```gdscript
# register_systems игрового профиля:
world.add_system(
	ExampleBindIntentSystem.new(ecs, dependencies),
	ECSSystemRunGroups.FRAME
)
```

Эталон сервиса: [`ecs_node_pool.gd`](examples/services/ecs_node_pool.gd) (`ECSNodePool`, без slot-ключей).

**Profile (игра):** [`example_intent_world_profile.gd`](examples/intent/example_intent_world_profile.gd) держит `@export var dependencies` на наследнике `ECSWorldProfile` и пробрасывает в конструкторы систем в `register_systems` — это wiring для inspector, не часть ядра `ECSWorldProfile`.

---

## Intent-теги (соглашение)

| Tag | Смысл |
|-----|--------|
| `INTENT_BIND_*` | Запрос привязать внешний ресурс (визуал, nav path, audio) |
| `INTENT_RELEASE` | Вернуть/освободить ресурс entity перед destroy |
| `INTENT_DESTROY` | Финальная метка: entity можно удалить из ECS |

Intent — **tags** (`register_tag`), без SoA-значения. Константы: [`example_intent_ids.gd`](examples/schema/example_intent_ids.gd).

Данные после bind остаются в **reference-компоненте** (`NODE` / `NODE2D` / `RESOURCE` / `REFCOUNTED`). Отдельного «пустого» состояния (`-1`) нет: нет компонента — нет привязки.

---

## Системы и порядок кадра

```mermaid
flowchart LR
  Sim[simulation] -->|"cb.add INTENT_*"| Frame[frame]
  subgraph frame [run_group frame порядок в profile]
    Bind[BindIntentSystem]
    Sync[NodeSyncSystem]
    Release[ReleaseIntentSystem]
    Sweep[DestroySweepSystem]
  end
  Frame --> Bind --> Sync --> Release --> Sweep
```

| Система | Query | Действие |
|---------|-------|----------|
| **BindIntentSystem** | `INTENT_BIND_*` | `pool.acquire()` → `add_component(NODE, node)` → снять intent |
| **NodeSyncSystem** | `NODE` + simulation data | SoA → Node/RID/server |
| **ReleaseIntentSystem** | `INTENT_RELEASE` | `pool.release(node)` → `remove_component(NODE)` → снять intent |
| **DestroySweepSystem** | `INTENT_DESTROY` | `destroy_entity` (после release) |

Порядок: **порядок `add_system` в `register_systems` profile** (все в `run_group = frame`). Пример: [`example_intent_world_profile.gd`](examples/intent/example_intent_world_profile.gd).

### Simulation → intent

```gdscript
# В combat / gameplay system (command buffer):
cb.add_component(entity_id, ExampleIntentIds.INTENT_DESTROY)
# или сначала release:
cb.add_component(entity_id, ExampleIntentIds.INTENT_RELEASE)
```

### Mass destroy

Один проход в Release + Sweep или объединённая система:

```gdscript
for entity_id in query.get_entity_ids():
    release_node(entity_id)
    cb.destroy_entity(entity_id)
```

---

## Полный lifecycle (spawn → bind → sync → death)

1. **Spawn:** `create_entity` + `POSITION` + опционально `cb.add_component(e, INTENT_BIND_NODE)`.
2. **Bind (frame):** `NODE` появляется в архетипе, intent снят.
3. **Sync (frame):** читает `POSITION` + `NODE` → пишет в Node/RID.
4. **Death (simulation):** `INTENT_RELEASE` или сразу `INTENT_RELEASE` + `INTENT_DESTROY`.
5. **Release (frame):** `remove_component(NODE)`, ресурс возвращён в сервис.
6. **Sweep (frame):** `destroy_entity`.

При `reset_world()`: `ecs.reset()` уничтожает сущности и очищает значения компонентных чанков (включая reference) сам. Для managed components destroy hooks вызываются с reason `RESET` ровно один раз.
Сервис-**пул** ядро не знает — вызовите у него `clear()` в игровом коде при teardown, иначе закэшированные ноды в пуле переживут мир. Это верно и для pool-backed lifecycle: hook возвращает nodes в pool, но не решает lifetime самого pool.

---

## RID и variable-length data

- **RID** — `ECSComponent.Type.RID` (`Array[RID]`) или `Int64` (`get_id()` / `rid_from_int64()` на границе Server API). Простой synchronous ownership может закрываться `ECSRIDLifecycle`; complex/multi-phase server lifecycle остаётся на intent pipeline.
- **Variable-length (nav path)** — reference-компонент `REFCOUNTED`, внутри структура на сущность
  (например `{ path: PackedVector2Array, current_waypoint: int }`). Side-table не нужен.

```gdscript
ecs.register_component(PATH_ID, ECSComponent.Type.REFCOUNTED)
# path_chunk.get_component(e) -> NavPathData (RefCounted)
```

Две оговорки:

1. **Change detection.** Версии чанков бампятся мутирующим API (`set_value_at_slot`). Мутация полей
   внутри `RefCounted` **на месте** версию не бампает — система с `change_detection = true` пропустит
   чанк. Записывайте тот же instance через `set_value_at_slot` либо не включайте change detection для такого компонента.
2. **Blueprint-дефолты.** `apply_defaults()` кладёт **одну и ту же** ссылку всем заспавненным сущностям.
   Для `REFCOUNTED`/`RESOURCE` это шаринг мутабельного состояния — переопределяйте `apply_instance()`
   и создавайте новый instance на сущность (или `duplicate(true)`).

---

## Миграция с bridge (1.x)

| 1.x bridge | 2.0 intent |
|------------|------------|
| `BRIDGE_TYPE` + `BRIDGE_HANDLE` | Reference-компонент на домен (visual, audio, nav) |
| `TAG_BRIDGE_PENDING_ACQUIRE` | `INTENT_BIND_*` |
| `TAG_BRIDGE_PENDING_RELEASE` | `INTENT_RELEASE` |
| `ECSBridgeOrchestratorSystem` | `ExampleBindIntentSystem` + `ExampleReleaseIntentSystem` |
| `ECSBridgeSyncSystem` | `ExampleNodeSyncSystem` (игра) |
| `bridge_registry_strategy` | `@export dependencies: GameEcsDependencies` на игровом профиле |

---

## Observers (вне scope ядра)

Batch structural events (`on_entities_destroyed`) — возможное расширение. Сейчас достаточно **intent + query**; см. обсуждение в ADR в [DESIGN.md](DESIGN.md).

Stub-примеры: [`examples/intent/`](examples/intent/).
