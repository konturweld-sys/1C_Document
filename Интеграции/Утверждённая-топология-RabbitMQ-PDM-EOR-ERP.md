# Фактическая топология RabbitMQ PDM — EOR — ERP

**Статус:** архитектурная топология реализована в исходниках; работоспособность интеграции подтверждена владельцем проекта.  
**Актуализация:** 24.12.2026.  
**Источник:** `main` репозиториев PDM Enhanced, EOR и ERP Enhanced.

> Этот документ фиксирует реальные маршруты и имена событий. Он не является выгрузкой текущих настроек RabbitMQ Management: фактические vhost, bindings, права и DLX/TTL проверяются на самом брокере.

## 1. Пять рабочих направлений

| Направление | Очередь | EventType | Назначение |
|---|---|---|---|
| PDM → EOR | `pdm_to_eor_events` | `RegisterEntityRequested` | Первичная регистрация номенклатуры в EOR |
| EOR → PDM | `eor_to_pdm_events` | `EntityRegistrationConfirmed` | Возврат EntityId по исходному запросу |
| PDM → ERP | `pdm_to_erp_events` | `ItemSnapshotPublished` | Полный снимок номенклатуры после получения EntityId |
| ERP → EOR | `erp_to_eor_events` | `ERPSourceObjectRegistrationRequested` | Регистрация локального объекта ERP для существующего EntityId |
| EOR → ERP | `eor_to_erp_events` | `ERPSourceObjectRegistrationConfirmed` | Подтверждение связи ERP-объекта с EntityId |

Указанные EventType — точные значения текущего BSL-кода. В частности, PDM → ERP использует `ItemSnapshotPublished`; имя файла JSON Schema `NomenclatureSnapshotPublished` является историческим названием артефакта, а не значением EventType.

## 2. RabbitMQ exchange и routing

PDM, EOR и ERP публикуют сообщения через стандартный RabbitMQ default exchange: параметр Exchange — пустая строка, routing key — имя целевой очереди из таблицы выше.

Публикация выполняется через PinkRabbitMQ 2.2.0.53 с Publisher Confirms и mandatory routing. Успех Outbox фиксируется только при положительном подтверждении публикации, факте маршрутизации и определённом результате операции.

Приложения 1С не объявляют очереди, exchange, bindings или политики RabbitMQ. Топология должна быть подготовлена инфраструктурно. Не следует переносить в описание актуального потока прежний exchange `1c_integration` и routing key `nomenclature_key`: это параметры прежнего контура.

## 3. Сквозной сценарий

1. PDM записывает элемент номенклатуры и в той же транзакции создаёт Outbox `RegisterEntityRequested`.
2. PDM Dispatcher публикует его в `pdm_to_eor_events`.
3. EOR Consumer проверяет сообщение и вызывает транзакционное ядро `RegisterEntity`. EOR создаёт корпоративный EntityId, фиксирует Inbox и Outbox подтверждения.
4. EOR Outbox публикует `EntityRegistrationConfirmed` в `eor_to_pdm_events`.
5. PDM Consumer проверяет подтверждение, исходный MessageId/CausationId и локальную идентичность, затем атомарно сохраняет Inbox и соответствие EntityId. В той же транзакции формируется Outbox полного снимка.
6. PDM Dispatcher публикует `ItemSnapshotPublished` в `pdm_to_erp_events`.
7. ERP Consumer применяет снимок, сохраняет бизнес-объект, Inbox, соответствие, состояние версии и Outbox запроса регистрации ERP в одной транзакции.
8. ERP Outbox публикует `ERPSourceObjectRegistrationRequested` в `erp_to_eor_events`.
9. EOR проверяет существующий EntityId и регистрирует локальный объект ERP через `LinkSourceObject`; новая корпоративная сущность не создаётся.
10. EOR Outbox публикует `ERPSourceObjectRegistrationConfirmed` в `eor_to_erp_events`.
11. ERP проверяет подтверждение по исходной Outbox-записи и фиксирует статус соответствия.

В текущем потоке нет подтверждённого исходящего события `ERPSourceObjectLinked` в PDM. Не следует считать, что PDM получает уведомление о регистрации ERP-объекта.

## 4. Очереди и DLQ

Для каждого рабочего направления предусмотрена отдельная очередь. В инфраструктурной топологии могут использоваться соответствующие очереди `.dlq`; их фактическое наличие, DLX bindings, TTL и retry policy подтверждаются на брокере. Сам код 1С не создаёт и не меняет DLQ.

PinkRabbitMQ 2.2.0.53 предоставляет BasicReject без отдельного параметра requeue. Поэтому поведение постоянного Reject определяется DLX-конфигурацией брокера. Временная техническая ошибка не должна обрабатываться как постоянный отказ: потребители оставляют сообщение unacked и прекращают текущий цикл/освобождают соединение для повторной доставки.

## 5. Контракт сообщений

Общие обязательные поля входящих обработчиков EOR включают:

`MessageId`, `CreatedAtUtc`, `EventTimestampUtc`, `SourceSystemInstance`, `SourceObjectId`, `EntityType`, `EventType`, `EntityVersion`, `SchemaVersion`, `CorrelationId`, `CausationId`, `Payload`.

- `SchemaVersion` — строка `"1.0"`.
- `EntityType` — `Nomenclature`.
- Первичная регистрация PDM имеет `EntityVersion = 1`.
- `MessageId` не меняется при повторной публикации.
- `CorrelationId` связывает сообщения одной бизнес-операции.
- `CausationId` содержит MessageId непосредственного события-причины; EOR Inbox сохраняет значение Envelope напрямую.
- `EntityId` отсутствует в первичном запросе PDM и появляется после регистрации в EOR.

Не следует считать, что `PayloadHash` является обязательным полем каждого Envelope. PDM `EnvelopeHash`, PDM `LastPayloadHash` и ERP хеш входящего сообщения/снимка имеют разные области применения.

## 6. Гарантии доставки

1. Outbox создаётся в транзакции породившего его бизнес-изменения.
2. Сетевой вызов RabbitMQ выполняется после commit.
3. Повторная публикация использует тот же MessageId.
4. Publisher Confirm без факта маршрутизации не считается успехом.
5. Inbox и бизнес-результат получателя фиксируются атомарно.
6. BasicAck выполняется только после commit.
7. Повтор того же MessageId с тем же содержимым не повторяет бизнес-эффект.
8. MessageId с другим содержимым рассматривается как конфликт целостности.
9. Временные технические ошибки не подтверждаются ACK и не должны автоматически превращаться в постоянный Reject.
10. Конфликтующие соответствия EntityId не переписываются автоматически.

## 7. Владение идентификаторами

- PDM создаёт и хранит локальный SourceObjectId и назначает EntityVersion инженерной номенклатуры.
- EOR единолично создаёт EntityId и ведёт корпоративные связи.
- ERP создаёт собственный локальный GUID и регистрирует его в EOR для уже существующего EntityId.
- RabbitMQ и PinkRabbitMQ не являются владельцами бизнес-идентичности.

## 8. Эксплуатационные замечания

Наличие методов и ScheduledJob в исходниках не доказывает, что они включены в конкретной информационной базе. В текущем XML:
- EOR `EOR_ПриемИзPDM` и `EOR_ПриемИзERP` имеют `Use=true`;
- EOR `EOR_ДоставкаOutbox` имеет `Use=false`;
- ERP `ЕРП_ПриемНоменклатурыИзPDM` и `ЕРП_ОбменС_EOR` имеют `Use=false`;
- PDM подключает Dispatcher и EOR Consumer через hooks к механизму выполнения заданий расширения.

Фактические настройки расписаний, состояние задач и vhost/permissions RabbitMQ сверяются в работающей инфраструктуре. Успешная работа интеграции подтверждена владельцем проекта; этот документ не подменяет эксплуатационный журнал.

## 9. Связанные документы

- [Фактическая архитектура PDM — EOR — ERP](Фактическая-архитектура-PDM-EOR-ERP.md)
- [Канонический контракт EOR RabbitMQ v1.0](Контракты/EOR-v1.0/README.md)
- [Целевая архитектура и дальнейшие этапы](Целевая-архитектура-PDM-EOR-ERP.md)
