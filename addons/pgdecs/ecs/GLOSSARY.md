# PGDECS

Entity-Component-System фреймворк для Godot 4: packed storage на sparse set + архетипы, chunk-итерация, deferred structural changes через command buffer.

## Language

**Entity**:
Числовой handle (`int`) с поколением и слотом; не объект. Данные сущности живут в **Component** storage её **Archetype**.

**Component**:
Тип данных сущности, хранимый в SoA-буфере внутри **Archetype**. Идентифицируется `component_id: int`, тип хранилища — `ECSComponent.Type`.

**Tag**:
**Component** без данных: только membership в **Archetype**. Регистрируется `register_tag`, не имеет lifecycle.

**Archetype**:
Хранилище всех **Entity** с одинаковым набором **Component**. Миграция сущности между архетипами — при add/remove компонента.

**World** (`ECSWorld`):
Godot-Node, владеющий `ECSManager`, `ECSSystemRunner` и `ECSSystemScheduler`. Точка входа: `apply_profile` с **World Profile**.

**World Profile** (`ECSWorldProfile`):
Resource-composition root мира. Игровой наследник переопределяет `register_components`, `register_system_groups`, `register_systems` и держит `@export`-зависимости. Обязателен: `apply_profile` фиксирует порядок регистрации.
_Avoid_: стратегия конфигурации, config resource

**Run Group**:
Именованная фаза выполнения **System**: привязка к Godot hook (`PHYSICS_PROCESS`/`PROCESS`/`MANUAL`), частота `hz`, порядок = порядок объявления через `add_system_group`.
_Avoid_: process hook group config, schedule entry

**System** (`ECSSystemBase`, `ECSSystemChunkBase`):
RefCounted-единица логики: `process_system(delta)` / `process_chunk(chunk, delta)`. Принадлежит одной **Run Group** (`run_group`), зависимости — через конструктор.

**Command Buffer** (`ECSCommandBuffer`):
Очередь отложенных structural changes (**Entity** create/destroy, **Component** add/remove/set). Flush — runner после системы, не внутри `process_chunk`.

**Component Lifecycle** (`ECSComponentLifecycle`):
Синхронные `on_create`/`on_destroy` hooks на registered **Component** id для reference-типов (Node, RID и т.п.). Передаётся напрямую в `register_component`.

**Intent**:
**Tag**-компонент, выражающий запрос на асинхронный/сложный lifecycle (bind → sync → release → destroy sweep). Паттерн описан в INTENT_PIPELINE.md.

**Dependencies**:
Внешние Resource-сервисы (пул нод, navmesh и т.п.), которые **World Profile** держит в `@export`-полях и пробрасывает в конструкторы **System** и в **Component Lifecycle** adapters.
_Avoid_: service locator, registry

**System Strategy** (removed in 3.0.0):
Бывший Resource-фабрикант **System** (`create_system`). Удалён: системы создаются напрямую в `register_systems` **World Profile**.
_Avoid_: любое новое использование термина "стратегия" для конфигурации систем

**Component Registry Strategy** (removed in 3.0.0):
Бывший Resource с `get_tags()`/`get_components()`/`get_component_lifecycles()`. Удалён: **Component** и **Tag** регистрируются прямыми вызовами в `register_components`.
_Avoid_: registry strategy, schema strategy
