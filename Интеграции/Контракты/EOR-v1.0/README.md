# Канонический контракт EOR RabbitMQ v1.0

**Статус:** слепок фактических правил текущего кода `1C_EOR/main`, не проект будущего поведения.  
**Версия схемы:** `1.0`.  
**Источник аудита:** `1C_PDM_Enhanced/main`, `1C_EOR/main`, `1C_ERP_Enhanced/main`, проверка 2026-12-24.

## 1. Назначение

Контракт отражает реализованный Gate 2. Точные имена EventType сверены с BSL-кодом всех трёх систем. Для PDM → ERP фактическое значение — `ItemSnapshotPublished`; имя файла схемы `PDM-to-ERP.NomenclatureSnapshotPublished.schema.json` сохранено как историческое имя артефакта.

Этот каталог фиксирует JSON-конверты, которые фактически принимают два входящих обработчика EOR, и конверты, которые формирует EOR Outbox для PDM и ERP.

Контракт разделён по направлениям, поскольку входящие обработчики PDM → EOR и ERP → EOR имеют разные правила проверки Payload.

## 2. Канонические значения

- Единственный подтверждённый код типа сущности для обоих обработчиков: `Nomenclature`.
- `Item` текущим кодом EOR не принимается.
- Версия схемы: `1.0`.
- PDM → EOR: `RegisterEntityRequested`.
- ERP → EOR: `ERPSourceObjectRegistrationRequested`.
- EOR → PDM: `EntityRegistrationConfirmed`.
- EOR → ERP: `ERPSourceObjectRegistrationConfirmed`.

Важно: в текущем коде нет подтверждённого события `EntityRegistered`. Использование такого имени вместо фактических имён выше приведёт к расхождению с Outbox EOR.

## 3. Файлы

| Файл | Назначение |
|---|---|
| `PDM-to-EOR.RegisterEntityRequested.schema.json` | Входящая регистрация номенклатуры из PDM |
| `ERP-to-EOR.ERPSourceObjectRegistrationRequested.schema.json` | Обратная привязка локального объекта ERP к существующему EntityId |
| `EOR-to-PDM.EntityRegistrationConfirmed.schema.json` | Подтверждение регистрации для PDM |
| `EOR-to-ERP.ERPSourceObjectRegistrationConfirmed.schema.json` | Подтверждение привязки ERP |
| `PDM-to-ERP.NomenclatureSnapshotPublished.schema.json` | Полный снимок номенклатуры PDM → ERP после получения EntityId; фактический EventType — `ItemSnapshotPublished` |
| `examples/` | Примеры пяти типов сообщений |

## 4. Существенные фактические правила валидации

### 4.1. Общие поля входящего Envelope

Оба входящих обработчика требуют точные имена полей:

`MessageId`, `CreatedAtUtc`, `EventTimestampUtc`, `SourceSystemInstance`, `SourceObjectId`, `EntityType`, `EventType`, `EntityVersion`, `SchemaVersion`, `CorrelationId`, `CausationId`, `Payload`.

Оба обработчика проверяют:
- `MessageId`: строка длиной ровно 36 символов, затем успешное преобразование в GUID;
- `CreatedAtUtc`, `EventTimestampUtc`: непустые строки;
- `SourceSystemInstance`: непустая строка, максимум 50 символов;
- `SourceObjectId`: непустая строка, максимум 150 символов;
- `EntityType`: строка строго `Nomenclature`;
- `EntityVersion`: число не меньше 1 (код не требует целочисленный тип);
- `SchemaVersion`: строка строго `1.0`;
- `CorrelationId`: непустая строка, максимум 64 символа;
- `CausationId`: непустая строка, максимум 64 символа;
- `Payload`: JSON-объект.

### 4.2. Даты и nullable-поля

Входящие обработчики **не разбирают даты** и не проверяют ISO 8601, суффикс `Z`, смещение часового пояса или календарную корректность. Фактическое условие — только строка и отсутствие пустого значения.

`CausationId` обязателен как непустая строка. Ни `null`, ни `""` не проходят проверку, в том числе для первого `RegisterEntityRequested`.

`EntityId` не является обязательным верхнеуровневым полем ни одного из двух входящих обработчиков. Неизвестные/дополнительные свойства верхнего уровня код явно не запрещает. Для ERP → EOR корпоративный `EntityId` обязателен **внутри Payload**.

### 4.3. PDM → EOR Payload

Для `RegisterEntityRequested` обязательны:
- `SourceObjectId` — строка, совпадает с верхнеуровневым `SourceObjectId`;
- `EntityType` — строка, совпадает с верхнеуровневым `EntityType`;
- `EntityVersion` — число, совпадает с верхнеуровневым `EntityVersion`;
- верхнеуровневый и вложенный `EntityVersion` должны быть равны 1;
- `InitialSnapshot` — объект.

Внутри `InitialSnapshot` проверяется только `Наименование`: непустая строка длиной не более 150 символов. Остальные поля снимка текущий обработчик не валидирует.

### 4.4. ERP → EOR Payload

Для `ERPSourceObjectRegistrationRequested` обязательны:
- `EntityId` — строка длиной 36 символов, успешно преобразуемая в GUID;
- `ERPSourceObjectId` — непустая строка максимум 150 символов, равная верхнеуровневому `SourceObjectId`;
- `ERPSourceObjectType` — строка строго `Nomenclature`;
- `EntityVersion` — число, равное верхнеуровневому `EntityVersion`;
- `InitialSnapshot` — объект.

Внутренние поля `InitialSnapshot` ERP обработчик не проверяет. EOR проверяет существование `EntityId`, тип корпоративной сущности, активность экземпляра-источника и принадлежность источника к ERP.

### 4.5. Ответы EOR Outbox

Outbox формирует верхнеуровневые поля:
- `MessageId`;
- `CreatedAtUtc`;
- `EventTimestampUtc`;
- `SourceSystemInstance`;
- `EntityId`;
- `SourceObjectId`;
- `EntityType`;
- `EventType`;
- `EntityVersion`;
- `SchemaVersion`;
- `CorrelationId`;
- `CausationId`;
- `Payload`.

Обе даты формируются из даты создания сообщения в формате `yyyy-MM-dd'T'HH:mm:ss'Z'`. Это форматирование кода EOR Outbox; оно не доказывает, что входящие обработчики требуют именно такой формат.

Для подтверждения PDM Outbox формирует Payload:
`RequestMessageId`, `CausationId`, `SourceSystemInstance`, `SourceObjectId`, `EntityType`, `EntityVersion`.

Для подтверждения ERP Payload содержит:
`RequestMessageId`, `CausationId`, `EntityId`, `SourceSystemInstance`, `ERPSourceObjectId`, `EntityType`, `EntityVersion`, `Linked` (boolean `true`).

Верхнеуровневый `EntityId` присутствует в исходящем Envelope EOR. Он берётся из корпоративной сущности. Для исходящего `SourceObjectId` код сначала использует `EntityId`, затем заменяет его значением `Payload.SourceObjectId`, если такое свойство есть.

## 5. PDM → ERP: NomenclatureSnapshotPublished

Пятая схема фиксирует верхнеуровневый Envelope EOR и Payload, сформированный текущей функцией `ПДМ_СформироватьПакетНоменклатуры` в `1C_PDM_Enhanced/main`.

- Верхний `EventType` — `ItemSnapshotPublished`; внутренний `Payload.ТипСообщения` сохраняет значение `nomenclature.upsert`.
- Верхний `EntityId` должен быть получен PDM из подтверждения EOR до публикации снимка.
- `Payload.UUID` — локальный UUID PDM; он должен совпадать с `SourceObjectId` Envelope.
- Самостоятельные группы справочника не являются корпоративными сущностями и не публикуются как отдельные события. `Payload.ЭтоГруппа` имеет строгое значение `false`.
- Иерархия папок передаётся только как навигационный атрибут элемента в `Payload.ПутьРодителей`; каждый элемент пути обозначен `ЭтоГруппа: true`.
- Для элемента обязательны единица измерения, тип/вид номенклатуры, настройки характеристик и массив характеристик. Пустая спецификация в Gate 2 не передаётся.
- До первичной регистрации PDM проверяет наименование (1–150 символов), вид номенклатуры и базовую единицу измерения; перед сериализацией снимка проверка выполняется повторно.

## 6. Хеши и ограничения этого слепка

`PayloadHash` не является обязательным общим полем всех Envelope. В текущей реализации есть разные локальные значения: PDM `EnvelopeHash` (хеш сериализованного Envelope), PDM `LastPayloadHash` (хеш значимых данных снимка), ERP хеш принятого сообщения в Inbox и отдельный хеш снимка для контроля версии. Эти значения нельзя считать взаимозаменяемыми.

1. JSON Schema описывает проверяемые кодом ограничения и структуру подтверждённых событий. Она не делает более строгими правила, которых нет в коде.
2. Равенство вложенных и верхнеуровневых `SourceObjectId` и `EntityVersion` проверяется BSL-кодом; стандартная JSON Schema не выражает эти межполевые сравнения.
3. `InitialSnapshot` ERP оставлен открытым объектом, потому что EOR не проверяет его внутреннюю структуру.
4. Неизвестные дополнительные свойства не запрещены: текущий BSL-код не выполняет запрет дополнительных полей.
5. Семантика дат на входе не нормализуется и не валидируется.
6. Доступность экземпляра, право источника на сущность и существование EntityId — дополнительные проверки БД, которые JSON Schema выразить не может.

## 7. Исходники

- [PDM Outbox/Consumer](https://github.com/konturweld-sys/1C_PDM_Enhanced/blob/main/CommonModules/ПДМ_ИнтеграцияRabbitMQ/Ext/Module.bsl)
- [ERP Consumer/Outbox/подтверждения](https://github.com/konturweld-sys/1C_ERP_Enhanced/blob/main/CommonModules/ЕРП_ПриемИнтеграции/Ext/Module.bsl)
- [EOR PDM Inbox](https://github.com/konturweld-sys/1C_EOR/blob/main/CommonModules/EOR_RabbitMQInbox/Ext/Module.bsl)
- [EOR ERP Inbox](https://github.com/konturweld-sys/1C_EOR/blob/main/CommonModules/EOR_RabbitMQERPInbox/Ext/Module.bsl)
- [EOR RabbitMQ Outbox delivery](https://github.com/konturweld-sys/1C_EOR/blob/main/CommonModules/EOR_ДоставкаOutbox/Ext/Module.bsl)

### Источники исходной версии контракта

- [EOR_RabbitMQInbox](https://github.com/konturweld-sys/1C_EOR/blob/main/CommonModules/EOR_RabbitMQInbox/Ext/Module.bsl)
- [EOR_RabbitMQERPInbox](https://github.com/konturweld-sys/1C_EOR/blob/main/CommonModules/EOR_RabbitMQERPInbox/Ext/Module.bsl)
- [EOR_ДоставкаOutbox](https://github.com/konturweld-sys/1C_EOR/blob/main/CommonModules/EOR_ДоставкаOutbox/Ext/Module.bsl)
- [EOR_RabbitMQТранспорт](https://github.com/konturweld-sys/1C_EOR/blob/main/CommonModules/EOR_RabbitMQТранспорт/Ext/Module.bsl)
