# План реализации

Шаг = 2–3 человеко/дня. Каждый шаг атомарен: оставляет систему в рабочем и тестируемом состоянии.

## Фаза 1 — Фундамент и core data flow

### Шаг 1. Dev environment `2 дня`

- Docker Compose: health checks + `depends_on: condition: service_healthy` для всех сервисов
- `Makefile`: `make up`, `make down`, `make logs`, `make test`, `make build`
- Все 8 сервисов стартуют, `/health` возвращает 200
- `make test` запускает контракт-тесты

**Готово когда:** `make up && make test` проходит без ошибок на чистой машине.

---

### Шаг 2. RabbitMQ base layer `2 дня`

- В каждом сервисе `app/amqp.py`: connect, declare topology (exchanges/queues/bindings/DLQ), publish, consume loop с ack/nack
- Вся топология из `spodes-contracts/routing.py` декларируется один раз при старте сервиса
- Retry-заголовки (x-death, x-delay) читаются и проставляются корректно

**Готово когда:** тест публикует сообщение в `spodes.commands.v1` — оно появляется в consumer и при nack уходит в retry.

---

### Шаг 3. Scheduler — task management `3 дня`

- PostgreSQL pool, CRUD по `scheduler.poll_task`
- State machine: `NEW → QUEUED → RUNNING → COMPLETED / FAILED / CANCELLED`
- Consumer: `scheduler.schedule_task.high/normal/low` → создаёт задачу в БД
- Startup restore: при рестарте переводит `RUNNING → QUEUED`

**Готово когда:** отправка команды создаёт задачу в БД, перезапуск сервиса корректно восстанавливает state.

---

### Шаг 4. Scheduler — concurrency & retry `3 дня`

- Redis lock на `(meter_id, channel_id)` — гарантия 1 meter = 1 op
- Priority queue: HIGH выполняется раньше NORMAL/LOW
- Retry engine: backoff 0 → 10s → 30s → 2m → 5m → DLQ, max 5 попыток
- Cron trigger: `READ_CURRENT` каждые 5 мин, профили/логи каждые 30 мин

**Готово когда:** при двух одновременных командах на один счётчик — вторая ждёт; при FAILED задача ретраится с задержкой.

---

### Шаг 5. DLMS Worker — Gurux adapter + сессии `3 дня`

- `DLMSAdapter`: тонкая обёртка над Gurux (`packages/gurux-dlms`), скрывает детали библиотеки
- `ConnectionPool`: WRAPPER_TCP и HDLC соединения
- AARQ/AARE: `client_id=16` (public info model), `client_id=32` (reader)
- Vault stub: возвращает тестовый ключ
- Consumer: принимает `dlms.read_current.*`, открывает сессию, закрывает после

**Готово когда:** Worker открывает DLMS сессию к реальному или симулированному счётчику и читает LDN (`0.0.42.0.0.255`).

---

### Шаг 6. DLMS Worker — read operations `3 дня`

- GET current values по OBIS-кодам (категории A/B/C/D)
- Profile Generic (IC7): selective access по временному диапазону
- Meter event log: чтение журнала событий
- Error mapping: `TIMEOUT` → retryable, `GMAC_FAILED` → non-retryable
- Публикует `storage.save_raw.*` (всегда) + `dlms.read_*.completed/failed`

**Готово когда:** полный цикл чтения показаний — raw байты + разобранные значения уходят в очередь.

---

### Шаг 7. Storage Service `2 дня`

- Consumer: `storage.save_raw.*`
- Всегда пишет raw байты в `measurements.raw_exchange` (даже при ошибке парсинга)
- A-XDR парсинг → `current_reading` / `profile_entry` / `meter_log`
- Idempotency check перед записью
- Публикует `storage.saved` / `storage.parse_failed`

**Готово когда:** повторная доставка одного сообщения не создаёт дублей в БД.

---

### Шаг 8. Интеграция Фазы 1 `2 дня`

- Сквозной тест: Scheduler → DLMS Worker → Storage → PostgreSQL
- Проверка retry при симулированном таймауте счётчика
- Проверка идемпотентности при дублях из RabbitMQ
- Фикс багов на стыках сервисов

**Готово когда:** 5 счётчиков опрашиваются по расписанию, данные накапливаются в БД без потерь и дублей.

---

## Фаза 2 — API и аудит

### Шаг 9. API Gateway — Auth stub + REST `2 дня`

- Auth stub middleware: любой `Bearer <token>` → фиксированный `admin` пользователь
- Endpoints: `POST /meters`, `GET /meters`, `POST /meters/{id}/read`, `GET /tasks/{id}`
- Command publisher: HTTP запрос → `MessageEnvelope` → RabbitMQ
- Sync reply через correlation_id + Redis (wait/poll до timeout)

**Готово когда:** `curl -H "Authorization: Bearer test" POST /meters/{id}/read` запускает опрос и возвращает `task_id`.

---

### Шаг 10. API Gateway — WebSocket `3 дня`

- WS endpoint `/ws/events?meter_id=...`
- Subscription manager: подписка по `meter_id` / `task_id`
- Event subscriber: `spodes.events.v1` → WebSocket fan-out подписчикам
- Heartbeat, graceful disconnect, reconnect

**Готово когда:** клиент подключается по WS, запускает опрос через REST и получает событие с результатом в реальном времени.

---

### Шаг 11. Audit Service `2 дня`

- Consumer: все `audit.*.*` события
- Только `INSERT` в `audit.audit_event`, никаких UPDATE/DELETE
- REST `GET /audit` с фильтрами (time range, user_id, meter_id, event_type)
- Все операции API Gateway и direct channel аудитируются

**Готово когда:** каждое действие пользователя через API отражается в audit log с корректным `user_id` и `correlation_id`.

---

### Шаг 12. Export Service `2 дня`

- Consumer: `export.generate.*`
- Генерация CSV / XLSX / JSON из `measurements`
- Tracking в `exports.export_file` (статусы: PENDING → RUNNING → DONE / FAILED)
- REST: `POST /exports`, `GET /exports/{id}`, `GET /exports/{id}/download`

**Готово когда:** POST /exports запускает генерацию, повторный GET возвращает файл.

---

## Фаза 3 — СПОДУС и Auth

### Шаг 13. SPODUS Service — TCP сервер + data model `3 дня`

- asyncio TCP сервер на порту `4059`
- AARQ/AARE как сервер (client_id 16, 32, 48)
- COSEM объекты: meter list `0.0.94.7.128.255` (IC 8200), channel list, meter status
- GET запросы → данные из PostgreSQL, кэш в Redis

**Готово когда:** upstream ИВК подключается на 4059 и читает список счётчиков.

---

### Шаг 14. SPODUS Service — direct channel `3 дня`

- TCP сервер на порту `4065`
- Routing table: `direct_id (200–16381) → meter_id`
- Входящий DLMS запрос → HIGH-priority команда в RabbitMQ → DLMS Worker → ответ обратно
- Каждая операция аудитируется как `audit.direct_channel.executed`

**Готово когда:** ИВК открывает direct channel на 4065 и прозрачно читает счётчик через DLMS Worker.

---

### Шаг 15. Auth Service `3 дня`

- JWT: выдача (`POST /token`), верификация, refresh
- User CRUD, назначение ролей (admin / operator / viewer / integrator / security_auditor)
- ACL check: `POST /acl/check` — доступ к конкретному ресурсу
- Замена Auth stub во всех сервисах на реальные вызовы

**Готово когда:** неавторизованный запрос получает 401; пользователь с ролью `viewer` не может запустить опрос.

---

### Шаг 16. DLMS Worker — Configurator (GMAC) `2 дня`

- `client_id=48` с реальным Vault (секрет через Vault API)
- SET/ACTION операции: синхронизация времени, управление реле
- Vault недоступен → `GMAC_FAILED` (non-retryable, не ретраить)
- Используется только для direct channel и явных write-команд

**Готово когда:** команда синхронизации времени доходит до счётчика с GMAC-шифрованием; при недоступном Vault — немедленный FAILED без retry.

---

## Фаза 4 — Hardening

### Шаг 17. Нагрузочные и failure тесты `3 дня`

- Load test: 32 счётчика, опрос за 5 минут (MVP KPI)
- Failure: RabbitMQ restart mid-flight, Vault unavailable, PostgreSQL failover
- Duplicate message: одно сообщение доставлено дважды → один результат в БД
- Data retention jobs: удаление партиций старше retention window (90 дней / 45 дней / 36 мес)

**Готово когда:** все сценарии пройдены, KPI выполнен.

---

## Сводная таблица

| Шаг | Сервис / область | Дней | Фаза |
|-----|-----------------|------|------|
| 1 | Dev environment + Makefile | 2 | 1 |
| 2 | RabbitMQ base layer | 2 | 1 |
| 3 | Scheduler — task management | 3 | 1 |
| 4 | Scheduler — concurrency & retry | 3 | 1 |
| 5 | DLMS Worker — Gurux adapter + сессии | 3 | 1 |
| 6 | DLMS Worker — read operations | 3 | 1 |
| 7 | Storage Service | 2 | 1 |
| 8 | Интеграция Фазы 1 | 2 | 1 |
| 9 | API Gateway — Auth stub + REST | 2 | 2 |
| 10 | API Gateway — WebSocket | 3 | 2 |
| 11 | Audit Service | 2 | 2 |
| 12 | Export Service | 2 | 2 |
| 13 | SPODUS — TCP сервер + data model | 3 | 3 |
| 14 | SPODUS — direct channel | 3 | 3 |
| 15 | Auth Service | 3 | 3 |
| 16 | DLMS Worker — GMAC / Configurator | 2 | 3 |
| 17 | Hardening + data retention | 3 | 4 |
| | **Итого** | **43** | |

43 человеко/дня ≈ 9 рабочих недель соло.
При работе двух разработчиков Фазы 1 и 2 частично параллельны → ~6 недель до полного MVP.
