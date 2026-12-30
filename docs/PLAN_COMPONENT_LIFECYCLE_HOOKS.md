# План: lifecycle hooks для Node-компонентов

> **Статус:** исторический план — описывает API до 3.0. Strategy-слой удалён; актуальная регистрация — кодом через `ECSWorldProfile` (см. `addons/pgdecs/ecs/MIGRATION.md` §3.0).

## Implementation outcome в 2.6.5

Исходный план ниже описывает Node-only версию 2.6.4. В 2.6.5 контракт обобщён без параллельных invocation paths:

- `ECSComponentLifecycle` — type-agnostic core contract с `supports_storage_type(storage_type)`, `create_component_value(ctx, initial_value: Variant)` и `destroy_component_value(ctx, value: Variant)`.
- `ECSComponentLifecycleContext` — type-neutral replacement для `ECSNodeLifecycleContext`; поля `ecs`, `world`, `entity_id`, `component_id`, `storage_type`, `reason` сохранены.
- `ECSManager` хранит один generic lifecycle registry и один invocation path. Core по-прежнему владеет exactly-once semantics, batch capture, command ordering, reset reason и запретом structural mutations внутри hooks.
- `ECSNodeLifecycle` стал typed convenience adapter над generic contract и валидирует Node-derived storage types через центральную metadata функцию.
- `ECSRIDLifecycle` добавлен как typed convenience adapter для `ECSComponent.Type.RID`. Он не знает о PhysicsServer/NavigationServer и не создаёт bodies/shapes/regions/agents сам: server-specific creation/freeing остаётся в game-specific subclasses.
- `ECSComponentRegistryStrategy.get_component_lifecycles()` — canonical generalized wiring. `get_node_lifecycles()` сохранён только как compatibility fallback для Node-only strategies.
- Семантика 2.6.4 сохранена: exactly-once on real membership transitions, returned initial value записывается атомарно, destroy values захватываются до hooks, batch destroy capture выполняется до первого hook в батче, replacement остаётся remove+add, reset использует `RESET` reason.

Совместимость: компоненты без lifecycle не изменились. Custom Node lifecycles из 2.6.4 должны заменить тип context parameter на `ECSComponentLifecycleContext`; Node-only strategy wiring продолжает работать через fallback alias.

---


## Цель

Добавить в PGDECS opt-in механизм, который позволяет при регистрации component id описать, как создаётся и уничтожается `Node`, хранящийся в reference-компоненте.

Сейчас ядро знает только storage type и не знает, кто владеет объектом. Lifecycle hook должен изменить разделение ответственности так:

- ядро управляет **моментом** создания/удаления component membership;
- зарегистрированный handler управляет **способом** создания, привязки, освобождения и возврата Node;
- gameplay больше не обязан вручную повторять release перед каждым `destroy_entity` для managed Node-компонентов.

Это не делает ядро владельцем пулов или сцены. Ядро только вызывает пользовательский contract.

## Зафиксированное ограничение scope

Первая версия поддерживает только компоненты, чьи значения являются `Node` или наследниками `Node`.

В scope входят:

- `NODE`, `NODE2D`, `NODE3D`;
- specialized Node storage types: `ANIMATION_PLAYER`, `ANIMATION_TREE`, `MESH_INSTANCE_*`, physics bodies, areas, collision nodes, navigation agents, `TIMER` и другие enum types, чей generated value type наследует `Node`.

Вне scope первой версии:

- `RESOURCE`;
- `PACKED_SCENE`;
- `REFCOUNTED`;
- generic `OBJECT`;
- `TWEEN`, потому что это `RefCounted`, а не `Node`;
- `SHAPE_2D` / `SHAPE_3D`, потому что это Resource-типы;
- все value/packed storage types.

Причина ограничения: у Node есть понятный scene-tree ownership/attachment lifecycle, и для него можно сделать типизированный contract. Resource/RefCounted lifecycle отличается и должен проектироваться отдельно при реальной необходимости.

## Ключевое текущее ограничение архитектуры

В PGDECS компонент не является объектом с behavior. Схема сейчас описывается как:

```gdscript
component_id -> ECSComponent.Type
```

`ECSComponentFactory` создаёт generic generated storage (`ECSComponentNode2DArray` и т.д.). Один storage type может использоваться несколькими разными component ids. Поэтому lifecycle нельзя добавить в сами generated component classes: behavior принадлежит не типу хранения, а конкретному registered component id.

Вывод: generated component storage не меняем. Lifecycle подключается на уровне регистрации schema.

## Предлагаемые понятия

### `ECSNodeLifecycle`

Resource/contract, который реализует behavior конкретного component id:

```gdscript
class_name ECSNodeLifecycle extends Resource

func on_create(
    ctx: ECSNodeLifecycleContext,
    initial_value: Node
) -> Node:
    return initial_value

func on_destroy(
    ctx: ECSNodeLifecycleContext,
    value: Node
) -> void:
    pass
```

Предлагаемая семантика:

- `on_create` вызывается при появлении component membership у entity;
- `initial_value` — default `null` или explicitly supplied Node;
- возвращаемый Node записывается в storage;
- `on_destroy` вызывается перед потерей component membership;
- `value` — последний Node перед очисткой storage;
- оба метода имеют default implementation, поэтому handler может переопределять только нужную часть lifecycle.

Возвращаемый тип именно `Node`, а не `Variant`. Это сознательное ограничение scope. Для specialized storage (`Timer`, `Node2D`, `CharacterBody3D` и т.д.) static type остаётся общим `Node`, а точный subclass проверяется runtime type validation при записи в typed storage.

### Опциональность creation lifecycle

Creation behavior является opt-in не только на уровне component id, но и внутри самого handler.

Типичный случай: только один root Node-компонент должен создавать/acquire объект. Остальные Node-компоненты entity являются дочерними узлами уже созданной иерархии и не должны создаваться независимо.

Поэтому lifecycle разделяется на две роли:

- **owner/factory lifecycle** для root Node: создаёт/acquire'ит объект и освобождает его;
- **resolver lifecycle** для child Node: находит существующий объект внутри root-owned hierarchy, но не владеет им.

Правила:

- `on_create` по умолчанию просто возвращает `initial_value`;
- `on_destroy` по умолчанию ничего не делает;
- lifecycle регистрируется только для тех component ids, которым нужен automatic create/resolve/destroy behavior;
- child component может вообще не иметь lifecycle и заполняться игровой bind system, либо использовать `ECSNodePathLifecycle` как resolver;
- существование handler без переопределённых методов допустимо, но бессмысленно и может получать debug warning.

Пример composition:

```text
VISUAL_ROOT  -> owner/factory Node2D lifecycle, создаёт/освобождает корневую иерархию
SPRITE       -> resolver lifecycle, NodePath "Sprite2D" внутри VISUAL_ROOT
ANIMATION    -> resolver lifecycle, NodePath "AnimationPlayer" внутри VISUAL_ROOT
HITBOX       -> unmanaged borrowed Area2D, заполняется игровой bind system вручную
```

## Создание root Node из PackedScene

`PACKED_SCENE` как component storage type остаётся вне lifecycle scope. Но `PackedScene` может быть **factory configuration** внутри Node lifecycle. Это разные роли:

- `PACKED_SCENE` component означает, что сама сцена хранится как значение в ECS;
- `ECSPackedSceneNodeLifecycle` означает, что сцена хранится в handler/registration и используется только для instantiate root Node.

Для простого случая промежуточный `PACKED_SCENE` component больше не нужен.

### Static scene для component id

Если component id семантически привязан к одной сцене, например `PLAYER_VISUAL_ROOT`, можно зарегистрировать reusable lifecycle:

```gdscript
class_name ECSPackedSceneNodeLifecycle extends ECSNodeLifecycle

enum ReleaseMode {
    QUEUE_FREE,
    FREE,
}

@export var scene: PackedScene
@export var root_path: NodePath
@export var attach_to_world_if_no_parent: bool = true
@export var release_mode: ReleaseMode = ReleaseMode.QUEUE_FREE

func on_create(
    ctx: ECSNodeLifecycleContext,
    initial_value: Node
) -> Node:
    if initial_value != null:
        return initial_value
    if scene == null:
        push_error("ECSPackedSceneNodeLifecycle: scene is not set")
        return null
    var node: Node = scene.instantiate()
    if node == null:
        push_error("ECSPackedSceneNodeLifecycle: scene did not instantiate a Node")
        return null
    var parent: Node = resolve_attachment_parent(ctx)
    if parent != null and node.get_parent() == null:
        parent.add_child(node)
    return node

func on_destroy(
    _ctx: ECSNodeLifecycleContext,
    value: Node
) -> void:
    if value == null or not is_instance_valid(value):
        return
    match release_mode:
        ReleaseMode.FREE:
            value.free()
        _:
            value.queue_free()

func resolve_attachment_parent(ctx: ECSNodeLifecycleContext) -> Node:
    if ctx.world == null:
        return null
    if not root_path.is_empty():
        return ctx.world.get_node_or_null(root_path)
    if attach_to_world_if_no_parent:
        return ctx.world
    return null
```

Это baseline implementation для самого простого случая: один component id → один PackedScene → instantiate → attach → later queue_free/free. Он может жить в core как convenience implementation или в examples как рекомендуемый adapter. Предпочтительнее core-convenience только если API стабилизируется; иначе сначала examples.

### Pool-backed scene

Для pooled nodes lifecycle не должен instantiate напрямую и не должен знать, какая именно `PackedScene` используется. Он получает уже настроенный pool параметром:

```gdscript
class_name ECSNodePoolLifecycle extends ECSNodeLifecycle

@export var node_pool: ECSNodePool
@export var root_path: NodePath
```

Пул настраивается отдельно и должен оставаться очень простым runtime-service объектом:

```gdscript
class_name ECSNodePool extends Resource

@export var node_scene: PackedScene

var _free_nodes: Array[Node] = []

func acquire() -> Node:
    while not _free_nodes.is_empty():
        var reused: Node = _free_nodes.pop_back()
        if is_instance_valid(reused):
            return reused
    if node_scene != null:
        return node_scene.instantiate()
    return null

func release(node: Node) -> void:
    if node == null or not is_instance_valid(node):
        return
    if node.get_parent() != null:
        node.get_parent().remove_child(node)
    _free_nodes.append(node)

func clear() -> void:
    for node: Node in _free_nodes:
        if is_instance_valid(node):
            node.free()
    _free_nodes.clear()
```

Это тот же минимальный contract, который уже показан в example `ECSNodePool`: pool умеет только instantiate при первом acquire и переиспользовать освобождённые nodes. Он не знает про ECS, entity ids, component ids или lifecycle hooks.

Lifecycle становится тонким adapter'ом:

```gdscript
func on_create(
    ctx: ECSNodeLifecycleContext,
    initial_value: Node
) -> Node:
    if initial_value != null:
        return initial_value
    var node: Node = node_pool.acquire()
    var parent: Node = resolve_attachment_parent(ctx)
    if parent != null and node != null and node.get_parent() == null:
        parent.add_child(node)
    return node

func on_destroy(
    _ctx: ECSNodeLifecycleContext,
    value: Node
) -> void:
    if value != null:
        node_pool.release(value)
```

То есть `PackedScene` используется внутри `ECSNodePool.acquire()` как factory, а lifecycle отвечает только за attach/detach ownership.

#### Правила простого пула

- pool instantiate'ит node только когда нет reusable instance;
- pool переиспользует root node вместе со всей child hierarchy;
- `acquire()` не attach'ит node в дерево — это делает lifecycle;
- `release()` отсоединяет node от parent и кладёт в free list;
- pool не знает про ECS и не хранит per-entity state;
- pool не сбрасывает gameplay state автоматически;
- state reset выполняется gameplay/sync systems или custom lifecycle после acquire;
- pool может пропускать invalid instances, но не пытается умно восстанавливать scene state;
- `clear()` освобождает только закэшированные free nodes и должен вызываться игрой при teardown/reset world, если cached nodes больше не нужны.

Важно: pool — это runtime state, а не чистая configuration. Вопрос sharing/isolation решается composition root мира, а не lifecycle hook. При правильном pipeline каждый world получает собственную конфигурацию registry strategy/dependencies/pool. Sharing одного pool instance между worlds допустим только при сознательном global visual pool design.

#### Pool и child NodePath lifecycle

Child resolver не зависит от того, как root был создан. Для него нет разницы:

- root instantiated напрямую из `PackedScene`;
- root получен из pool;
- root передан через adopt pattern.

Если root hierarchy уже содержит `Sprite2D`, `AnimationPlayer`, `Area2D` и т.д., `ECSNodePathLifecycle` резолвит их одинаково. При release root node в pool вся hierarchy сохраняется и может быть переиспользована вместе с ним.

#### Dynamic scene selection с пулами

Один простой pool обслуживает одну `node_scene`. Если generic `VISUAL_ROOT` используется разными entity types, custom lifecycle может выбирать нужный pool из catalog по уже записанному scene id:

```text
VISUAL_SCENE_ID -> ORC -> orc_pool.acquire()
VISUAL_SCENE_ID -> ELF -> elf_pool.acquire()
```

Catalog и mapping принадлежат игре. Core не делает universal pool registry в первой версии.

### Dynamic scene per entity

Важное ограничение: fixed `ECSPackedSceneNodeLifecycle` подходит только когда один component id всегда использует одну сцену. В реальной игре generic `VISUAL_ROOT` часто используется разными entity types с разными PackedScene.

Первая версия поддерживает два рабочих паттерна.

#### Паттерн A: data-first late add

Entity создаётся без visual root component. Сначала записываются factory data, затем component добавляется:

```gdscript
var entity_id := buf.create_entity([
    ExampleIds.POSITION,
    ExampleIds.VISUAL_SCENE_ID,
])
buf.set_component(entity_id, ExampleIds.VISUAL_SCENE_ID, EnemySceneIds.ORC)
buf.add_component(entity_id, ExampleIds.VISUAL_ROOT)
```

Custom lifecycle в `on_create` читает уже записанный `VISUAL_SCENE_ID`, выбирает PackedScene или нужный pool из своего catalog/service и возвращает instance.

Это работает только если команды действительно выполняются в таком порядке. Поэтому правило первой версии:

- если scene зависит от per-entity данных, visual component добавляется **после** записи этих данных;
- visual component не включается в исходный `create_entity` composition;
- каталог сцен принадлежит lifecycle/service, а не core.

#### Паттерн B: spawn-intent component + adopt

Можно сохранить текущий паттерн с per-entity `PACKED_SCENE` component:

1. entity хранит `PACKED_SCENE` как spawn intent/data;
2. game-specific instantiate system создаёт Node;
3. system вызывает `add_component(entity, VISUAL_ROOT, node)`;
4. lifecycle получает этот Node как `initial_value` и либо adopt'ит его, либо только управляет последующим destroy;
5. `PACKED_SCENE` component удаляется как раньше.

Это лучше для сложных случаев: async loading, custom positioning перед attach, validation, scene variants, non-pooled specialty logic. В этом паттерне lifecycle не обязан уметь выбирать сцену сам.

### Почему нет универсального automatic dynamic factory в первой версии

Чтобы core сам выбирал PackedScene per entity, ему нужен дополнительный contract:

- где лежит scene id/path/resource;
- когда этот data component уже инициализирован;
- как resolver выбирает PackedScene;
- что делать при missing/invalid scene;
- нужно ли pooling;
- куда attach node;
- как обрабатывать async loading.

Это уже не lifecycle hook, а полноценная spawn/factory subsystem. В первую версию она не входит.

### Initial transform и ordering

Если visual component входит в исходный `create_entity` composition, `on_create` может выполниться до того, как blueprint запишет `POSITION` или другие initial values. Поэтому lifecycle не должен рассчитывать на final ECS state.

Допустимые стратегии:

- root Node создаётся сразу, а position синхронизируется обычной NodeSyncSystem до render;
- для точного initial positioning используется data-first late add;
- сложная initialization остаётся в game-specific instantiate system.

### Failure semantics

Godot/PGDECS используют soft errors через `push_error`, а не exceptions. Первая версия не делает rollback component membership при failed instantiation.

Рекомендуемый contract:

- invalid/missing scene — `push_error`;
- wrong root type — `push_error`;
- handler может вернуть `null`, но это degraded state;
- debug validation должна отлавливать такие случаи как можно раньше;
- transactional rollback create/add не входит в первую версию.

### Performance warning

`PackedScene.instantiate()` синхронный и может быть дорогим. В synchronous lifecycle стоимость попадает в command buffer flush. Для mass spawn это может создать frame spike.

Первая версия принимает это ограничение. Deferred instantiation queue, async loading и batch instantiate являются future work.

## Resolver lifecycle для child Node через NodePath

Дочерние Node-компоненты могут использовать похожий lifecycle, но вместо `PackedScene` источником является `NodePath` внутри уже существующей hierarchy.

Это не ownership lifecycle: resolver не создаёт и не освобождает child Node. Он только находит borrowed reference и записывает её в component storage.

### Root resolution semantics

Для обоих подходов нужен conceptual root Node, но его нельзя надёжно хранить как exported `Node` в Resource: Node принадлежит конкретной сцене/world и не является переносимым configuration object. Поэтому convenience implementations используют разные точно названные virtual resolvers:

```gdscript
# Owner/factory adapters: parent/container для attach instantiated или acquired root.
func resolve_attachment_parent(ctx: ECSNodeLifecycleContext) -> Node

# NodePath resolver: search root, внутри которого ищется child.
func resolve_root_node(ctx: ECSNodeLifecycleContext) -> Node
```

Игровой handler может переопределять нужный resolver полностью. Convenience implementations используют предсказуемые default strategies, но не заставляют сериализовать scene Node в Resource.

### `ECSNodePathLifecycle`

Пример target API:

```gdscript
class_name ECSNodePathLifecycle extends ECSNodeLifecycle

@export var root_component_id: int = 0
@export var child_path: NodePath
@export var required: bool = true

func on_create(
    ctx: ECSNodeLifecycleContext,
    initial_value: Node
) -> Node:
    if initial_value != null:
        return initial_value
    var root_node: Node = resolve_root_node(ctx)
    if root_node == null:
        if required:
            push_error("ECSNodePathLifecycle: root node is unavailable")
        return null
    if child_path.is_empty():
        if required:
            push_error("ECSNodePathLifecycle: child_path is empty")
        return null
    var node: Node = root_node.get_node_or_null(child_path)
    if node == null and required:
        push_error(
            "ECSNodePathLifecycle: node not found at path '%s'" % child_path
        )
    return node

func on_destroy(
    _ctx: ECSNodeLifecycleContext,
    _value: Node
) -> void:
    # Child Node является borrowed reference: его lifetime принадлежит root hierarchy.
    pass

func resolve_root_node(ctx: ECSNodeLifecycleContext) -> Node:
    if root_component_id == 0 or ctx.ecs == null:
        return null
    if not ctx.ecs.has_component(ctx.entity_id, root_component_id):
        return null
    var component_array: ECSComponentBaseArray = ctx.ecs.get_component_array(root_component_id)
    if component_array == null:
        return null
    return component_array.get_component(ctx.entity_id) as Node
```

Этот API требует либо dynamic `get_component` call, либо маленький additive generic accessor в `ECSManager`. Это надо решить при реализации. Для чистого core API предпочтителен explicit generic accessor, потому что generated typed methods не являются базовым контрактом.

### Ordering для root + child lifecycle

Если `VISUAL_ROOT` и `SPRITE` оба включены в исходный `create_entity` composition, порядок lifecycle hooks определяется порядком component ids в archetype, а не dependency order. Child hook может выполниться до создания root Node. Поэтому automatic NodePath resolution требует ordered late add:

```gdscript
var entity_id := buf.create_entity([
    ExampleIds.POSITION,
])
buf.add_component(entity_id, ExampleIds.VISUAL_ROOT)
buf.add_component(entity_id, ExampleIds.SPRITE)
buf.add_component(entity_id, ExampleIds.ANIMATION)
```

Command buffer выполняет add root раньше add child. Root `on_create` создаёт hierarchy, затем child `on_create` уже может найти в ней NodePath.

Если root сам зависит от factory data, порядок расширяется:

```gdscript
var entity_id := buf.create_entity([
    ExampleIds.POSITION,
    ExampleIds.VISUAL_SCENE_ID,
])
buf.set_component(entity_id, ExampleIds.VISUAL_SCENE_ID, EnemySceneIds.ORC)
buf.add_component(entity_id, ExampleIds.VISUAL_ROOT)
buf.add_component(entity_id, ExampleIds.SPRITE)
buf.add_component(entity_id, ExampleIds.ANIMATION)
```

Правило первой версии:

- dependency order задаётся порядком команд в game/blueprint code;
- core не сортирует lifecycle hooks по dependency graph;
- child NodePath components не должны входить в исходный create composition, если их root ещё не существует;
- future `owner_component_id` metadata может позволить validation или automatic ordering, но не входит в первую версию.

### Child destroy semantics

`ECSNodePathLifecycle.on_destroy` обычно no-op, потому что child Node принадлежит root hierarchy. При destroy entity root lifecycle освобождает всю hierarchy, а child references просто очищаются из storage.

Если child ссылается на Node вне root-owned hierarchy или имеет собственный ownership contract, нужен custom lifecycle, а не baseline resolver.

### Ownership правило для иерархии

Если root Node-owned hierarchy содержит дочерние Node-компоненты, ownership принадлежит root lifecycle. Дочерние components не должны independently release/free свои значения, даже если используют `ECSNodePathLifecycle` для automatic resolution.

Обязательные правила первой версии:

- child Node components считаются borrowed references;
- root lifecycle управляет всей иерархией целиком;
- `ECSNodePathLifecycle` только резолвит references и по умолчанию ничего не делает в `on_destroy`;
- при удалении root component gameplay должен удалять dependent child components в том же logical batch или гарантировать, что они больше не используются;
- destroy entity удаляет всю composition целиком, поэтому borrowed child references не требуют отдельного release;
- debugger mutation должен особенно аккуратно показывать такие reference removals, потому что generic ECS не знает parent-child dependency между component ids.

Long-term можно добавить explicit metadata `owner_component_id` для dependent child components, но это не входит в первую версию.

### `ECSNodeLifecycleContext`

Контекст одного события:

```gdscript
class_name ECSNodeLifecycleContext extends RefCounted

var ecs: ECSManager
var world: Node
var entity_id: int
var component_id: int
var storage_type: ECSComponent.Type
var reason: Reason
```

Предлагаемые `reason`:

- `ENTITY_CREATE` — component появился как часть исходного состава новой entity;
- `COMPONENT_ADD` — component добавлен к уже живой entity;
- `COMPONENT_REMOVE` — component удалён, entity продолжает жить;
- `ENTITY_DESTROY` — component удалён из-за destroy entity;
- `RESET` — component удалён из-за reset world.

`world` может быть `null` для standalone `ECSManager` в тестах или bootstrap-коде. Для manager, созданного через `ECSWorld`, предлагается хранить optional backreference на world. Нельзя делать её обязательной, потому что `ECSManager` сейчас может жить отдельно от Node world.

## Регистрация

### Composition root обязателен для нормального pipeline

Нормальный путь разработчика — не ручные вызовы `ECSManager.register_component`, а полный pipeline регистрации через `ECSWorldProfile` и `ECSComponentRegistryStrategy`.

Эта пара выступает composition root конкретного world template:

- profile/strategy описывают schema;
- game-specific dependencies создают или содержат pools;
- registry strategy создаёт/настраивает lifecycle adapters;
- lifecycle adapters получают pools как dependencies;
- `ECSWorld` применяет эту композицию при `apply_profile`.

Это позволяет создавать разные миры «по шаблону» с разными pools:

```text
World A -> Profile A -> Registry Strategy A -> visual pool A -> lifecycle A
World B -> Profile B -> Registry Strategy B -> visual pool B -> lifecycle B
```

Правило первой версии:

- lifecycle/pool wiring принадлежит composition root;
- low-level `ECSManager.register_component` остаётся для unit tests, bootstrap и специальных случаев;
- если developer переиспользует один и тот же profile/strategy/pool instance между worlds, это conscious sharing, а не проблема lifecycle core;
- если нужны isolated pools, composition root каждого world должен создавать или получать свой pool instance;
- pool lifetime управляется тем же composition root/game dependencies, который владеет world teardown/reset.

Это устраняет необходимость встроенного pool registry или global singleton в core.

### Низкоуровневый API

Это API для unit tests, bootstrap и special cases. Оно не является рекомендуемым gameplay pipeline: обычная регистрация идёт через composition root выше.

Расширить `ECSManager.register_component` optional параметром:

```gdscript
func register_component(
    component_id: int,
    component_type: ECSComponent.Type,
    node_lifecycle: ECSNodeLifecycle = null
) -> void
```

Предпочтительнее optional параметр, а не отдельная регистрация после storage registration: registration становится атомарной, и невозможно случайно создать entities между регистрацией storage и регистрацией lifecycle.

Правила:

- один lifecycle handler на component id;
- tags не могут иметь lifecycle;
- lifecycle разрешён только для storage types, чей generated value type является `Node` или наследником `Node`;
- lifecycle для `RESOURCE`, `PACKED_SCENE`, `REFCOUNTED`, `OBJECT`, `TWEEN`, shape Resource types и value/packed types — ошибка;
- для компонентов без lifecycle поведение не меняется;
- handler может быть переиспользован между component ids только если он stateless или сознательно рассчитан на это.

Для проверки «storage type является Node-derived» потребуется центральная metadata table или codegen support. Не следует hardcode разрозненные списки в нескольких местах.

### Registry strategy API

Registry strategy является composition root для schema и lifecycle wiring конкретного мира. Он не только возвращает storage types, но и собирает lifecycle adapters с уже настроенными dependencies/pools.

Сейчас:

```gdscript
func get_components() -> Dictionary[int, ECSComponent.Type]
```

Минимально invasive additive вариант:

```gdscript
func get_node_lifecycles() -> Dictionary[int, ECSNodeLifecycle]:
    return {}
```

`ECSComponentRegistryStrategy.apply_to()` делает:

```gdscript
for component_id in components:
    ecs.register_component(
        component_id,
        components[component_id],
        node_lifecycles.get(component_id, null)
    )
```

Validation:

- lifecycle id без зарегистрированного component id — ошибка;
- lifecycle для tag — ошибка;
- lifecycle для non-Node storage type — ошибка;
- lifecycle для unregistered id — ошибка.

Более чистый long-term вариант — `ECSComponentDefinition` с полями `id`, `storage_type`, `node_lifecycle`. Но это больший migration. Для первой версии рекомендуется parallel map, потому что он сохраняет существующий API.

## Точки вызова

Lifecycle должен вызываться на уровне `ECSManager`, а не generated storage. Причины:

1. manager знает component id и entity membership transitions;
2. generated storage знает только slot/default value;
3. batch create/destroy использует batch fast path и может обходить per-entity generated methods;
4. final removal (`remove_component` последнего component/tag) превращается в `destroy_entity`, и только manager видит это как единый lifecycle.

### Create entity

Для `create_entity_packed`:

1. создать entity и archetype membership;
2. инициализировать storage default;
3. если lifecycle есть, вызвать `on_create(ctx, null)`;
4. записать возвращаемый Node в component storage.

Для `create_entities_packed`:

- unmanaged components продолжают использовать batch fast path;
- managed components могут использовать batch storage initialization, затем per-entity `on_create` loop;
- object creation/scene attachment всё равно per-entity, поэтому оптимизировать нужно только после measured bottleneck.

### Add component

Для `ECSManager.add_component`:

1. выполнить archetype transition;
2. инициализировать storage default;
3. вызвать `on_create(ctx, initial_value)`;
4. записать returned Node.

`ECSCommandBuffer.add_component(entity, component, value)` уже поддерживает optional value, но сейчас выполняет manager add и затем отдельный `set_component`. Для lifecycle это неправильно: `on_create` увидит `null`, а потом value будет молча заменён. Нужно передать initial value в manager атомарно:

```gdscript
manager.add_component(real_entity_id, component_id, initial_value)
```

Внутри `on_create(ctx, initial_value)` handler решает:

- adopt supplied Node;
- проигнорировать supplied Node и создать/acquire owned Node сам;
- reject configuration через `push_error` и вернуть подходящее значение.

`null` по-прежнему означает отсутствие explicitly supplied Node.

### Remove component

Для `ECSManager.remove_component`:

1. захватить current Node до очистки;
2. выполнить membership transition;
3. вызвать `on_destroy(ctx, captured_value)` ровно один раз;
4. очистить storage slot.

Важное ограничение: inside `on_destroy` нельзя полагаться на `ecs.has_component(entity_id, component_id)`. Membership уже может быть снят. Handler должен использовать переданное `value`, а не перечитывать сам компонент.

### Destroy entity

Для `destroy_entity` и `destroy_entities_packed`:

- для каждого managed component захватить current Node до очистки;
- вызвать `on_destroy` ровно один раз;
- затем очистить storage и освободить entity id.

Batch destroy не должен терять hooks. Если у archetype нет managed components, текущий optimized path должен остаться максимально прежним. Если managed components есть, допустим per-entity loop ради корректности.

### Reset world

`ECSManager.reset()` уже сначала собирает entities и вызывает `destroy_entities_packed`, поэтому hooks должны сработать через destroy path. После этого `component.clear()` не должен вызывать hooks второй раз.

## Exactly-once и ownership contract

Для managed Node component должно выполняться:

- `on_create` может не создать объект, но если Node был создан/возвращён handler'ом, handler отвечает за него до `on_destroy`;
- `on_destroy` вызывается не более одного раза для одного component membership;
- implicit destroy при final removal не создаёт double-destroy;
- batch destroy не создаёт double-destroy;
- reset не создаёт double-destroy;
- direct generated storage access (`component_array.remove_entity`) считается low-level bypass и не обязан поддерживать lifecycle. Public contract — `ECSManager` и `ECSCommandBuffer`.

## Value replacement problem

Отдельная проблема: `set_component(entity, NODE, other_node)` может заменить managed Node без `on_destroy` для старого значения.

В первой версии рекомендуется explicit contract:

- значение managed Node component считается lifecycle-owned и immutable после create;
- gameplay не должен заменять его через generic `set_component`;
- смена Node reference выполняется как remove + add, либо через future explicit lifecycle API.

Long-term можно добавить `on_value_replaced(ctx, old_value, new_value)`, но это требует manager-mediated setter API и не закрывает прямой доступ через generated arrays. Поэтому не включать в первую версию.

## Синхронная модель первой версии

Первая версия должна быть synchronous: hooks вызываются в момент structural mutation внутри manager/command buffer flush.

Плюсы:

- exactly-once проще;
- `on_destroy` гарантированно видит captured Node;
- raw destroy и reset автоматически безопасны для managed components;
- не нужен отдельный event queue.

Ограничение: `on_create` не гарантирует, что все blueprint/default values уже записаны. Например, entity создаётся через `create_entity`, а `POSITION` применяется отдельным `set_component` позже в том же или следующем buffer. Поэтому первоначальная синхронизация ECS state → Node остаётся задачей sync systems. Lifecycle handler отвечает за ownership/attachment, а не за полную initial state reconciliation.

Если позже понадобится initialization после применения всех initial values, нужен отдельный deferred lifecycle event queue. Это осознанно выносится за пределы первой версии.

## Ограничения hooks

Hook выполняется во время structural mutation/command buffer flush. Поэтому в первой версии:

- hook может создавать/acquire/release Nodes;
- hook может добавлять/удалять Nodes в scene tree;
- hook не должен вызывать structural ECS mutations (`create_entity`, `destroy_entity`, `add_component`, `remove_component`);
- hook не должен рассчитывать на полный final composition новой entity;
- hook должен выполняться на main thread;
- hook не должен хранить entity id дольше lifetime membership без собственной защиты от stale generation.

В debug build стоит добавить reentrancy guard: если lifecycle hook косвенно вызывает structural mutation, `push_error`.

## Связь с intent pipeline

Lifecycle hooks не отменяют intent pipeline.

Lifecycle подходит для простого synchronous ownership:

- acquire Node из pool;
- add Node в scene tree;
- release Node в pool при detach/destroy.

Intent pipeline остаётся нужным для сложного lifecycle:

- release должен происходить после другой системы в определённом порядке;
- gameplay хочет отложить destroy на несколько кадров;
- нужны промежуточные состояния death/despawn;
- object shared или ownership не принадлежит компоненту;
- нужен сложный batching/ordering.

Документация должна явно сказать: это два разных механизма. Не использовать оба на одном component id, если только handler сознательно не интегрирован с intent-системами.

## Пример target API

```gdscript
class_name ExampleNodePoolLifecycle extends ECSNodeLifecycle

@export var node_pool: ECSNodePool
@export var root_path: NodePath

func on_create(
    ctx: ECSNodeLifecycleContext,
    initial_value: Node
) -> Node:
    if initial_value != null:
        return initial_value
    var node: Node2D = node_pool.acquire()
    var parent: Node = resolve_attachment_parent(ctx)
    if parent != null and node.get_parent() == null:
        parent.add_child(node)
    return node

func on_destroy(
    _ctx: ECSNodeLifecycleContext,
    value: Node
) -> void:
    if value != null:
        node_pool.release(value)

func resolve_attachment_parent(ctx: ECSNodeLifecycleContext) -> Node:
    if ctx.world == null:
        return null
    if not root_path.is_empty():
        return ctx.world.get_node_or_null(root_path)
    return ctx.world
```

Registration:

```gdscript
func get_components() -> Dictionary[int, ECSComponent.Type]:
    return {
        ExampleIds.POSITION: ECSComponent.Type.PACKED_VECTOR2,
        ExampleIds.VISUAL_ROOT: ECSComponent.Type.NODE2D,
        ExampleIds.ANIMATION: ECSComponent.Type.ANIMATION_PLAYER,
    }

func get_node_lifecycles() -> Dictionary[int, ECSNodeLifecycle]:
    return {
        ExampleIds.VISUAL_ROOT: visual_root_lifecycle,
        ExampleIds.ANIMATION: animation_path_lifecycle,
    }
```

`VISUAL_ROOT` использует owner/factory lifecycle. `ANIMATION` использует `ECSNodePathLifecycle` как resolver borrowed reference внутри иерархии `VISUAL_ROOT`.

## Versioning и release requirements

Эта функция является additive runtime API, но меняет публичный способ регистрации Node-компонентов и добавляет новый lifecycle contract. Поэтому вместе с реализацией поднимается minor version PGDECS runtime:

```text
2.6.3 -> 2.6.4
```

Реализация не считается завершённой без release paperwork:

- обновить `addons/pgdecs/plugin.cfg` до `2.6.4`;
- обновить root `README.md`, где указана current version;
- добавить запись `## [2.6.4]` в `addons/pgdecs/ecs/CHANGELOG.md`;
- обновить `CHEATSHEET.md`, `FRAMEWORK.md`, `OBJECT_COMPONENTS.md`, `INTENT_PIPELINE.md`, `AGENTS.md` и при необходимости `MIGRATION.md`;
- явно указать в changelog, что API additive, но lifecycle ownership contract меняет рекомендуемый способ управления Node references;
- задокументировать, что intent pipeline остаётся для сложного asynchronous lifecycle.

## План реализации

### Этап 1: core contract

1. Добавить `ECSNodeLifecycle` и `ECSNodeLifecycleContext`.
2. Расширить `ECSManager.register_component` optional `node_lifecycle` параметром.
3. Хранить handlers в `_component_node_lifecycles: Dictionary[int, ECSNodeLifecycle]`.
4. Добавить центральную Node-derived storage type metadata/validation.
5. Добавить optional world backreference для context.
6. Добавить public introspection только при необходимости debugger/tests.

### Этап 2: schema registration

1. Добавить `ECSComponentRegistryStrategy.get_node_lifecycles()` с default empty map.
2. Передать handlers в `register_component`.
3. Добавить validation ошибок в debug build.

### Этап 3: manager invocation

1. Инструментировать `create_entity_packed`.
2. Инструментировать `create_entities_packed` без потери batch fast path для unmanaged components.
3. Расширить `add_component` optional initial value и вызвать create hook.
4. Инструментировать `remove_component` и final-removal path без double-destroy.
5. Инструментировать `destroy_entity` и `_destroy_archetype_batch`.
6. Проверить `reset()` exactly-once semantics.

### Этап 4: command buffer integration

1. Передавать `command.component_value` в `ECSManager.add_component` как initial value.
2. Не выполнять отдельный overwrite после create hook.
3. Сохранять точный порядок lifecycle-visible команд: ADD/REMOVE и SET не coalesce'ятся, потому что hooks могут наблюдать membership и component data. Безопасной остаётся только отмена create+destroy для temp entity, которая никогда не становится visible outside the buffer.

### Этап 5: Node creation/resolution adapters

1. Реализовать или примерно зафиксировать `ECSPackedSceneNodeLifecycle` для static scene per component id.
2. Реализовать example `ECSNodePoolLifecycle`, где lifecycle получает уже настроенный pool параметром, а PackedScene живёт внутри pool factory.
3. Реализовать или примерно зафиксировать `ECSNodePathLifecycle` для child Node resolution через `NodePath`.
4. Покрыть ordered root+child late add: root создаёт hierarchy, child резолвит nodes внутри неё.
5. Покрыть data-first late add паттерн для dynamic per-entity scene selection.
6. Покрыть adopt-паттерн, когда game-specific instantiate system передаёт уже созданный Node через `add_component(..., node)`.
7. Решить перед реализацией, являются ли `ECSPackedSceneNodeLifecycle` и `ECSNodePathLifecycle` core convenience API или остаются example adapters.

### Этап 6: dependency metadata, optional future

Не включать в первую обязательную версию, но предусмотреть следующий шаг:

- explicit `owner_component_id` или dependency metadata для child Node components;
- validation, что child component не добавляется раньше root;
- automatic ordering или diagnostics для root+child lifecycle;
- возможно, helper/system для сложного поиска child Nodes, который не покрывается простым `NodePath`.

Первая версия вместо этого использует ordered late add и `ECSNodePathLifecycle`.

### Этап 7: example, документация и release paperwork

1. Добавить example lifecycle adapters для `ECSNodePool`, `ECSPackedSceneNodeLifecycle` и `ECSNodePathLifecycle`.
2. Обновить `OBJECT_COMPONENTS.md`, `INTENT_PIPELINE.md`, `FRAMEWORK.md`, `CHEATSHEET.md` и `AGENTS.md`.
3. Явно описать отличие lifecycle hooks от intent pipeline.
4. Обновить debugger docs: managed Node components больше не являются lifecycle bypass, unmanaged Node components всё ещё опасны.
5. Поднять version до `2.6.4` в `addons/pgdecs/plugin.cfg` и root `README.md`.
6. Добавить `## [2.6.4]` в `addons/pgdecs/ecs/CHANGELOG.md` с описанием lifecycle hooks, NodePath resolver, pool/direct PackedScene creation и ограничений первой версии.
7. При необходимости дополнить `MIGRATION.md` рекомендациями перехода с ручного intent release на managed Node lifecycle.

### Этап 8: тесты

Обязательные unit tests:

1. `create_entity` вызывает `on_create` и сохраняет returned Node.
2. `add_component` вызывает `on_create`.
3. `remove_component` вызывает `on_destroy` с captured Node ровно один раз.
4. `destroy_entity` вызывает `on_destroy` для каждого managed component ровно один раз.
5. final component removal → implicit destroy не вызывает double-destroy.
6. `create_entities` / `destroy_entities` batch вызывают hooks для каждой entity.
7. command buffer `add_component(..., initial_value)` передаёт этот Node в `on_create` и не перезаписывает returned Node.
8. reset world вызывает destroy hooks ровно один раз.
9. unmanaged components не получают lifecycle overhead/errors.
10. lifecycle registration validation: tag, unregistered id, non-Node storage type.
11. reentrant structural mutation в hook даёт debug error.
12. example pool lifecycle возвращает Node в pool.
13. specialized Node storage type, например `TIMER`, принимает correct subclass и rejects wrong subclass через type validation.
14. static `PackedScene` lifecycle инстанцирует root Node, attach'ит к parent/world и освобождает при destroy.
15. pool-backed lifecycle получает pool параметром, использует `PackedScene` внутри pool factory и возвращает Node в pool.
16. dynamic data-first late add: lifecycle читает ранее записанный scene id и выбирает правильную PackedScene.
17. adopt pattern: `add_component(..., node)` передаёт уже созданный Node, и lifecycle не создаёт второй instance.
18. missing/invalid PackedScene даёт `push_error` и documented degraded behavior без rollback transaction.
19. `ECSNodePathLifecycle` резолвит child Node по пути внутри root Node и не вызывает release/free в `on_destroy`.
20. ordered root+child late add работает в одном command buffer: root hook выполняется до child hook.
21. missing root Node или missing child path даёт `push_error`/`null` согласно configured required mode.
22. simple pool повторно использует root node вместе с hierarchy, не attach'ит в `acquire` и отсоединяет в `release`.
23. reused pooled Node не создаётся заново через `PackedScene.instantiate()` и не дублируется в scene tree.

### Этап 9: performance validation

1. Прогнать обычный composer gates.
2. Прогнать существующие performance tests.
3. Отдельно сравнить create/destroy unmanaged entities до/после: для компонентов без lifecycle регрессия должна быть минимальной.
4. Не оптимизировать managed path до появления measured bottleneck: object acquire/release обычно доминирует над loop.

## Закрытые решения

- Scope первой версии: только Node-derived component values.
- `RESOURCE`, `PACKED_SCENE`, `REFCOUNTED`, generic `OBJECT`, `TWEEN` и shape Resource types не поддерживаются как managed component values.
- `PackedScene` при этом разрешён как factory configuration внутри Node lifecycle или pool; это не делает `PACKED_SCENE` supported lifecycle storage type.
- Lifecycle typing использует `Node`, а не generic `Variant`.
- Creation behavior опционален; обычно только root Node component имеет owner/factory lifecycle.
- Child Node components внутри root-owned hierarchy являются borrowed references. Они могут заполняться вручную игровой bind system или использовать `ECSNodePathLifecycle` как resolver, но не как owner.
- Root Node не сериализуется как scene Node в lifecycle Resource. Owner/factory adapters используют `resolve_attachment_parent(ctx)` для parent/container, а `ECSNodePathLifecycle` использует `resolve_root_node(ctx)` как search root.
- Generated component storage classes не меняются.
- Lifecycle подключается на уровне registered component id через schema registration.
- Полный pipeline регистрации через profile/registry strategy является обязательным нормальным путём; strategy/profile выступают composition root конкретного world template и владеют wiring pools/lifecycles.
- Первая версия synchronous; deferred initialization queue не входит в scope.
- Universal automatic dynamic scene factory не входит в scope; поддерживаются fixed scene lifecycle, fixed pool lifecycle, data-first late add и adopt pattern.
- Pool является отдельно настраиваемым runtime-service параметром lifecycle; lifecycle не hardcode'ит PackedScene в pooled mode.
- Простой pool только instantiate'ит и переиспользует nodes; automatic gameplay state reset не входит в его contract.
- Async loading и batch/deferred instantiate не входят в первую версию.
- Реализация поднимает PGDECS runtime version `2.6.3 -> 2.6.4` и обязана обновить docs/changelog.

## Открытые решения перед реализацией

1. Оставляем ли имена `on_create`/`on_destroy` или выбираем более точные `on_attach`/`on_detach`.
   Рекомендация: оставить `on_create`/`on_destroy`, но точно документировать semantics.
2. Нужен ли unified `ECSComponentDefinition` вместо parallel lifecycle map.
   Рекомендация: parallel map сейчас, definition object позже при появлении дополнительных metadata.
3. Запрещаем ли value replacement жёстко или только документируем.
   Рекомендация: документировать как unsupported в первой версии; не ломать generic setter.
4. Нужна ли explicit metadata `owner_component_id` для dependent child Node components.
   Рекомендация: не в первой версии; сначала документированный root-ownership invariant.
5. Где живут `ECSPackedSceneNodeLifecycle` и `ECSNodePathLifecycle`: core convenience implementation или example adapters.
   Рекомендация: начать с example adapters, перенести в core после стабилизации root resolution/release policy.
6. Какая root resolution policy используется по умолчанию для instantiation: attach to world, explicit root path или detached Node.
   Рекомендация: explicit root path, fallback attach to world; detached режим только явный opt-in.
7. Нужен ли generic typed/untyped component accessor в `ECSManager` для resolver lifecycle.
   Рекомендация: добавить маленький additive accessor, чтобы resolver не зависел от generated method shape.
8. Остаётся ли `ECSNodePool` example service или становится small core utility.
   Рекомендация: пока использовать существующий example service; переносить в core только если lifecycle API станет core-stable. Pool isolation при этом не решается core, а принадлежит composition root мира.

## Связь с debugger iteration 2/3

До появления lifecycle hooks debugger mutation Node components остаётся потенциальным lifecycle bypass. После реализации hooks можно различать:

- managed Node component: remove/destroy вызывает registered `on_destroy`, поэтому не является lifecycle bypass;
- unmanaged Node component: риск остаётся, потому что ECS не знает, borrowed это reference или owned reference.

Для unmanaged borrowed references debugger warning должен быть мягче, чем для unknown external ownership, но это уже потребует metadata о root ownership. До появления такой metadata safest default — explicit bypass confirmation.
