# Регистрация через код: удаление strategy-слоя (v3.0.0)

Компоненты, run groups и системы конфигурировались тремя слоями Resource-объектов: `ECSComponentRegistryStrategy` (словари схемы), `ECSSystemGroupConfig` (поля группы) и `ECSSystemStrategy`/`ECSChunkSystemStrategy` (фабрика системы). На каждую систему требовался парный класс-стратегия, зависимости проталкивались вручную через `@export` каждой стратегии.

Решено: вся регистрация — код в виртуальных методах `ECSWorldProfile` (`register_components(ecs)`, `register_system_groups(world)`, `register_systems(world)`); мир получает плоский API `register_component`/`register_tag`/`add_system_group(name, hook, hz)`/`add_system(system, run_group)`. Зависимости системам передаются через конструктор из `@export`-полей профиля. `ProcessHook` переехал на `ECSSystemScheduler`, `ECSSystemGroupConfig` и все strategy-классы удалены.

Мотив: контроль состава мира в коде и в одном месте (профиль обязателен, `apply_profile` фиксирует порядок components → scene blueprint → groups → systems), тестируемость без `.tres`-ресурсов, удаление прослоек — стратегия была неизменяемой обёрткой над одним `new()` системы, а её валидация дублировала `ECSManager`.

## Considered Options

- **Deprecated strategy API на один релиз** — отклонено: прецеденты 2.0.0 (bridge) и 2.5.0 (slot-реестры) резали сразу; параллельные пути удваивают поверхность поддержки.
- **Профиль как RefCounted / регистрация без профиля на world** — отклонено: обязательный профиль предотвращает рассинхрон порядка вызовов; `@export` на Resource-профиле сохраняет inspector-тюнинг сервисов.
- **`execution_order` параметр групп** — отклонён: порядок вызовов `add_system_group` = порядок выполнения, сортировка не нужна.
- **Дефолтные группы из базы / `install_defaults` хелпер** — отклонены: базовые методы пустые; частичная кастомизация дефолтов невозможна без переопределения всего метода, значит явные строки честнее.
- **Мягкая проверка run_group** — отклонена: `add_system` в неизвестную группу = `push_error` и отказ; опечатка в имени группы — громкая ошибка, а не тихо мёртвая система.

## Consequences

- Inspector-переключатели `enabled` на стратегиях и группах исчезают; `enabled` остаётся на системе, `set_system_group_enabled`/`set_system_group_hz` — на world.
- `ECSChunkSystemStrategy` уходит без замены: `use_worker_pool`/`change_detection`/`parallel_settings` — поля на `ECSSystemChunkBase`, выставляются в `register_systems`.
- Миграция игровых проектов — см. MIGRATION.md §3.0.
