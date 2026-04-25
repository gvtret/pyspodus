# СПОДЭС/СПОДУС — Clean Master v3
## Полноценный инженерный документ для старта разработки

---

## 1. Назначение

Документ описывает целевую архитектуру и требования к реализации системы сбора данных с приборов учёта электроэнергии по СПОДЭС и выдачи данных на верхний уровень по СПОДУС.

Текущая согласованная архитектура:

```text
Python + Docker + FastAPI/API layer + RabbitMQ + PostgreSQL + Redis + Vault
```

Ключевое решение:

> Система реализуется как service-oriented архитектура. Сервисы не вызывают друг друга напрямую для бизнес-операций. Основной обмен — через RabbitMQ.

---

## 2. Нормативный baseline

Используются строго:

| Область | Документ |
|---|---|
| СПОДЭС | СТО 34.01-5.1-006-2023, версия 4 |
| СПОДУС | СТО 34.01-5.1-013-2023 |
| Требования к УСД | СТО 34.01-5.1-014-2025 |
| ПО ИВК | СТО 34.01-5.1-001-2025 |
| Испытания | СТО 34.01-5.1-015-2025 |

---

## 3. Функциональный scope

### 3.1 MVP входит

- текущие показания;
- 30-минутные профили;
- логи ПУ;
- СПОДУС-сервер;
- direct channel через управляемую DLMS-сессию;
- GMAC;
- WebSocket API;
- полноценный Web UI;
- экспорт CSV/XLSX/JSON;
- архивы по расписанию;
- RBAC + object-level ACL;
- audit;
- Docker deployment;
- RabbitMQ contracts;
- PostgreSQL DDL;
- Redis cache/runtime;
- Vault/KMS для ключей.

### 3.2 MVP не входит

- обновление прошивок;
- тарифные расписания;
- инициативные события;
- ротация ключей;
- полнофункциональное конфигурирование ПУ.

---

## 4. Целевая нагрузка

| Параметр | Значение |
|---|---|
| MVP | до 32 ПУ за 5 минут |
| Целевая система | до 1500 ПУ не более чем за 1 час |
| RS-485 | не более 10 ПУ на шину |
| WRAPPER TCP | 1 ПУ = 1 IP |
| Текущие показания | каждые 5 минут или по запросу |
| 30-минутные профили | каждые 30 минут или по запросу |
| Логи | каждые 30 минут или по запросу |

---

## 5. Архитектура

### 5.1 Обзорная схема

```mermaid
graph TB
    subgraph Clients
        UI[Web UI / External Client]
        IVK_UP[Upstream ИВК / SCADA]
    end

    subgraph API Layer
        API[API Gateway\nFastAPI + WebSocket\n:8000]
    end

    subgraph Message Bus
        MQ[(RabbitMQ\n:5672 / :15672)]
    end

    subgraph Services
        SCH[Scheduler Service]
        DLMS[DLMS Worker Service]
        STG[Storage Service]
        AUD[Audit Service]
        EXP[Export Service]
        AUTH[Auth Service]
        SPO[SPODUS Service\nTCP :4059 / :4065]
    end

    subgraph Field
        IVKE[ИВКЭ / Concentrator]
        M1[ПУ кат. A/B/C\nHDLC RS-485]
        M2[ПУ кат. D\nRS-485 / TCP]
    end

    subgraph Persistence
        PG[(PostgreSQL\n:5432)]
        REDIS[(Redis\n:6379)]
        VAULT[(Vault\n:8200)]
    end

    UI -->|HTTP / WebSocket| API
    IVK_UP -->|DLMS COSEM TCP| SPO

    API --> MQ
    MQ --> SCH & DLMS & STG & AUD & EXP & AUTH
    SCH --> MQ
    DLMS --> MQ
    STG --> MQ
    EXP --> MQ
    AUD --> PG
    AUTH --> PG

    DLMS -->|HDLC или WRAPPER TCP| IVKE
    IVKE --> M1 & M2
    DLMS -->|GMAC-ключи| VAULT

    STG --> PG & REDIS
    SPO --> PG & REDIS
    API --> REDIS
    SCH --> REDIS
```

### 5.2 Категории ПУ (СТО 34.01-5.1-006-2023, §5.4)

Категория определяет набор обязательных OBIS-объектов и хранится в `registry.meter.category`. DLMS Worker опрашивает разные наборы объектов в зависимости от категории.

| Категория | Описание | Типичное применение |
|-----------|----------|---------------------|
| **A** | 3-фазный трансформаторный (косвенного включения) | Генерирующие станции, распределительные подстанции |
| **B** | 3-фазный полукосвенный (ИТ) | Отходящие фидеры 0,4 кВ, ВРУ |
| **C** | 3-фазный прямого включения, ≤100 А | Коммерческие потребители |
| **D** | Однофазный прямого включения | Бытовые потребители, управление нагрузкой |

Категории A, B, C имеют общий набор параметров (Приложение Б СТО-006-2023). Категория D — отдельный набор (Приложение В).

### 5.3 Типы DLMS-соединений (СТО 34.01-5.1-006-2023, §6.3)

DLMS Worker выбирает тип соединения в зависимости от операции:

| Тип | Client ID | Безопасность | Сервисы | Когда использовать |
|-----|-----------|--------------|---------|-------------------|
| Публичный | **16** | Нет | GET | Разовый опрос без аутентификации |
| Считыватель | **32** | Аутентификация (пароль) | GET, Selective Access, Action | **Штатный опрос** (текущие, профили, логи) |
| Конфигуратор | **48** | Auth + шифрование GMAC | GET, SET, Action, Selective Access | **Запись**: синхронизация времени, реле, параметры |
| Инициативный | **64** | Нет | DataNotification (push от ПУ) | Только приём push-уведомлений от ПУ |

**Правило**: штатный polling — client_id=32. Любая запись в ПУ — client_id=48 + ключ из Vault. Client_id=16 только для первого этапа получения информационной модели.

---

## 6. Сервисы

### 6.1 API Gateway Service

Тип: FastAPI + WebSocket.

Ответственность:

- UI API;
- WebSocket subscriptions;
- публикация команд в RabbitMQ;
- получение событий;
- доставка live/direct результатов;
- проверка пользовательского доступа через Auth Service;
- audit пользовательских действий.

Не должен:

- выполнять DLMS;
- напрямую писать измерительные данные;
- обходить RabbitMQ для бизнес-команд.

```mermaid
graph TB
    subgraph API Gateway Service
        HTTP[FastAPI HTTP Router]
        WS[WebSocket Manager]
        AUTH_MW[Auth Middleware\nJWT verify → Auth Service]
        CMD[Command Publisher]
        SUB[Event Subscriber\nRedis pub/sub]
    end

    UI([UI / Client]) -->|REST| HTTP
    UI -->|WebSocket| WS
    HTTP --> AUTH_MW
    WS --> AUTH_MW
    AUTH_MW -->|check token| AUTH_SVC([Auth Service\nHTTP])
    AUTH_MW --> CMD
    CMD -->|MessageEnvelope| MQ([RabbitMQ])
    SUB --> REDIS[(Redis pub/sub)]
    SUB -->|push events| WS
    MQ -->|replies by correlation_id| SUB
```

---

### 6.2 Auth Service

Ответственность:

- локальные пользователи;
- JWT-токены;
- роли;
- object-level ACL;
- проверка доступа.

Роли: `admin` · `operator` · `viewer` · `integrator` · `security_auditor`

Иерархия доступа (ACL наследуется вниз):

```text
Филиал → Площадка → Группа ПУ → ПУ
```

```mermaid
graph TB
    subgraph Auth Service
        HTTP2[FastAPI HTTP\n/token /verify /acl]
        JWT_H[JWT Handler\nissue / verify]
        USER_S[User Store]
        RBAC[Role Engine\nglobal permissions]
        ACL_C[ACL Checker\nresource-level permissions]
    end

    API_GW([API Gateway]) -->|POST /token| JWT_H
    API_GW -->|GET /verify| JWT_H
    API_GW -->|GET /acl?resource=...| ACL_C
    JWT_H --> USER_S
    USER_S --> PG[(PostgreSQL\nauth.*)]
    RBAC --> PG
    ACL_C --> PG
    ACL_C -->|cache hit| REDIS[(Redis\nACL decisions TTL 60s)]
```

---

### 6.3 Scheduler Service

Scheduler является центральным orchestrator.

Ответственность:

- планирование задач;
- дедлайны;
- retry;
- приоритеты;
- диспетчеризация DLMS-команд;
- контроль конкуренции доступа к ПУ;
- восстановление после рестарта.

Приоритеты:

| Тип | Приоритет |
|---|---|
| direct/live | HIGH |
| текущие показания | NORMAL |
| профили/логи/export | LOW |

Критические правила:

- **1 ПУ = 1 активная операция** (Redis lock per meter_id);
- RS-485 шина = последовательный доступ (lock per channel_id);
- TCP/WRAPPER = ограниченный pool connections;
- все side effects идемпотентны.

```mermaid
graph TB
    subgraph Scheduler Service
        CONS2[RabbitMQ Consumer\ntask requests]
        CRON[Cron Trigger\nевery 1 min]
        PQUEUE[Priority Queue\nHIGH → NORMAL → LOW]
        GUARD[Concurrency Guard\nRedis SETNX per meter_id]
        DISP[Dispatcher]
        RETRY2[Retry Engine\nexponential backoff]
        RESTORE[Startup Restore\nNEW/QUEUED from PG]
    end

    MQ([RabbitMQ]) -->|новые команды| CONS2
    CRON -->|плановые задачи| PQUEUE
    CONS2 --> PQUEUE
    RESTORE -->|при старте| PQUEUE
    PQUEUE --> GUARD
    GUARD -->|lock acquired| DISP
    GUARD -->|already locked| PQUEUE
    DISP -->|dlms.*.*| MQ
    MQ -->|poll.task.failed| RETRY2
    RETRY2 -->|retryable| PQUEUE
    RETRY2 -->|non-retryable / max attempts| DLQ([DLQ Exchange])
    GUARD --> REDIS[(Redis\nlocks + task state)]
    DISP --> PG2[(PostgreSQL\nscheduler.poll_task)]
```

---

### 6.4 DLMS Worker Service

Ответственность:

- HDLC plain / GMAC;
- WRAPPER TCP plain / GMAC;
- чтение текущих показаний;
- чтение 30-минутных профилей;
- чтение логов;
- direct execute.

#### 6.4.1 Трёхстадийный обмен (СПОДЭС, §5.1)

Каждая сессия с ПУ проходит три стадии:

**Стадия 1 — Информационная модель** (один раз на тип ПУ):
- Подключиться публичным клиентом (client_id=16)
- Прочитать `0.0.42.0.0.255` (LDN — логическое имя устройства)
- Прочитать `0.0.40.0.0.255` (OTC — объект текущего соединения)
- Кэшировать модель в Redis по ключу `{vendor}:{model}` — все ПУ одного типа используют одну модель

**Стадия 2 — Установка соединения** (AARQ/AARE):
- Для опроса: AARQ с client_id=32, password challenge
- Для записи: AARQ с client_id=48, получить ключ из Vault, установить GMAC-шифрование (mechanism_id=5)

**Стадия 3 — Обмен данными**:
- GET / SET / ACTION по OBIS-коду (адресация по логическому имени LN)
- Данные кодируются в A-XDR (IEC 61334-6)
- Завершить сессию RLRQ/RLRE

#### 6.4.2 Правила direct channel

> Direct channel реализуется только через управляемую DLMS-сессию (client_id=48, GMAC). Transparent proxy запрещён.

#### 6.4.3 Правила ключей

> GMAC-ключи запрашиваются только через Vault/KMS abstraction. В PostgreSQL, Redis, RabbitMQ payload, логах и env-файлах ключей быть не должно. Недоступность Vault = GMAC_FAILED (non-retryable).

#### 6.4.4 Внутренние компоненты

```mermaid
graph TB
    subgraph DLMS Worker Service
        CONS[RabbitMQ Consumer]
        SESS[Session Manager]
        POOL[Connection Pool\nHDLC / TCP sockets]
        PROTO[DLMS Protocol\nHDLC framing\nWRAPPER TCP]
        VCLI[Vault Client\nper-meter GMAC keys]
        AXDR[A-XDR Codec\nencoder / decoder]
        PUB[Event Publisher]
    end

    MQ([RabbitMQ]) -->|dlms.read_*.* / dlms.direct_execute.*| CONS
    CONS --> SESS
    SESS -->|get/release| POOL
    POOL --> PROTO
    SESS -->|write ops only| VCLI
    PROTO <-->|encrypt / decrypt| VCLI
    PROTO <-->|bytes| FIELD([ПУ via ИВКЭ])
    PROTO --> AXDR
    AXDR --> PUB
    PUB -->|storage.save_raw.*\nreading.*.received| MQ
```

---

### 6.5 SPODUS Service

Тип: TCP DLMS/COSEM **server**. FastAPI допускается только для health/metrics/admin.

Ответственность:

- обслуживать запросы верхнего ИВК по протоколу СПОДУС;
- отдавать данные из PostgreSQL/Redis cache;
- инициировать live-запросы через RabbitMQ при cache miss;
- поддерживать direct channel через Scheduler/DLMS Worker;
- логировать запросы и ошибки.

#### 6.5.1 Сетевые порты (СТО 34.01-5.1-013-2023, §8.2.5 и §8.3.6)

| Порт | Назначение |
|------|-----------|
| **4059/tcp** | Основное соединение СПОДУС (ИВК ↔ СПOДУС-сервер) |
| **4065/tcp** | Прямой канал доступа (ИВК прозрачно достигает ПУ через ИВКЭ) |

#### 6.5.2 Типы соединений от ИВК (СТО-013-2023, §8.4)

| Тип | Client ID | Защита | Сервисы |
|-----|-----------|--------|---------|
| Публичный | **16** | Нет | GET |
| Считыватель | **32** | Шифрование + auth | GET, Selective Access, Action |
| Конфигуратор | **48** | Шифрование + auth | GET, SET, Action, Selective Access |
| Инициативный выход | **34** | Нет | DataNotification (push ИВКЭ→ИВК) |

> Примечание: client_id=34 для инициативного от ИВКЭ — это не то же самое, что client_id=64 в СПОДЭС для ПУ.

#### 6.5.3 HDLC-адресация (СТО-013-2023, §8.2)

| Диапазон | Назначение |
|----------|-----------|
| **128** | Физический адрес сервера СПОДУС для точка-точка соединений |
| **128–199** | Несколько УСПД на одной RS-485 шине |
| **200–16381** | Виртуальные адреса ПУ для direct channel |

#### 6.5.4 Объекты информационной модели ИВКЭ (СПОДУС-сервер)

| Объект | OBIS | ИК | Описание |
|--------|------|----|----------|
| Список ПУ | `0.0.94.7.128.255` | 8200 | Настраиваемый список счётчиков |
| Таблица прямого канала | `0.0.94.7.129.255` | 8200 | direct_id → HDLC/TCP адрес ПУ |
| Список каналов | `0.0.94.7.130.255` | 8200 | Каналы связи ИВКЭ |
| Статус ПУ | `0.0.94.7.131.255` | 8200 | Статус опроса каждого ПУ |
| Журнал обменов | `0.0.94.7.132.255` | 8201 | Лог обменов с временными метками |
| Push Setup | `0.0.25.9.0.255` | 40 | Настройки инициативного выхода |

Интерфейсные классы IC 8200 (Table Manager) и IC 8201 (Data Profile Filter) — расширения СПОДУС поверх IEC 62056.

#### 6.5.5 Внутренние компоненты

```mermaid
graph TB
    subgraph SPODUS Service
        TCP4059[TCP Server\n:4059 main]
        TCP4065[TCP Server\n:4065 direct channel]
        SESS[COSEM Session Handler\nAARQ / AARE]
        MODEL[COSEM Object Model\nIC 8200 / IC 8201]
        CACHE[Data Cache Reader]
        LIVE[Live Request Proxy]
        DIRECT[Direct Channel Router]
    end

    IVK([Upstream ИВК]) -->|DLMS client_id 16/32/48| TCP4059
    IVK -->|direct client_id 48| TCP4065
    TCP4059 --> SESS
    TCP4065 --> DIRECT
    SESS -->|get / set / action| MODEL
    MODEL --> CACHE
    CACHE --> REDIS[(Redis)]
    CACHE -->|cache miss| PG[(PostgreSQL)]
    MODEL -->|live read request| LIVE
    LIVE -->|spodus.live.request| MQ([RabbitMQ])
    DIRECT -->|dlms.direct_execute.high| MQ
```

---

### 6.6 Storage Service

Ответственность:

- запись raw exchange;
- запись parsed current readings;
- запись 30-минутных профилей;
- запись логов;
- нормализация данных;
- публикация событий успешной записи.

Правило:

> Raw exchange сохраняется независимо от результата нормализации.

```mermaid
graph TB
    subgraph Storage Service
        CONS3[RabbitMQ Consumer\nstorage.save_raw.*]
        RAW_W[Raw Exchange Writer\nbytea → measurements.raw_exchange]
        AXDR2[A-XDR Parser\nдекодирование ответа ПУ]
        NORM2[Normalizer\nOBIS → type mapping]
        BATCH[Batch Writer]
        PUB2[Event Publisher]
    end

    MQ([RabbitMQ]) -->|storage.save_raw.*| CONS3
    CONS3 --> RAW_W
    CONS3 --> AXDR2
    RAW_W --> PG3[(PostgreSQL\nmeasurements.*)]
    AXDR2 --> NORM2
    NORM2 --> BATCH
    BATCH --> PG3
    BATCH -->|last value| REDIS2[(Redis\nlatest readings)]
    PUB2 -->|reading.*.received| MQ
    BATCH --> PUB2
```

---

### 6.7 Audit Service

Ответственность:

- user action audit;
- security audit;
- direct channel audit;
- export audit.

Audit — append-only. Нет UPDATE и DELETE в `audit.audit_event`.

```mermaid
graph LR
    subgraph Audit Service
        CONS4[RabbitMQ Consumer\naudit.*.*]
        WRITER[Append-Only Writer]
    end

    MQ([RabbitMQ]) -->|audit.user_action.*\naudit.direct_channel.*\nsecurity.auth.*\nexport.file.*| CONS4
    CONS4 --> WRITER
    WRITER --> PG4[(PostgreSQL\naudit.audit_event)]
```

---

### 6.8 Export Service

Ответственность:

- CSV / XLSX / JSON по запросу;
- архивы по расписанию;
- audit выгрузок;
- проверка прав доступа (ACL) перед генерацией.

Export выполняется асинхронно — результат через RabbitMQ event.

```mermaid
graph TB
    subgraph Export Service
        CONS5[RabbitMQ Consumer\nexport.generate.*]
        ACL2[ACL Validator\nAuth Service call]
        FETCH[Data Fetcher\nPostgreSQL query]
        GEN[File Generator\nCSV / XLSX / JSON]
        STORE[File Store\nlocal / object storage]
        PUB3[Event Publisher]
    end

    MQ([RabbitMQ]) -->|export.generate.low| CONS5
    CONS5 --> ACL2
    ACL2 -->|denied| PUB3
    ACL2 -->|allowed| FETCH
    FETCH --> PG5[(PostgreSQL\nmeasurements.*)]
    FETCH --> GEN
    GEN --> STORE
    STORE --> PUB3
    PUB3 -->|export.file.created| MQ
    PUB3 -->|audit.export.*| MQ
```

---

## 7. RabbitMQ topology

### 7.1 Exchanges

| Exchange | Type | Назначение |
|---|---|---|
| `spodes.commands.v1` | topic | команды |
| `spodes.events.v1` | topic | события |
| `spodes.replies.v1` | direct | ответы |
| `spodes.retry.v1` | topic | retry |
| `spodes.dlx.v1` | topic | DLQ |
| `spodes.audit.v1` | topic | аудит |

### 7.2 Основные routing keys

```text
dlms.read_current.normal
dlms.read_profile30.low
dlms.read_logs.low
dlms.direct_execute.high

poll.task.completed
poll.task.failed

reading.current.received
reading.profile30.received

storage.save_raw.normal

audit.user_action.created
audit.direct_channel.executed
security.auth.failed

export.generate.low
export.file.created
```

### 7.3 Envelope

Все сообщения должны иметь envelope:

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

---

## 8. Retry и DLQ

Retryable:

- TIMEOUT;
- TRANSPORT_ERROR;
- BUS_BUSY;
- TEMPORARY_UNAVAILABLE.

Non-retryable:

- AUTH_FAILED;
- GMAC_FAILED;
- ACCESS_DENIED;
- VALIDATION_ERROR.

Backoff:

```text
attempt 1: immediately
attempt 2: +10 sec
attempt 3: +30 sec
attempt 4: +2 min
attempt 5: +5 min
then DLQ
```

---

## 9. Idempotency

Все command-сообщения должны содержать:

```text
command_id
idempotency_key
```

Примеры:

```text
meter-001:READ_CURRENT:2026-04-25T20:00
meter-001:READ_PROFILE30:2026-04-25T00:00:2026-04-25T20:00
direct:user-001:meter-001:<direct_request_id>
export:user-001:<export_id>
```

Consumer обязан проверять idempotency_key перед выполнением side effect.

---

## 10. PostgreSQL

PostgreSQL является source of truth.

Схемы:

| Schema | Назначение |
|---|---|
| registry | ПУ, каналы, группы, площадки |
| scheduler | задачи |
| measurements | raw/parsed данные |
| audit | аудит |
| auth | пользователи/роли/ACL |
| exports | выгрузки |
| idempotency | идемпотентность |

High-volume таблицы партиционируются по времени:

- raw_exchange;
- interval_reading;
- audit_event;
- meter_log.

---

## 11. Redis

Redis используется только для:

- last values cache;
- meter status cache;
- WebSocket fan-out;
- short-lived live results;
- locks with TTL;
- cached ACL decisions.

Redis не используется для:

- ключей;
- audit;
- конфигурации;
- raw exchange;
- истории профилей;
- source-of-truth данных.

---

## 12. Vault/KMS

Требования:

- per-meter keys;
- ключи только в Vault/KMS;
- ключи не логируются;
- ключи не попадают в PostgreSQL/Redis/RabbitMQ/env;
- недоступность Vault = контролируемая ошибка GMAC-операций;
- ротация ключей вне MVP, но интерфейс должен быть заложен.

---

## 13. WebSocket API

Типы сообщений:

```json
{
  "type": "request|response|event|error",
  "correlation_id": "uuid",
  "payload": {}
}
```

Subscriptions:

- meter.status;
- task.state;
- readings.current;
- readings.profile30;
- export.status;
- audit notifications, если разрешено.

Все подписки проверяются через ACL.

---

## 14. Sequence diagrams

### 14.1 Read current

```mermaid
sequenceDiagram
    participant UI
    participant API as API Gateway
    participant MQ as RabbitMQ
    participant SCH as Scheduler
    participant DLMS as DLMS Worker
    participant M as Meter
    participant STG as Storage
    participant PG as PostgreSQL

    UI->>API: WebSocket request read current
    API->>MQ: dlms.read_current.normal
    MQ->>SCH: task
    SCH->>MQ: dispatch DLMS command
    MQ->>DLMS: command
    DLMS->>M: DLMS GET
    M-->>DLMS: DLMS response
    DLMS->>MQ: storage.save_raw.normal
    MQ->>STG: save raw/parsed
    STG->>PG: insert
    STG->>MQ: reading.current.received
    MQ-->>API: event
    API-->>UI: response/event
```

### 14.2 Direct channel

```mermaid
sequenceDiagram
    participant UI
    participant API
    participant AUTH as Auth Service
    participant MQ
    participant SCH as Scheduler
    participant DLMS
    participant M as Meter
    participant AUD as Audit

    UI->>API: direct command
    API->>AUTH: validate access
    AUTH-->>API: allow
    API->>MQ: dlms.direct_execute.high
    MQ->>SCH: HIGH task
    SCH->>DLMS: execute managed session
    DLMS->>M: DLMS GET/SET/ACTION
    M-->>DLMS: response
    DLMS->>AUD: audit.direct_channel.executed
    DLMS-->>API: reply by correlation_id
    API-->>UI: direct result
```

### 14.3 Export

```mermaid
sequenceDiagram
    participant UI
    participant API
    participant AUTH
    participant MQ
    participant EXP as Export Service
    participant PG as PostgreSQL
    participant AUD as Audit

    UI->>API: generate export
    API->>AUTH: validate access
    AUTH-->>API: allow
    API->>MQ: export.generate.low
    MQ->>EXP: command
    EXP->>PG: read data
    EXP->>EXP: generate file
    EXP->>AUD: audit export
    EXP->>MQ: export.file.created
    MQ-->>API: event
    API-->>UI: export ready
```

### 14.4 DLMS трёхстадийный обмен

```mermaid
sequenceDiagram
    participant W as DLMS Worker
    participant C as Redis Cache
    participant V as Vault
    participant M as Meter (ПУ)
    participant S as Storage Service

    Note over W,M: Стадия 1 — Информационная модель (один раз на тип ПУ)
    W->>C: get info model {vendor}:{model}
    alt cache miss
        W->>M: connect public (client_id=16)
        W->>M: GET 0.0.42.0.0.255 (LDN)
        M-->>W: logical device name
        W->>M: GET 0.0.40.0.0.255 (OTC)
        M-->>W: association info / object list
        W->>M: disconnect (RLRQ)
        W->>C: cache info model TTL=24h
    end

    Note over W,M: Стадия 2 — Установка соединения
    alt write operation (SET/ACTION)
        W->>V: get GMAC key for meter_id
        V-->>W: AES-128 key material
        W->>M: AARQ (client_id=48, GMAC mechanism_id=5)
    else read poll
        W->>M: AARQ (client_id=32, password auth)
    end
    M-->>W: AARE (result=accepted)

    Note over W,M: Стадия 3 — Обмен данными
    W->>M: GET OBIS 1.0.1.8.0.255 (активная энергия A+)
    M-->>W: response (A-XDR encoded)
    W->>M: RLRQ (disconnect)
    M-->>W: RLRE

    W->>S: publish storage.save_raw (request_bytes + response_bytes)
    S-->>W: ack
```

### 14.5 Жизненный цикл задачи Scheduler

```mermaid
stateDiagram-v2
    [*] --> NEW : команда создана\n(API или cron)
    NEW --> QUEUED : Scheduler забрал\nиз очереди
    QUEUED --> RUNNING : Redis lock acquired\n(meter_id + channel_id)
    RUNNING --> COMPLETED : DLMS успех\nlock released
    RUNNING --> FAILED : ошибка возвращена
    FAILED --> QUEUED : retryable error\nattempt < max_attempts\nexpBackoff delay
    FAILED --> [*] : non-retryable\nили attempt >= max_attempts\n→ DLQ + audit
    QUEUED --> CANCELLED : deadline exceeded\nили ручная отмена
    COMPLETED --> [*]
    CANCELLED --> [*]
```

### 14.6 SPODUS — запрос от upstream ИВК

```mermaid
sequenceDiagram
    participant IVK as Upstream ИВК
    participant SPO as SPODUS Service :4059
    participant PG as PostgreSQL
    participant R as Redis
    participant MQ as RabbitMQ
    participant DLMS as DLMS Worker

    IVK->>SPO: AARQ (client_id=32)
    SPO-->>IVK: AARE (accepted)
    IVK->>SPO: GET 1.0.1.8.0.255 (meter_id=X)
    SPO->>R: get latest:meter_id:X:1.0.1.8.0.255
    alt cache hit (< 5 min old)
        R-->>SPO: cached value
        SPO-->>IVK: GET response
    else cache miss / live request
        SPO->>MQ: spodus.live.request (meter_id, obis)
        MQ->>DLMS: dispatch dlms.read_current.high
        DLMS-->>MQ: reading.current.received
        MQ-->>SPO: result
        SPO->>R: update cache
        SPO-->>IVK: GET response
    end
    IVK->>SPO: RLRQ
    SPO-->>IVK: RLRE
```

### 14.7 ER-диаграмма (основные связи)

```mermaid
erDiagram
    registry_branch ||--o{ registry_site : contains
    registry_site ||--o{ registry_meter_group : contains
    registry_meter_group ||--o{ registry_meter : contains
    registry_channel ||--o{ registry_meter : connects

    registry_meter ||--o{ scheduler_poll_task : schedules
    registry_meter ||--o{ measurements_raw_exchange : produces
    registry_meter ||--o{ measurements_current_reading : has
    registry_meter ||--o{ measurements_interval_reading : has
    registry_meter ||--o{ measurements_meter_log : has

    measurements_raw_exchange ||--o{ measurements_current_reading : source_for
    measurements_raw_exchange ||--o{ measurements_interval_reading : source_for
    measurements_raw_exchange ||--o{ measurements_meter_log : source_for

    auth_user_account ||--o{ auth_user_role : assigned
    auth_role ||--o{ auth_user_role : granted_to
    auth_user_account ||--o{ auth_acl_entry : has
    auth_user_account ||--o{ audit_audit_event : triggers
    registry_meter ||--o{ audit_audit_event : concerns
    auth_user_account ||--o{ exports_export_file : requests
```

---

## 15. Testing

Обязательные виды тестов:

- unit;
- integration;
- contract;
- load;
- failure;
- protocol/device compatibility.

Критичные failure tests:

- RabbitMQ restart;
- PostgreSQL restart;
- Redis loss;
- Vault unavailable;
- duplicate RabbitMQ message;
- consumer crash after side effect before ack;
- RS-485 bus busy;
- DLMS timeout;
- GMAC failed.

---

## 16. CI/CD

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

---

## 17. Deployment

MVP deployment:

```text
Docker Compose on-prem
```

Компоненты:

- RabbitMQ;
- PostgreSQL;
- Redis;
- Vault;
- API Gateway;
- Scheduler;
- DLMS Worker;
- SPODUS Service;
- Storage Service;
- Audit Service;
- Export Service;
- Auth Service.

---

## 18. Итоговое правило реализации

```text
Сначала:
  contracts
  messaging
  idempotency
  retry/DLQ
  audit

Потом:
  business logic
  UI
  оптимизация
```

Главный риск проекта — не Python и не Docker, а расхождение контрактов, гонки в scheduler и неконтролируемый direct channel. Поэтому эти части должны быть реализованы первыми и покрыты тестами.

---

## 19. Пакет spodes-contracts

Единственный источник истины для всех межсервисных контрактов.

### Правила

- все сервисы импортируют DTO только из этого пакета;
- локальное дублирование схем внутри сервисов запрещено;
- все сообщения версионированы через `schema_version` в envelope;
- все команды содержат `command_id` и `idempotency_key`;
- все потоки используют `correlation_id` для трассировки;
- breaking changes запрещены внутри `v1`; новые опциональные поля — разрешены.

### Структура пакета

```text
packages/spodes-contracts/
  pyproject.toml
  src/spodes_contracts/
    __init__.py
    envelope.py      # MessageEnvelope[PayloadT], MessageType, Priority
    common.py        # Enums: SecurityMode, TaskType, ErrorCode, ...
    routing.py       # Exchange и RoutingKey константы
    factory.py       # make_command(), make_event(), make_audit()
    dlms.py          # DLMS command payloads
    direct.py        # Direct channel execute & reply
    scheduler.py     # Task create & completion events
    storage.py       # Raw exchange & reading save contracts
    audit.py         # Audit event contracts
    export.py        # Export command contracts
    errors.py        # ErrorCode enum, ErrorPayload
  tests/
    test_contracts.py
```

---

## 20. Структура репозитория

Монорепозиторий для MVP:

```text
pyspodus/
  packages/
    spodes-contracts/    # Shared contracts Python package
  services/
    api-gateway-service/
    scheduler-service/
    dlms-worker-service/
    storage-service/
    spodus-service/
    audit-service/
    export-service/
    auth-service/
  infra/
    docker-compose.yml
    env.example
    postgres/init.sql
  docs/
    design/              # Активная проектная документация
    archive/             # Исторические версии
    thirdparty/          # Нормативные стандарты (PDF)
```

**Почему монорепо для MVP**: проще рефакторинг и общий CI. Риск — случайная связность; контролируется через запрет прямых HTTP-вызовов между сервисами.

### Требования к хранению данных (СТО 34.01-5.1-014-2025)

| Данные | Минимальный срок | Объём |
|--------|-----------------|-------|
| Часовые приращения | 90 суток | ≥750 ПУ |
| 30-минутные профили | 45 суток | ≥750 ПУ (ОРЭМ) |
| Месячные профили | 36 месяцев | — |
| Журналы событий ПУ | 3,5 года | — |

Синхронизация времени ПУ: проверять и корректировать не реже чем раз в **30 минут** (требование ОРЭМ).
