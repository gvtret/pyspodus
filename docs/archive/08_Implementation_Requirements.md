# Требования к реализации
## Сервисная архитектура СПОДЭС/СПОДУС на Python, Docker, RabbitMQ, PostgreSQL, Redis и Vault

---

## 1. Назначение документа

Документ фиксирует практические требования к реализации системы сбора данных с ПУ по СПОДЭС и выдачи данных по СПОДУС.

Документ дополняет:

- архитектурный документ;
- ТЗ / SRS;
- backlog;
- RabbitMQ contracts;
- план дальнейших действий.

Цель документа — убрать неоднозначность между проектированием и реализацией. Здесь описано, **как именно нужно реализовывать компоненты**, чтобы сервисы не разъехались по контрактам, данным, retry-логике, безопасности и наблюдаемости.

---

## 2. Общие принципы реализации

### 2.1 Язык и платформа

| Требование | Значение |
|---|---|
| Язык | Python |
| Runtime | Python 3.11+ |
| API framework | FastAPI |
| Async stack | `asyncio` |
| Контейнеризация | Docker |
| Оркестрация для MVP | Docker Compose |
| Основной брокер | RabbitMQ |
| Основная БД | PostgreSQL |
| Кэш/runtime state | Redis |
| Секреты | Vault/KMS |

### 2.2 Архитектурные правила

1. Сервисы **не должны обращаться друг к другу напрямую** по HTTP/RPC для бизнес-операций.
2. Межсервисное взаимодействие выполняется через RabbitMQ.
3. PostgreSQL является **source of truth**.
4. Redis не является source of truth.
5. Vault/KMS является единственным источником ключевого материала.
6. Каждый сервис должен запускаться самостоятельно.
7. Каждый сервис должен корректно стартовать, даже если смежные сервисы временно недоступны.
8. Все внешние контракты сообщений должны импортироваться из общего пакета `spodes-contracts`.
9. Локальное дублирование RabbitMQ-схем внутри сервисов запрещено.
10. Все операции, имеющие side effect, должны быть идемпотентными.

---

## 3. Требования к пакету `spodes-contracts`

### 3.1 Назначение

`spodes-contracts` — отдельный Python-пакет, который является **единственным источником истины** для:

- RabbitMQ envelope;
- command-сообщений;
- event-сообщений;
- reply-сообщений;
- audit-сообщений;
- routing keys;
- exchange names;
- enum-значений;
- JSON Schema.

### 3.2 Структура пакета

```text
spodes-contracts/
  pyproject.toml
  README.md
  src/
    spodes_contracts/
      __init__.py
      envelope.py
      common.py
      routing.py
      factory.py
      dlms.py
      direct.py
      scheduler.py
      storage.py
      spodus.py
      auth.py
      audit.py
      export.py
      errors.py
      generate_schema.py
  schemas/
  examples/
  tests/
```

### 3.3 Обязательные зависимости

```toml
[project]
name = "spodes-contracts"
requires-python = ">=3.11"
dependencies = [
  "pydantic>=2.0,<3.0"
]
```

### 3.4 Envelope

Все сообщения должны использовать общий envelope.

Обязательные поля:

| Поле | Назначение |
|---|---|
| `message_id` | уникальный ID сообщения |
| `schema_version` | версия схемы |
| `message_type` | `command`, `event`, `reply`, `audit` |
| `routing_key` | логический ключ маршрутизации |
| `created_at` | UTC timestamp |
| `producer` | сервис-источник |
| `correlation_id` | связка request/reply |
| `causation_id` | сообщение-причина |
| `tenant_id` | контур/tenant |
| `user_id` | пользователь, если операция пользовательская |
| `trace_id` | OpenTelemetry trace |
| `priority` | `HIGH`, `NORMAL`, `LOW` |
| `ttl_ms` | срок актуальности |
| `payload` | полезная нагрузка |

### 3.5 Routing constants

Все exchange names и routing keys должны быть объявлены в `spodes_contracts.routing`.

Запрещено писать routing key строками в сервисах.

Плохо:

```python
routing_key = "dlms.read_current.normal"
```

Правильно:

```python
routing_key = RoutingKeys.DLMS_READ_CURRENT
```

### 3.6 Фабрики сообщений

Пакет должен предоставлять фабрики:

- `make_command(...)`;
- `make_event(...)`;
- `make_reply(...)`;
- `make_audit(...)`.

Фабрики должны автоматически задавать:

- `message_id`;
- `created_at`;
- `correlation_id`, если не передан;
- `schema_version`;
- `message_type`.

### 3.7 JSON Schema

Пакет должен уметь генерировать JSON Schema для всех публичных сообщений.

Команда:

```bash
python -m spodes_contracts.generate_schema
```

Результат:

```text
schemas/
  envelope.schema.json
  dlms.read_current.schema.json
  dlms.direct_execute.schema.json
  scheduler.create_task.schema.json
  storage.save_raw.schema.json
  audit.user_action.schema.json
```

### 3.8 Тесты контрактов

Обязательные тесты:

- валидное сообщение проходит валидацию;
- отсутствующее обязательное поле вызывает ошибку;
- enum не принимает неизвестное значение;
- даты сериализуются в ISO 8601;
- JSON Schema генерируется;
- fixtures из `examples/` проходят валидацию;
- backward-compatible изменения не ломают старые примеры.

### 3.9 Политика версионирования

Для MVP:

```text
0.x — активная разработка, breaking changes допустимы между minor-версиями.
```

После стабилизации:

```text
1.x — стабильный контракт.
```

После `1.0`:

- новое поле — только optional;
- удаление поля запрещено;
- переименование поля запрещено;
- изменение типа поля запрещено;
- изменение enum value запрещено;
- breaking change требует `v2` exchange/routing namespace.

### 3.10 Подключение в сервисы

Каждый сервис должен подключать пакет как зависимость.

Для MVP допустимо:

```bash
pip install "spodes-contracts @ git+ssh://git/spodes-contracts.git@v0.1.0"
```

Для production рекомендуется внутренний PyPI/devpi.

### 3.11 Запрет локальных RabbitMQ-схем

В сервисах запрещено объявлять собственные Pydantic-модели для RabbitMQ-контрактов.

Разрешено:

- API DTO;
- DB models;
- internal DTO;
- view models.

Запрещено:

- локальные копии `ReadCurrentCommand`;
- локальные копии `DirectExecuteCommand`;
- локальные копии `TaskCompletedEvent`;
- локальные копии routing keys.

---

## 4. Требования к сервисам

### 4.1 Общие требования к каждому сервису

Каждый сервис должен иметь:

```text
/app
  main.py
  config.py
  logging.py
  health.py
  metrics.py
  rabbitmq/
  db/
  tests/
```

Обязательные возможности:

- конфигурация через environment variables;
- structured logging в JSON;
- health endpoint, если сервис HTTP/FastAPI;
- readiness/liveness checks;
- graceful shutdown;
- корректное закрытие RabbitMQ connections;
- корректное закрытие DB/Redis connections;
- OpenTelemetry trace context propagation;
- метрики Prometheus;
- contract tests для сообщений, которые сервис публикует/читает.

### 4.2 API Gateway Service

Назначение:

- FastAPI;
- WebSocket API;
- интеграция UI;
- интеграция сторонних UI;
- публикация команд в RabbitMQ;
- подписка на события RabbitMQ;
- fan-out событий в WebSocket.

Требования:

1. API Gateway не должен выполнять DLMS-операции самостоятельно.
2. API Gateway не должен напрямую писать показания в БД.
3. Все команды должны публиковаться через RabbitMQ.
4. Для live/direct-команд должен использоваться `correlation_id`.
5. Ответы live/direct должны ожидаться через reply queue или Redis short-lived result.
6. Для WebSocket должны быть реализованы подписки:
   - статус ПУ;
   - состояние задач;
   - результат live-запросов;
   - ошибки;
   - уведомления export.
7. Все пользовательские действия должны отправлять audit event.

### 4.3 Auth Service

Назначение:

- локальные пользователи;
- роли;
- сертификаты;
- объектные ACL;
- проверка доступа.

Требования:

1. Должны поддерживаться роли:
   - `admin`;
   - `operator`;
   - `viewer`;
   - `integrator`;
   - `security_auditor`.
2. Должна поддерживаться иерархия доступа:

```text
Филиал → Площадка → Группа ПУ → ПУ
```

3. Доступ должен проверяться на действия:
   - чтение данных;
   - live/direct;
   - экспорт;
   - управление планами;
   - просмотр аудита;
   - управление пользователями.
4. Проверка доступа должна быть доступна через RabbitMQ-команду `auth.validate_access.high`.
5. Результаты проверки доступа можно кэшировать в Redis с коротким TTL.
6. Изменение ACL должно инвалидировать соответствующий кэш.
7. Все отказанные действия должны логироваться в security audit.

### 4.4 Scheduler Service

Назначение:

- создание задач;
- плановые опросы;
- приоритеты;
- retries;
- дедлайны;
- диспетчеризация DLMS-команд.

Требования:

1. Scheduler должен хранить задачи в PostgreSQL.
2. RabbitMQ не должен быть единственным хранилищем задач.
3. Каждая задача должна иметь:
   - `task_id`;
   - `task_type`;
   - `meter_id`;
   - `priority`;
   - `scheduled_at`;
   - `deadline_at`;
   - `state`;
   - `attempt`;
   - `idempotency_key`.
4. Приоритеты:
   - HIGH — direct/live;
   - NORMAL — текущие показания;
   - LOW — профили/логи/export.
5. Scheduler должен учитывать ограничения:
   - 1 ПУ = 1 активная операция;
   - RS-485 шина = последовательный доступ;
   - TCP/WRAPPER = ограниченный pool.
6. Scheduler должен публиковать команды в RabbitMQ через `spodes-contracts`.
7. Scheduler должен обрабатывать events:
   - `poll.task.started`;
   - `poll.task.completed`;
   - `poll.task.failed`;
   - `meter.status.changed`.
8. Scheduler должен быть идемпотентным после рестарта.
9. Дублирование задачи с тем же `idempotency_key` запрещено.

### 4.5 Meter Access / Coordination

Реализация может быть отдельным сервисом или частью scheduler на этапе MVP.

Требования:

1. Должна быть реализована блокировка на уровне ПУ.
2. Должна быть реализована блокировка на уровне RS-485 шины.
3. Direct/live операции имеют приоритет перед плановыми.
4. Нельзя выполнять две активные DLMS-сессии к одному ПУ.
5. Состояние блокировок не должно приводить к вечной блокировке после падения сервиса.
6. Redis locks допустимы только с TTL.
7. PostgreSQL advisory locks допустимы для критичных операций.
8. Выбор механизма блокировок должен быть явно зафиксирован в реализации.

Рекомендуемый MVP-вариант:

```text
PostgreSQL task state + Redis lock with TTL.
```

### 4.6 DLMS Worker Service

Назначение:

- выполнение DLMS-команд;
- HDLC/RS-485;
- WRAPPER TCP;
- GMAC;
- чтение текущих показаний;
- чтение 30-минутных профилей;
- чтение логов;
- direct execute.

Требования:

1. Сервис не должен иметь FastAPI как обязательный интерфейс.
2. Сервис должен быть RabbitMQ consumer.
3. Сервис должен использовать `spodes-contracts` для всех входящих/исходящих сообщений.
4. Сервис должен поддерживать:
   - HDLC plain;
   - HDLC GMAC;
   - WRAPPER TCP plain;
   - WRAPPER TCP GMAC.
5. Каждая операция должна сохранять raw exchange через событие/команду storage.
6. Ошибки auth/GMAC не retryable.
7. Timeout/transport errors retryable.
8. Direct command выполняется как управляемая DLMS-сессия, не transparent proxy.
9. Все direct операции должны порождать audit event.
10. Ключи GMAC должны запрашиваться только через Vault/KMS abstraction.
11. Ключи не должны попадать в лог, exception, audit payload или raw exchange.

### 4.7 SPODUS Service

Назначение:

- TCP DLMS/COSEM server по СПОДУС;
- выдача данных верхнему уровню;
- live-запросы к ПУ;
- direct channel через managed DLMS.

Требования:

1. SPODUS Service не должен быть FastAPI-сервисом для основного протокола.
2. Основной интерфейс — TCP/DLMS server.
3. FastAPI допускается только для:
   - health;
   - metrics;
   - admin/debug endpoints.
4. READ-запросы должны обслуживаться из PostgreSQL/Redis cache.
5. LIVE-запросы должны порождать HIGH-priority задачу через RabbitMQ.
6. Для live/direct должен использоваться `correlation_id`.
7. Все запросы верхнего уровня должны логироваться.
8. Все ошибки доступа, auth, protocol должны попадать в audit/security audit.
9. Нельзя обходить Scheduler/MeterAccessCoordinator при live/direct операциях.

### 4.8 Storage Service

Назначение:

- нормализация;
- запись raw exchange;
- запись показаний;
- запись профилей;
- запись логов;
- запись статусов.

Требования:

1. Storage Service является единственным владельцем таблиц измерительных данных.
2. Другие сервисы не должны напрямую писать в таблицы:
   - `raw_exchange`;
   - `interval_reading`;
   - `meter_log`;
   - `meter_status_history`.
3. Запись должна быть идемпотентной.
4. Для high-volume таблиц обязательно партиционирование по времени.
5. Raw exchange должен храниться отдельно от parsed data.
6. Ошибка нормализации не должна уничтожать raw exchange.
7. Нормализованные данные должны ссылаться на raw exchange.
8. Storage Service должен публиковать события успешной записи.

### 4.9 Audit Service

Назначение:

- user action audit;
- security audit;
- direct channel audit;
- export audit.

Требования:

1. Audit Service должен быть append-only.
2. Изменение и удаление audit-записей из UI/API запрещено.
3. Аудит должен фиксировать:
   - пользователя;
   - действие;
   - ресурс;
   - результат;
   - IP;
   - user agent;
   - timestamp;
   - correlation_id;
   - trace_id.
4. Security audit должен храниться отдельно от обычного application log.
5. Direct channel audit должен содержать ссылку на raw exchange.
6. Доступ к audit должен быть только у:
   - admin;
   - security auditor.
7. Export audit обязателен для каждой выгрузки.

### 4.10 Export Service

Назначение:

- CSV;
- XLSX;
- JSON;
- архивы по расписанию.

Требования:

1. Export Service должен проверять права доступа через Auth Service.
2. Export должен выполняться асинхронно.
3. Результат export должен публиковать событие `export.file.created`.
4. Файлы export должны иметь TTL хранения.
5. Каждая выгрузка должна попадать в audit.
6. Экспорт больших объёмов не должен блокировать API Gateway.
7. Формат выгрузки должен быть детерминированным и документированным.

---

## 5. Требования к RabbitMQ

### 5.1 Exchanges

Обязательные exchanges:

```text
spodes.commands.v1
spodes.events.v1
spodes.replies.v1
spodes.retry.v1
spodes.dlx.v1
spodes.audit.v1
```

### 5.2 Очереди

Очереди должны быть durable.

Командные очереди:

```text
q.scheduler.commands
q.dlms.high
q.dlms.normal
q.dlms.low
q.spodus.commands
q.storage.commands
q.export.commands
q.auth.commands
q.audit.commands
```

DLQ:

```text
q.dlq.commands
q.dlq.events
q.dlq.audit
```

### 5.3 Ack/Nack

Требования:

1. Consumer должен делать ack только после успешного выполнения side effect.
2. При retryable ошибке — nack/requeue или публикация в retry exchange.
3. При non-retryable ошибке — DLQ.
4. Потеря сообщения при падении consumer недопустима.
5. Auto-ack запрещён.

### 5.4 Retry

Рекомендуемый backoff:

```text
attempt 1: immediately
attempt 2: +10 sec
attempt 3: +30 sec
attempt 4: +2 min
attempt 5: +5 min
then DLQ
```

Direct/live:

```text
max_attempts = 1 или 2
```

Plan polling:

```text
max_attempts = 5
```

### 5.5 DLQ

В DLQ должны попадать:

- validation error;
- истёк TTL;
- превышено число retry;
- auth failed;
- GMAC failed;
- access denied;
- fatal protocol error.

DLQ payload должен сохранять исходное сообщение и причину.

---

## 6. Требования к PostgreSQL

### 6.1 Общие правила

1. PostgreSQL является source of truth.
2. Все схемы БД управляются миграциями.
3. Ручное изменение схемы запрещено.
4. Миграции должны быть repeatable в тестовом окружении.
5. Сервис не должен писать в таблицы, владельцем которых является другой сервис, кроме явно разрешённых shared-read таблиц.

### 6.2 Schema ownership

Рекомендуемая схема:

| Schema | Owner service |
|---|---|
| `registry` | meter-registry/auth или core |
| `scheduler` | scheduler-service |
| `measurements` | storage-service |
| `audit` | audit-service |
| `exports` | export-service |
| `auth` | auth-service |
| `spodus` | spodus-service |

### 6.3 Партиционирование

Обязательно партиционировать по времени:

- `raw_exchange`;
- `interval_reading`;
- `meter_log`;
- `audit_event`;
- `security_audit_event`.

### 6.4 Idempotency registry

Должна быть таблица или механизм для хранения `idempotency_key`.

Минимальные поля:

```text
idempotency_key
operation_type
status
created_at
completed_at
result_ref
```

### 6.5 Backup

Для MVP:

- ежедневный backup PostgreSQL;
- проверка восстановления;
- retention backup не менее 7/30 дней, значение уточняется на этапе эксплуатации.

---

## 7. Требования к Redis

Redis используется только как вспомогательный runtime/cache слой.

Разрешено хранить:

- last readings;
- meter status;
- short-lived live results;
- WebSocket fan-out;
- locks with TTL;
- cached ACL decisions with TTL.

Запрещено хранить как единственный источник:

- audit;
- конфигурацию ПУ;
- планы опроса;
- ключи;
- raw exchange;
- исторические профили.

Требования:

1. Все ключи должны иметь namespace.
2. Краткоживущие данные должны иметь TTL.
3. Locks должны иметь TTL.
4. При потере Redis система должна деградировать, но не терять source-of-truth данные.
5. После рестарта Redis состояние должно восстанавливаться из PostgreSQL и событий.

---

## 8. Требования к Vault/KMS

1. Ключи GMAC хранятся только в Vault/KMS.
2. Ключи индивидуальны на каждый ПУ.
3. Сервисам запрещено логировать ключевой материал.
4. Сервисам запрещено хранить ключи в PostgreSQL, Redis, RabbitMQ payload, env-файлах и config-файлах.
5. Доступ к ключам должен быть ограничен сервисной ролью.
6. Все обращения к Vault/KMS должны логироваться.
7. Ротация ключей не входит в MVP, но интерфейс должен быть заложен.
8. При недоступности Vault операции GMAC должны завершаться контролируемой ошибкой.

---

## 9. Требования к безопасности

### 9.1 AuthN/AuthZ

1. Поддерживаются локальные пользователи.
2. Поддерживаются сертификаты.
3. Должны быть роли:
   - admin;
   - operator;
   - viewer;
   - integrator;
   - security auditor.
4. Должен быть object-level ACL.
5. Все privileged actions должны проверяться через Auth Service.

### 9.2 GMAC

1. GMAC обязателен для защищённых ПУ.
2. Ошибка GMAC считается security event.
3. GMAC failed не retryable.
4. Replay/nonce/counter handling должен быть явно реализован и протестирован.
5. Логирование APDU не должно раскрывать секреты.

### 9.3 Audit

Обязательному аудиту подлежат:

- login/logout;
- failed auth;
- certificate errors;
- direct channel;
- live requests;
- export;
- изменение планов;
- изменение ACL;
- изменение конфигурации ПУ/каналов.

---

## 10. Требования к WebSocket API

1. WebSocket используется для UI и сторонних UI.
2. WebSocket не должен обходить Auth Service.
3. Каждое подключение должно быть аутентифицировано.
4. Подписки должны проверяться по ACL.
5. События должны доставляться по scope:
   - branch;
   - site;
   - meter group;
   - meter.
6. WebSocket должен поддерживать:
   - request/response;
   - subscriptions;
   - server events;
   - errors;
   - heartbeats.
7. Потеря WebSocket-соединения не должна приводить к потере задач.
8. Для live/direct ответ должен быть связан через `correlation_id`.

---

## 11. Требования к DLMS/СПОДЭС

1. Поддерживаются только СПОДЭС v4 / СТО 34.01-5.1-006-2023.
2. Поддерживаются:
   - Tavrida Electric CM15;
   - МИР;
   - ЭНЕРГОМЕРА.
3. MVP: до 32 ПУ.
4. Цель: до 1500 ПУ.
5. Поддерживаемые транспорты:
   - HDLC plain;
   - HDLC GMAC;
   - WRAPPER TCP plain;
   - WRAPPER TCP GMAC.
6. RS-485: не более 10 ПУ на шину.
7. HDLC server/client addresses известны заранее.
8. Discovery ПУ не требуется для MVP.
9. Direct channel выполняется только через управляемую DLMS-сессию.
10. Transparent proxy запрещён.

---

## 12. Требования к СПОДУС

1. Поддерживается строго СТО 34.01-5.1-013-2023.
2. SPODUS Service реализует TCP/DLMS server.
3. Основной режим чтения — из PostgreSQL/Redis cache.
4. Live-запросы инициируют HIGH-priority DLMS-задачи.
5. Direct channel логируется полностью.
6. Верхний уровень не должен получать прямой неконтролируемый доступ к ПУ.
7. Все запросы СПОДУС должны быть трассируемы по `correlation_id`.

---

## 13. Требования к тестированию

### 13.1 Unit tests

Обязательны для:

- Pydantic contracts;
- routing keys;
- scheduler state machine;
- idempotency;
- ACL checks;
- DLMS parser/normalizer;
- retry policy.

### 13.2 Integration tests

Обязательны для:

- RabbitMQ publish/consume;
- PostgreSQL migrations;
- Redis cache;
- Vault abstraction;
- scheduler → dlms-worker flow;
- dlms-worker → storage flow;
- API Gateway → RabbitMQ → reply flow.

### 13.3 Contract tests

Обязательны между:

- API Gateway ↔ Scheduler;
- Scheduler ↔ DLMS Worker;
- DLMS Worker ↔ Storage;
- SPODUS ↔ Scheduler/DLMS;
- Export ↔ Storage/Auth;
- Audit consumers.

### 13.4 Load tests

Проверить:

- 32 ПУ за 5 минут;
- 1500 ПУ за 1 час;
- массовые WebSocket subscriptions;
- export больших объёмов;
- DLQ/retry под ошибками.

### 13.5 Failure tests

Проверить:

- RabbitMQ restart;
- PostgreSQL restart;
- Redis loss;
- Vault unavailable;
- DLMS timeout;
- RS-485 bus busy;
- duplicate message;
- consumer crash after side effect before ack.

---

## 14. Требования к CI/CD

Для каждого сервиса:

```text
lint
typecheck
unit tests
contract tests
build image
scan image
integration tests
publish image
```

Для `spodes-contracts`:

```text
lint
typecheck
unit tests
generate schemas
validate examples
build package
publish package
```

Инструменты:

- ruff;
- pyright или mypy;
- pytest;
- pytest-asyncio;
- testcontainers;
- docker build;
- trivy/grype для image scan.

---

## 15. Требования к Docker

1. Каждый сервис имеет отдельный Dockerfile.
2. Образы должны быть минимальными.
3. Запуск от root запрещён, кроме технически обоснованных случаев.
4. Конфигурация через env.
5. Secrets не должны попадать в image layers.
6. Healthcheck обязателен.
7. Логи пишутся в stdout/stderr в JSON.
8. Для MVP должен быть `docker-compose.yml`, поднимающий:
   - RabbitMQ;
   - PostgreSQL;
   - Redis;
   - Vault/dev vault;
   - сервисы приложения.

---

## 16. Требования к observability

Каждый сервис должен отдавать:

- health;
- readiness;
- metrics;
- structured logs;
- trace context.

Метрики:

- RabbitMQ queue depth;
- consumer lag;
- retry count;
- DLQ count;
- task duration;
- DLMS operation duration;
- meter error rate;
- WebSocket connection count;
- export duration;
- audit write errors;
- PostgreSQL query latency.

Логи должны содержать:

- `service`;
- `level`;
- `timestamp`;
- `message`;
- `correlation_id`;
- `trace_id`;
- `meter_id`, если применимо;
- `task_id`, если применимо;
- `user_id`, если применимо.

---

## 17. Требования к данным и миграциям

1. Все изменения схемы через миграции.
2. Миграции версионируются в репозитории сервиса-владельца.
3. Rollback strategy должен быть описан.
4. Справочники OBIS/COSEM должны версионироваться.
5. Vendor-specific особенности должны храниться в capability/profile model.
6. JSONB допустим для COSEM/vendor-specific структур, но не должен заменять нормализованные ключевые таблицы.
7. Для high-volume таблиц обязательны индексы по:
   - `meter_id`;
   - timestamp;
   - `obis`;
   - `task_id`/`raw_exchange_id`, где применимо.

---

## 18. Требования к MVP

В MVP входит:

- текущие показания;
- 30-минутные профили;
- логи ПУ;
- СПОДУС-сервер;
- direct channel через DLMS;
- GMAC;
- WebSocket API;
- полный UI;
- CSV/XLSX/JSON export;
- архивы по расписанию;
- RBAC + ACL;
- RabbitMQ contracts;
- audit;
- Docker deployment.

В MVP не входит:

- прошивки;
- тарифные расписания;
- инициативные события;
- ротация ключей;
- полнофункциональное конфигурирование ПУ.

---

## 19. Риски реализации и обязательные меры

| Риск | Мера |
|---|---|
| Разъезд контрактов между сервисами | `spodes-contracts`, contract tests |
| Потеря задач при падении | PostgreSQL task queue + idempotency |
| Дубли из-за RabbitMQ redelivery | idempotency registry |
| Блокировка ПУ/RS-485 | MeterAccessCoordinator + TTL locks |
| Утечка ключей GMAC | Vault only + log masking |
| Непрозрачный direct channel | managed DLMS + full audit |
| NoSQL/Redis как source of truth | запрещено |
| Слишком ранняя микросервисная дробность | начинать с ограниченного набора сервисов |
| Ошибки в UI/API доступе | RBAC + ACL + audit |
| Невалидные сообщения | schema validation + DLQ |

---

## 20. Рекомендуемая последовательность реализации

### Этап 1. Контракты и инфраструктура

1. Создать `spodes-contracts`.
2. Реализовать envelope/common/routing.
3. Реализовать DLMS/direct/scheduler/storage/audit/export contracts.
4. Настроить JSON Schema generation.
5. Поднять RabbitMQ/PostgreSQL/Redis/Vault в Docker Compose.
6. Реализовать DLQ/retry topology.

### Этап 2. Минимальный вертикальный срез

1. API Gateway публикует команду read current.
2. Scheduler принимает/создаёт задачу.
3. DLMS Worker имитирует/выполняет чтение.
4. Storage сохраняет результат.
5. API Gateway получает событие и отдаёт UI по WebSocket.
6. Audit пишет пользовательское действие.

### Этап 3. Реальный DLMS

1. HDLC plain.
2. WRAPPER TCP plain.
3. GMAC.
4. Raw exchange.
5. 30-минутный профиль.
6. Логи ПУ.

### Этап 4. СПОДУС

1. TCP/DLMS server.
2. Read from cache/storage.
3. Live request.
4. Direct channel through managed DLMS.
5. Full audit.

### Этап 5. UI, export и hardening

1. Полный UI.
2. RBAC/ACL.
3. CSV/XLSX/JSON.
4. Нагрузочные тесты.
5. Failure tests.
6. Документация эксплуатации.

---

## 21. Итоговое требование

Проект должен реализовываться не как набор “скриптов вокруг RabbitMQ”, а как дисциплинированная service-oriented система:

```text
spodes-contracts = единый контракт
RabbitMQ = команды/события/retry/DLQ
PostgreSQL = source of truth
Redis = cache/runtime state
Vault = секреты
Audit = append-only контроль действий
DLMS/SPODUS = отдельные протокольные сервисы
FastAPI = API/UI слой, но не замена протокольным сервисам
```

Самое важное инженерное правило:

> Сначала контракты, идемпотентность, retry/DLQ и audit. Потом бизнес-логика.
