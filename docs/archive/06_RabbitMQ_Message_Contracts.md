# RabbitMQ Message Contracts
## Контракты сообщений, маршрутизация, retry и DLQ для сервисной архитектуры СПОДЭС/СПОДУС

---

## 1. Назначение документа

Документ описывает контракт обмена сообщениями между сервисами системы сбора данных с ПУ по СПОДЭС и выдачи данных по СПОДУС.

Архитектурные принципы:

- сервисы не вызывают друг друга напрямую;
- обмен между сервисами выполняется через RabbitMQ;
- PostgreSQL остаётся source of truth;
- Redis используется для кэша, runtime state и краткоживущих результатов;
- RabbitMQ используется для команд, событий, retry и dead-letter обработки;
- все сообщения имеют версионированный контракт;
- все команды должны быть идемпотентными.

---

## 2. Базовая топология RabbitMQ

### 2.1 Exchanges

| Exchange | Type | Назначение |
|---|---|---|
| `spodes.commands.v1` | `topic` | Команды на выполнение действий |
| `spodes.events.v1` | `topic` | Доменные и технические события |
| `spodes.replies.v1` | `direct` | Ответы на synchronous-like команды |
| `spodes.retry.v1` | `topic` | Повторная доставка сообщений |
| `spodes.dlx.v1` | `topic` | Dead-letter сообщения |
| `spodes.audit.v1` | `topic` | Аудит действий пользователей, ИБ и direct channel |

---

## 3. Очереди

### 3.1 Command queues

| Queue | Binding | Consumer |
|---|---|---|
| `q.scheduler.commands` | `scheduler.*` | `scheduler-service` |
| `q.dlms.high` | `dlms.*.high` | `dlms-worker-service` |
| `q.dlms.normal` | `dlms.*.normal` | `dlms-worker-service` |
| `q.dlms.low` | `dlms.*.low` | `dlms-worker-service` |
| `q.spodus.commands` | `spodus.*` | `spodus-service` |
| `q.storage.commands` | `storage.*` | `storage-service` |
| `q.export.commands` | `export.*` | `export-service` |
| `q.auth.commands` | `auth.*` | `auth-service` |
| `q.audit.commands` | `audit.*` | `audit-service` |

### 3.2 Event queues

| Queue | Binding | Consumer |
|---|---|---|
| `q.api.events` | `meter.*`, `poll.*`, `spodus.*`, `export.*` | `api-gateway-service` |
| `q.audit.events` | `#` | `audit-service` |
| `q.storage.events` | `reading.*`, `log.*`, `raw.*` | `storage-service` |
| `q.scheduler.events` | `poll.*`, `meter.status.*` | `scheduler-service` |

### 3.3 DLQ queues

| Queue | Binding | Назначение |
|---|---|---|
| `q.dlq.commands` | `commands.#` | Невыполненные команды |
| `q.dlq.events` | `events.#` | Невалидные/необработанные события |
| `q.dlq.audit` | `audit.#` | Невалидные audit-события |

---

## 4. Routing keys

### 4.1 Commands

Формат:

```text
<domain>.<action>.<priority>
```

Примеры:

```text
dlms.read_current.normal
dlms.read_profile30.low
dlms.read_logs.low
dlms.direct_execute.high
scheduler.create_plan.normal
scheduler.cancel_task.high
storage.save_reading.normal
export.generate.low
auth.validate_access.high
```

### 4.2 Events

Формат:

```text
<domain>.<entity>.<event>
```

Примеры:

```text
meter.status.changed
poll.task.created
poll.task.started
poll.task.completed
poll.task.failed
reading.current.received
reading.profile30.received
log.meter.received
raw.exchange.received
spodus.request.received
spodus.request.completed
export.file.created
security.auth.failed
audit.user_action.created
```

---

## 5. Общий envelope сообщения

Все сообщения должны иметь общий envelope.

```json
{
  "message_id": "uuid",
  "schema_version": "1.0",
  "message_type": "command|event|reply|audit",
  "routing_key": "dlms.read_current.normal",
  "created_at": "2026-04-25T20:00:00Z",
  "producer": "scheduler-service",
  "correlation_id": "uuid",
  "causation_id": "uuid",
  "tenant_id": "default",
  "user_id": "optional-user-id",
  "trace_id": "otel-trace-id",
  "priority": "HIGH|NORMAL|LOW",
  "ttl_ms": 30000,
  "payload": {}
}
```

### Поля envelope

| Поле | Обязательное | Назначение |
|---|---:|---|
| `message_id` | да | Уникальный ID сообщения |
| `schema_version` | да | Версия схемы |
| `message_type` | да | Тип сообщения |
| `routing_key` | да | Логический routing key |
| `created_at` | да | UTC timestamp |
| `producer` | да | Имя сервиса-отправителя |
| `correlation_id` | да | Связка request/reply |
| `causation_id` | нет | ID сообщения-причины |
| `tenant_id` | да | Контур/tenant |
| `user_id` | нет | Пользователь, если действие пользовательское |
| `trace_id` | нет | OpenTelemetry trace |
| `priority` | да | HIGH/NORMAL/LOW |
| `ttl_ms` | нет | Максимальное время актуальности |
| `payload` | да | Полезная нагрузка |

---

## 6. Команды DLMS

### 6.1 Read current values

Routing key:

```text
dlms.read_current.normal
```

Payload:

```json
{
  "command_id": "uuid",
  "meter_id": "meter-001",
  "channel_id": "channel-001",
  "client_type": "READER",
  "security_mode": "NONE|AUTH|GMAC",
  "obis_list": [
    "1.0.1.8.0.255",
    "1.0.2.8.0.255"
  ],
  "timeout_ms": 30000,
  "requested_at": "2026-04-25T20:00:00Z"
}
```

Expected events:

```text
poll.task.started
reading.current.received
raw.exchange.received
poll.task.completed
```

Failure events:

```text
poll.task.failed
meter.status.changed
security.auth.failed
```

---

### 6.2 Read 30-minute profile

Routing key:

```text
dlms.read_profile30.low
```

Payload:

```json
{
  "command_id": "uuid",
  "meter_id": "meter-001",
  "channel_id": "channel-001",
  "client_type": "READER",
  "security_mode": "NONE|AUTH|GMAC",
  "profile_obis": "1.0.99.1.0.255",
  "range": {
    "from": "2026-04-25T00:00:00Z",
    "to": "2026-04-25T20:00:00Z"
  },
  "selective_access": true,
  "timeout_ms": 120000
}
```

Expected events:

```text
reading.profile30.received
raw.exchange.received
poll.task.completed
```

---

### 6.3 Read meter logs

Routing key:

```text
dlms.read_logs.low
```

Payload:

```json
{
  "command_id": "uuid",
  "meter_id": "meter-001",
  "channel_id": "channel-001",
  "log_obis": "0.0.99.98.0.255",
  "range": {
    "from": "2026-04-25T00:00:00Z",
    "to": "2026-04-25T20:00:00Z"
  },
  "timeout_ms": 120000
}
```

---

## 7. Direct Channel

Direct Channel реализуется не как прозрачный proxy, а как управляемая DLMS-сессия внутри системы.

### 7.1 Execute direct DLMS command

Routing key:

```text
dlms.direct_execute.high
```

Payload:

```json
{
  "command_id": "uuid",
  "direct_request_id": "uuid",
  "meter_id": "meter-001",
  "channel_id": "channel-001",
  "client_type": "READER|CONFIGURATOR|PUBLIC",
  "security_mode": "NONE|AUTH|GMAC",
  "operation": {
    "type": "GET|SET|ACTION",
    "class_id": 3,
    "logical_name": "1.0.1.8.0.255",
    "attribute_id": 2,
    "method_id": null,
    "data": null
  },
  "timeout_ms": 30000,
  "reply_required": true
}
```

### 7.2 Direct reply

Exchange:

```text
spodes.replies.v1
```

Routing key:

```text
reply.<correlation_id>
```

Payload:

```json
{
  "command_id": "uuid",
  "direct_request_id": "uuid",
  "meter_id": "meter-001",
  "status": "OK|ERROR|TIMEOUT|AUTH_FAILED|ACCESS_DENIED",
  "result": {
    "data_type": "DLMS_DATA",
    "value": {}
  },
  "raw_exchange_id": "uuid",
  "completed_at": "2026-04-25T20:00:02Z",
  "error": null
}
```

### 7.3 Direct audit event

Exchange:

```text
spodes.audit.v1
```

Routing key:

```text
audit.direct_channel.executed
```

Payload:

```json
{
  "audit_id": "uuid",
  "user_id": "operator-001",
  "meter_id": "meter-001",
  "operation": "GET",
  "logical_name": "1.0.1.8.0.255",
  "result": "OK",
  "raw_exchange_id": "uuid",
  "ip_address": "10.10.10.20",
  "created_at": "2026-04-25T20:00:02Z"
}
```

---

## 8. Scheduler contracts

### 8.1 Create poll task

Routing key:

```text
scheduler.create_task.normal
```

Payload:

```json
{
  "task_id": "uuid",
  "plan_id": "uuid",
  "meter_id": "meter-001",
  "task_type": "READ_CURRENT|READ_PROFILE30|READ_LOGS|DIRECT",
  "priority": "HIGH|NORMAL|LOW",
  "scheduled_at": "2026-04-25T20:00:00Z",
  "deadline_at": "2026-04-25T20:05:00Z",
  "idempotency_key": "meter-001:READ_CURRENT:2026-04-25T20:00"
}
```

### 8.2 Cancel task

Routing key:

```text
scheduler.cancel_task.high
```

Payload:

```json
{
  "task_id": "uuid",
  "reason": "USER_REQUEST|SUPERSEDED|MAINTENANCE_WINDOW"
}
```

### 8.3 Task completed event

Routing key:

```text
poll.task.completed
```

Payload:

```json
{
  "task_id": "uuid",
  "meter_id": "meter-001",
  "task_type": "READ_CURRENT",
  "started_at": "2026-04-25T20:00:01Z",
  "completed_at": "2026-04-25T20:00:03Z",
  "duration_ms": 2000,
  "result_refs": [
    {
      "type": "reading.current",
      "id": "uuid"
    }
  ]
}
```

### 8.4 Task failed event

Routing key:

```text
poll.task.failed
```

Payload:

```json
{
  "task_id": "uuid",
  "meter_id": "meter-001",
  "task_type": "READ_CURRENT",
  "error_code": "TIMEOUT|AUTH_FAILED|TRANSPORT_ERROR|PROTOCOL_ERROR|ACCESS_DENIED",
  "retryable": true,
  "attempt": 2,
  "max_attempts": 5,
  "error_message": "Connection timeout",
  "failed_at": "2026-04-25T20:00:30Z"
}
```

---

## 9. Storage contracts

### 9.1 Save raw exchange

Routing key:

```text
storage.save_raw.normal
```

Payload:

```json
{
  "raw_exchange_id": "uuid",
  "meter_id": "meter-001",
  "channel_id": "channel-001",
  "transport": "HDLC|WRAPPER_TCP",
  "security_mode": "NONE|AUTH|GMAC",
  "started_at": "2026-04-25T20:00:00Z",
  "completed_at": "2026-04-25T20:00:02Z",
  "request_bytes_b64": "base64",
  "response_bytes_b64": "base64",
  "result_code": "OK"
}
```

### 9.2 Reading received event

Routing key:

```text
reading.current.received
```

Payload:

```json
{
  "reading_id": "uuid",
  "meter_id": "meter-001",
  "read_at": "2026-04-25T20:00:02Z",
  "values": [
    {
      "obis": "1.0.1.8.0.255",
      "value": "12345.678",
      "unit": "kWh",
      "quality": "GOOD"
    }
  ],
  "raw_exchange_id": "uuid"
}
```

---

## 10. Export contracts

### 10.1 Generate export

Routing key:

```text
export.generate.low
```

Payload:

```json
{
  "export_id": "uuid",
  "requested_by": "user-001",
  "format": "CSV|XLSX|JSON",
  "scope": {
    "branch_id": "branch-001",
    "site_id": "site-001",
    "meter_group_id": "group-001",
    "meter_ids": ["meter-001"]
  },
  "data_type": "CURRENT|PROFILE30|LOGS",
  "range": {
    "from": "2026-04-25T00:00:00Z",
    "to": "2026-04-25T20:00:00Z"
  }
}
```

### 10.2 Export completed event

Routing key:

```text
export.file.created
```

Payload:

```json
{
  "export_id": "uuid",
  "status": "OK",
  "file_id": "uuid",
  "file_name": "profile30_20260425.xlsx",
  "content_type": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
  "size_bytes": 1048576,
  "created_at": "2026-04-25T20:01:00Z"
}
```

---

## 11. Auth and ACL contracts

### 11.1 Validate access

Routing key:

```text
auth.validate_access.high
```

Payload:

```json
{
  "request_id": "uuid",
  "user_id": "user-001",
  "action": "READ_METER|EXECUTE_DIRECT|EXPORT_DATA|MANAGE_PLAN",
  "resource": {
    "type": "METER|METER_GROUP|SITE|BRANCH",
    "id": "meter-001"
  },
  "reply_required": true
}
```

Reply:

```json
{
  "request_id": "uuid",
  "status": "ALLOW|DENY",
  "reason": null
}
```

---

## 12. Audit contracts

### 12.1 User action audit

Routing key:

```text
audit.user_action.created
```

Payload:

```json
{
  "audit_id": "uuid",
  "user_id": "user-001",
  "action": "CREATE_PLAN|UPDATE_PLAN|EXECUTE_DIRECT|EXPORT_DATA|VIEW_DATA",
  "resource_type": "METER|PLAN|EXPORT",
  "resource_id": "uuid",
  "result": "OK|DENIED|ERROR",
  "ip_address": "10.10.10.20",
  "user_agent": "browser/client",
  "created_at": "2026-04-25T20:00:00Z"
}
```

### 12.2 Security audit

Routing key:

```text
security.auth.failed
```

Payload:

```json
{
  "security_event_id": "uuid",
  "event_type": "AUTH_FAILED|GMAC_FAILED|CERT_INVALID|ACCESS_DENIED",
  "user_id": "optional",
  "meter_id": "optional",
  "source_service": "dlms-worker-service",
  "details": {
    "reason": "GMAC authentication failed"
  },
  "created_at": "2026-04-25T20:00:00Z"
}
```

---

## 13. Retry policy

### 13.1 Retryable errors

| Error | Retry | Комментарий |
|---|---:|---|
| `TIMEOUT` | да | С backoff |
| `TRANSPORT_ERROR` | да | Если канал восстановим |
| `BUS_BUSY` | да | Для RS-485 |
| `TEMPORARY_UNAVAILABLE` | да | Временная ошибка |
| `AUTH_FAILED` | нет | В DLQ + security audit |
| `GMAC_FAILED` | нет | В DLQ + security audit |
| `ACCESS_DENIED` | нет | В DLQ/audit |
| `VALIDATION_ERROR` | нет | Ошибка контракта |
| `PROTOCOL_ERROR` | зависит | Повторять только если явно retryable |

### 13.2 Backoff

Рекомендованная схема:

```text
attempt 1: immediately
attempt 2: +10 sec
attempt 3: +30 sec
attempt 4: +2 min
attempt 5: +5 min
then DLQ
```

Для direct channel:

```text
max_attempts = 1 или 2
ttl_ms = 30000–120000
```

Для планового polling:

```text
max_attempts = 5
ttl_ms = до deadline_at
```

---

## 14. DLQ policy

Сообщение отправляется в DLQ, если:

- превышено число попыток;
- истёк TTL;
- ошибка не retryable;
- сообщение не прошло schema validation;
- consumer завершился с fatal error;
- access/security validation failed.

DLQ payload должен сохранять исходное сообщение и причину попадания.

```json
{
  "dlq_id": "uuid",
  "original_message": {},
  "failure": {
    "error_code": "VALIDATION_ERROR",
    "error_message": "Missing field meter_id",
    "failed_service": "dlms-worker-service",
    "attempt": 1,
    "failed_at": "2026-04-25T20:00:00Z"
  }
}
```

---

## 15. Idempotency

Все command-сообщения должны содержать:

```json
{
  "command_id": "uuid",
  "idempotency_key": "domain-specific-key"
}
```

Примеры:

```text
meter-001:READ_CURRENT:2026-04-25T20:00
meter-001:READ_PROFILE30:2026-04-25T00:00:2026-04-25T20:00
direct:user-001:meter-001:<direct_request_id>
export:user-001:<export_id>
```

Правило:

> Consumer обязан проверять idempotency_key перед выполнением side effect.

---

## 16. Message validation

Рекомендуемый стек для Python:

- Pydantic v2 для схем;
- `jsonschema` для внешней валидации при необходимости;
- contract tests между producer/consumer;
- отдельный пакет `spodes-contracts`.

Структура пакета:

```text
spodes_contracts/
  envelope.py
  dlms.py
  scheduler.py
  storage.py
  spodus.py
  auth.py
  audit.py
  export.py
```

---

## 17. Версионирование контрактов

Правила:

- breaking changes запрещены внутри `v1`;
- новые optional-поля разрешены;
- удаление поля — только в новой major-версии;
- изменение типа поля — только в новой major-версии;
- routing/exchange version bump при major change.

Пример:

```text
spodes.commands.v1
spodes.commands.v2
```

---

## 18. Observability

Каждое сообщение должно поддерживать трассировку:

- `trace_id`
- `correlation_id`
- `causation_id`
- `producer`
- `created_at`

Метрики RabbitMQ:

- queue depth;
- consumer lag;
- ack/nack rate;
- retry count;
- DLQ count;
- message processing duration;
- per-meter command latency.

---

## 19. Рекомендуемый порядок реализации

1. Создать пакет `spodes-contracts`.
2. Описать Pydantic-схемы envelope и базовых команд.
3. Поднять RabbitMQ в Docker.
4. Реализовать `api-gateway-service` producer.
5. Реализовать `scheduler-service`.
6. Реализовать `dlms-worker-service` consumer.
7. Добавить retry/DLQ.
8. Добавить audit events.
9. Добавить contract tests.
10. Добавить observability.

---

## 20. Итоговая рекомендация

Самое простое устойчивое решение:

```text
RabbitMQ:
  durable commands
  domain events
  retry
  DLQ

PostgreSQL:
  source of truth
  idempotency registry
  audit
  history

Redis:
  cache
  short-lived live results
  WebSocket fan-out
  optional runtime locks
```

Главный риск — не RabbitMQ сам по себе, а разъезд контрактов между сервисами. Поэтому `spodes-contracts` должен быть отдельным версионированным пакетом и обязательной зависимостью всех сервисов.
