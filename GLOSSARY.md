# PGDECS

Термины ECS-движка и отдельного инструмента отладки, который наблюдает и изменяет ECS world из редактора Godot.

## Language

**ECS World**:
Узел `ECSWorld` в запущенной сцене, который владеет одним `ECSManager`, runner систем и applied profile.
_Avoid_: просто world, если из контекста не ясно, что речь о runtime-узле

**Runtime Probe**:
Autoload из отдельного debugger addon, работающий в процессе игры и exposing доступ к одному или нескольким **ECS World** через Godot debugger protocol.
_Avoid_: agent, bridge, debug server

**Editor Debugger Tab**:
UI внутри Godot editor debugger, который отображает состояние **ECS World** и отправляет команды в **Runtime Probe**.
_Avoid_: dock, inspector, если речь именно о debugger UI в редакторе

**Component**:
Зарегистрированный id с typed SoA storage, который хранит значение для entity.
_Avoid_: property, field

**Tag**:
Зарегистрированный id, который обозначает только membership в archetype и не имеет component value storage.
_Avoid_: marker component, empty component

**Archetype**:
Множество entities с одинаковым составом из **Component** и **Tag** ids.
_Avoid_: entity type, class

**Entity Inspector**:
Часть **Editor Debugger Tab**, которая показывает состав и значения одной entity и позволяет запрашивать их изменение.
_Avoid_: node inspector, object inspector

**Mutation Intent**:
Команда от **Editor Debugger Tab** к **Runtime Probe** на изменение entity или world, которая применяется не мгновенно, а в безопасной точке main-thread кадра.
_Avoid_: mutation command, если важно отличать deferred intent от уже выполненной операции

**Query Filter**:
Набор required и forbidden **Component**/**Tag** ids, который **Runtime Probe** превращает в `ECSQuery` для построения filtered entity list.
_Avoid_: sorting, search filter

**Filtered Entity List**:
Стабильно упорядоченный результат **Query Filter**, по которому **Entity Inspector** перемещается Previous/Next.
_Avoid_: query results, если важна именно UI-последовательность навигации

**Debugger Mutation System**:
ECS system из отдельного debugger addon, которая запускается в конце выбранной run group и превращает staged **Mutation Intent** batches в команды `ECSCommandBuffer`.
_Avoid_: editor system, если неясно, что она runtime system в игре

**Deferred Commit Batch**:
Набор validated mutations одной entity или одного create/destroy действия, который применяется через `ECSCommandBuffer` одной серией без гарантии rollback.
_Avoid_: transaction, если речь не о настоящем all-or-nothing rollback
