class_name ECSWorldProfile extends Resource

## Composition root мира: регистрация компонентов, run groups и систем — кодом.
## Игра наследует профиль, держит `@export`-зависимости (сервисы, пулы) и пробрасывает
## их в конструкторы систем и lifecycle adapters.

## Регистрация схемы до bootstrap scene entities: теги, компоненты, lifecycle.
## Вызывается ECSWorld.apply_profile. Прямые вызовы ecs.register_tag / ecs.register_component.
func register_components(_ecs: ECSManager) -> void:
	pass

## Объявление run groups: порядок вызовов = порядок выполнения.
## world.add_system_group(name, ECSSystemScheduler.ProcessHook.*, hz).
## Базовая реализация пустая: группы объявляются явно.
func register_system_groups(_world: ECSWorld) -> void:
	pass

## Создание и регистрация систем: world.add_system(MySystem.new(ecs, deps)).
## Система в необъявленной группе — ошибка (см. ECSWorld.add_system).
func register_systems(_world: ECSWorld) -> void:
	pass

## Convenience API для callers, применяющих profile вне lifecycle ECSWorld.
func apply_to_world(world: ECSWorld) -> void:
	world.apply_profile(self)
