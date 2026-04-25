# pyspodus

Платформа сбора данных с приборов учёта электроэнергии по протоколам **СПОДЭС** (DLMS/COSEM client, СТО 34.01-5.1-006-2023) и **СПОДУС** (DLMS/COSEM server, СТО 34.01-5.1-013-2023).

Система общается с приборами учёта (ПУ) по RS-485/TCP через HDLC и WRAPPER-профили DLMS, накапливает профили нагрузки и показания в PostgreSQL, экспортирует данные во внешние ИВК по протоколу СПОДУС, а также предоставляет REST/WebSocket API для управления и мониторинга.

## Архитектура

8 микросервисов на Python 3.11+, взаимодействующих через RabbitMQ:

| Сервис | Назначение |
|--------|-----------|
| `api-gateway-service` | REST + WebSocket API, публикация команд, стриминг событий |
| `scheduler-service` | Очередь опросов по расписанию, retry/backoff, восстановление после рестарта |
| `dlms-worker-service` | DLMS/COSEM клиент: сессии к ПУ, A-XDR кодек, работа с Vault |
| `storage-service` | Запись сырых DLMS байт и разобранных измерений в PostgreSQL |
| `spodus-service` | DLMS/COSEM сервер для входящих запросов от ИВК (порты 4059/4065) |
| `auth-service` | JWT аутентификация, RBAC, ACL |
| `audit-service` | Журнал аудита всех операций |
| `export-service` | Формирование выгрузок данных |

Общая библиотека Pydantic-контрактов: `packages/spodes-contracts`.

Подробная документация: [`docs/design/01_architecture.md`](docs/design/01_architecture.md).

## Стек технологий

- **Python 3.11+** — FastAPI, aio-pika, asyncpg, Pydantic v2
- **PostgreSQL 16** — 7 схем (registry, scheduler, measurements, audit, auth, exports, idempotency)
- **RabbitMQ 3** — topic exchange, DLQ, retry с backoff
- **Redis 7** — блокировки per-meter, кэш info-model
- **HashiCorp Vault 1.16** — GMAC-ключи и учётные данные ПУ
- **Docker Compose** — локальный запуск всей инфраструктуры

## Требования

- Docker и Docker Compose
- Python 3.11+ (только для локальной разработки без Docker)

## Быстрый запуск

```bash
# Скопировать переменные окружения
cp infra/env.example infra/.env

# Запустить инфраструктуру (БД, брокер, кэш, Vault)
cd infra
docker compose up -d rabbitmq postgres redis vault

# Дождаться готовности, затем запустить сервисы
docker compose up -d
```

После запуска доступны:

| Адрес | Сервис |
|-------|--------|
| `http://localhost:8000` | API Gateway (REST + WS) |
| `http://localhost:15672` | RabbitMQ Management (spodes/spodes) |
| `http://localhost:8200` | Vault UI (token: `dev-root-token`) |
| `localhost:5432` | PostgreSQL (spodes/spodes/spodes) |

## Разработка

### Установка контрактов

```bash
pip install -e packages/spodes-contracts
```

### Запуск тестов контрактов

```bash
cd packages/spodes-contracts
pip install pytest
pytest tests/
```

### Запуск отдельного сервиса локально

```bash
cd services/<name>-service
pip install -r requirements.txt
uvicorn app.main:app --reload
```

### Работа с БД

DDL всех схем: [`docs/design/02_database.sql`](docs/design/02_database.sql).

Схемы инициализируются автоматически при старте контейнера PostgreSQL через `infra/postgres/init.sql`.

## Документация

| Документ | Описание |
|----------|---------|
| [`docs/design/01_architecture.md`](docs/design/01_architecture.md) | Архитектура системы, DLMS-протокол, диаграммы, безопасность |
| [`docs/design/02_database.sql`](docs/design/02_database.sql) | DDL всех схем PostgreSQL |
| [`docs/design/03_messaging.md`](docs/design/03_messaging.md) | Контракты RabbitMQ: exchange, очереди, payload-форматы |

Нормативные стандарты (DLMS/COSEM, СПОДЭС, СПОДУС): [`docs/thirdparty/`](docs/thirdparty/).

## Лицензия

[Business Source License](LICENSE.md) — использование и производные разрешены, изменение исходного кода — только правообладателем.
