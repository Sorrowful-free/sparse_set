# План: lifecycle hooks для Node-компонентов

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

Поэтому:

- lifecycle регистрируется только для тех component ids, которым нужен ownership behavior;
- `on_create` по умолчанию просто возвращает `initial_value`;
- `on_destroy` по умолчанию ничего не делает;
- для дочерних узлов обычно вообще не регистрируется lifecycle;
- существование handler без переопределённых методов допустимо, но бессмысленно и может получать debug warning.

Пример composition:

```text
VISUAL_ROOT  -> managed Node2D, создаётся/освобождается lifecycle
SPRITE       -> unmanaged Sprite2D, найден в иерархии VISUAL_ROOT
ANIMATION    -> unmanaged AnimationPlayer, найден в иерархии VISUAL_ROOT
HITBOX       -> unmanaged Area2D, найден в иерархии VISUAL_ROOT
```

Только `VISUAL_ROOT` получает lifecycle. Остальные components хранят references внутри root-owned hierarchy.

### Ownership правило для иерархии

Если root Node-owned hierarchy содержит дочерние Node-компоненты, ownership принадлежит root lifecycle. Дочерние components не должны independently release/free свои значения.

Обязательные правила первой версии:

- child Node components считаются borrowed references;
- root lifecycle управляет всей иерархией целиком;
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

### Низкоуровневый API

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
@export var parent_path: NodePath

func on_create(
    ctx: ECSNodeLifecycleContext,
    initial_value: Node
) -> Node:
    if initial_value != null:
        return initial_value
    var node: Node2D = node_pool.acquire()
    var parent: Node = null
    if ctx.world != null and not parent_path.is_empty():
        parent = ctx.world.get_node_or_null(parent_path)
    if parent != null and node.get_parent() == null:
        parent.add_child(node)
    return node

func on_destroy(
    _ctx: ECSNodeLifecycleContext,
    value: Node
) -> void:
    if value != null:
        node_pool.release(value)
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
    }
```

`ANIMATION` остаётся unmanaged borrowed reference и заполняется отдельной bind/sync логикой из иерархии `VISUAL_ROOT`.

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
3. Проверить coalescing: create+remove/add+remove не должны вызывать лишние hooks для cancelled operations.

### Этап 5: hierarchy helper, optional

Не включать в первую обязательную версию, но предусмотреть следующий шаг:

- helper/system для поиска child Nodes в root-owned hierarchy и записи их в dependent components;
- например `SPRITE`, `ANIMATION`, `HITBOX` могут заполняться из `VISUAL_ROOT` через явную игровую bind system.

Это не должен делать core автоматически без schema metadata, потому что naming/path conventions различаются между проектами.

### Этап 6: example и документация

1. Добавить example lifecycle adapter для `ECSNodePool`.
2. Обновить `OBJECT_COMPONENTS.md`, `INTENT_PIPELINE.md`, `FRAMEWORK.md`, `CHEATSHEET.md` и `AGENTS.md`.
3. Явно описать отличие lifecycle hooks от intent pipeline.
4. Обновить debugger docs: managed Node components больше не являются lifecycle bypass, unmanaged Node components всё ещё опасны.

### Этап 7: тесты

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

### Этап 8: performance validation

1. Прогнать обычный composer gates.
2. Прогнать существующие performance tests.
3. Отдельно сравнить create/destroy unmanaged entities до/после: для компонентов без lifecycle регрессия должна быть минимальной.
4. Не оптимизировать managed path до появления measured bottleneck: object acquire/release обычно доминирует над loop.

## Закрытые решения

- Scope первой версии: только Node-derived component values.
- `RESOURCE`, `PACKED_SCENE`, `REFCOUNTED`, generic `OBJECT`, `TWEEN` и shape Resource types не поддерживаются.
- Lifecycle typing использует `Node`, а не generic `Variant`.
- Creation behavior опционален; обычно только root Node component имеет lifecycle.
- Child Node components внутри root-owned hierarchy являются borrowed references и обычно не имеют собственного lifecycle.
- Generated component storage classes не меняются.
- Lifecycle подключается на уровне registered component id через schema registration.
- Первая версия synchronous; deferred initialization queue не входит в scope.

## Открытые решения перед реализацией

1. Оставляем ли имена `on_create`/`on_destroy` или выбираем более точные `on_attach`/`on_detach`.
   Рекомендация: оставить `on_create`/`on_destroy`, но точно документировать semantics.
2. Нужен ли unified `ECSComponentDefinition` вместо parallel lifecycle map.
   Рекомендация: parallel map сейчас, definition object позже при появлении дополнительных metadata.
3. Запрещаем ли value replacement жёстко или только документируем.
   Рекомендация: документировать как unsupported в первой версии; не ломать generic setter.
4. Нужна ли explicit metadata `owner_component_id` для dependent child Node components.
   Рекомендация: не в первой версии; сначала документированный root-ownership invariant.

## Связь с debugger iteration 2/3

До появления lifecycle hooks debugger mutation Node components остаётся потенциальным lifecycle bypass. После реализации hooks можно различать:

- managed Node component: remove/destroy вызывает registered `on_destroy`, поэтому не является lifecycle bypass;
- unmanaged Node component: риск остаётся, потому что ECS не знает, borrowed это reference или owned reference.

Для unmanaged borrowed references debugger warning должен быть мягче, чем для unknown external ownership, но это уже потребует metadata о root ownership. До появления такой metadata safest default — explicit bypass confirmation.
