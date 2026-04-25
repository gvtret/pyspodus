-- PostgreSQL DDL skeleton for SPODES/SPODUS system

create schema if not exists registry;
create schema if not exists scheduler;
create schema if not exists measurements;
create schema if not exists audit;
create schema if not exists auth;
create schema if not exists exports;
create schema if not exists idempotency;

-- ---------------------------------------------------------------------------
-- registry schema
-- ---------------------------------------------------------------------------

create table if not exists registry.branch (
  id          uuid        primary key,
  name        text        not null,
  created_at  timestamptz not null default now()
);

create table if not exists registry.site (
  id          uuid        primary key,
  branch_id   uuid        not null references registry.branch(id),
  name        text        not null,
  created_at  timestamptz not null default now()
);

create table if not exists registry.meter_group (
  id          uuid        primary key,
  site_id     uuid        not null references registry.site(id),
  name        text        not null,
  created_at  timestamptz not null default now()
);

-- Communication channel to a meter or concentrator (ИВКЭ).
-- kind=RS485: endpoint is /dev/ttyXXX or tcp://host:port for serial-over-IP
-- kind=ETHERNET: endpoint is host:port for WRAPPER TCP
create table if not exists registry.channel (
  id          uuid        primary key,
  kind        text        not null check (kind in ('RS485', 'ETHERNET')),
  transport   text        not null check (transport in ('HDLC', 'WRAPPER_TCP')),
  endpoint    text        not null,
  params_json jsonb       not null default '{}'::jsonb,
  created_at  timestamptz not null default now()
);

-- Electricity meter (ПУ) registry.
-- category: per СТО 34.01-5.1-006-2023 §5.4 — determines mandatory OBIS objects
--   A = 3-phase transformer (substations)
--   B = 3-phase semi-indirect (0.4 kV feeders)
--   C = 3-phase direct ≤100 A (commercial)
--   D = single-phase direct (residential, load control)
-- hdlc_server_address: meter's HDLC address on the bus (1-255 for RS-485).
--   For WRAPPER TCP this is the logical device address inside the meter (usually 1).
-- direct_id: address assigned for direct-channel access via ИВКЭ (range 200-16381
--   per СТО 34.01-5.1-013-2023 §8.3.5). NULL if direct channel not configured.
-- security_mode: determines which Vault key is required.
--   NONE = public read only; AUTH = password challenge; GMAC = AES-GCM encryption.
-- NOTE: DLMS client_id (16/32/48) is NOT stored here — it is selected dynamically
--   based on operation type (read→32, write/configure→48).
create table if not exists registry.meter (
  id                  uuid        primary key,
  meter_group_id      uuid        not null references registry.meter_group(id),
  channel_id          uuid        not null references registry.channel(id),
  category            text        not null check (category in ('A', 'B', 'C', 'D')),
  vendor              text        not null,
  model               text        not null,
  serial_no           text,
  -- Logical device name from OBIS 0.0.42.0.0.255 (max 16 bytes, first 3 = manufacturer code)
  logical_name        text,
  -- Meter's HDLC server address on the bus (17-255 for RS-485 per СТО §8.2.4)
  hdlc_server_address integer,
  -- direct_id for transparent direct-channel routing through ИВКЭ (200-16381)
  direct_id           integer     unique check (direct_id is null or (direct_id >= 200 and direct_id <= 16381)),
  security_mode       text        not null check (security_mode in ('NONE', 'AUTH', 'GMAC')),
  status              text        not null default 'NEW',
  created_at          timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- scheduler schema
-- ---------------------------------------------------------------------------

create table if not exists scheduler.poll_task (
  id              uuid        primary key,
  meter_id        uuid        not null,
  task_type       text        not null,  -- READ_CURRENT | READ_PROFILE30 | READ_LOGS | DIRECT_EXECUTE
  priority        text        not null check (priority in ('HIGH', 'NORMAL', 'LOW')),
  state           text        not null check (state in ('NEW', 'QUEUED', 'RUNNING', 'COMPLETED', 'FAILED', 'CANCELLED')),
  scheduled_at    timestamptz not null,
  deadline_at     timestamptz,
  attempt         integer     not null default 0,
  max_attempts    integer     not null default 5,
  idempotency_key text        not null unique,
  error_code      text,
  error_message   text,
  created_at      timestamptz not null default now(),
  started_at      timestamptz,
  completed_at    timestamptz
);

create index if not exists ix_poll_task_state_priority
  on scheduler.poll_task (state, priority, scheduled_at)
  where state in ('NEW', 'QUEUED');

-- ---------------------------------------------------------------------------
-- measurements schema
-- ---------------------------------------------------------------------------

-- Raw DLMS exchange bytes — always written regardless of parse success.
-- Partitioned by started_at for retention management.
create table if not exists measurements.raw_exchange (
  id             uuid        not null,
  meter_id       uuid        not null,
  channel_id     uuid,
  transport      text        not null,  -- HDLC | WRAPPER_TCP
  security_mode  text        not null,
  started_at     timestamptz not null,
  completed_at   timestamptz,
  request_bytes  bytea,
  response_bytes bytea,
  result_code    text,
  primary key (id, started_at)
) partition by range (started_at);

create table if not exists measurements.raw_exchange_default
  partition of measurements.raw_exchange default;

-- Latest current readings (текущие показания).
create table if not exists measurements.current_reading (
  id              uuid        primary key,
  meter_id        uuid        not null,
  read_at         timestamptz not null,
  obis            text        not null,
  value           numeric(24,8) not null,
  unit            text,
  quality         text,
  raw_exchange_id uuid,
  created_at      timestamptz not null default now()
);

create index if not exists ix_current_reading_meter_time
  on measurements.current_reading (meter_id, read_at desc);

-- 30-minute interval profiles (профили).
-- Partitioned by interval_start for time-range queries and retention.
create table if not exists measurements.interval_reading (
  id              uuid          not null,
  meter_id        uuid          not null,
  interval_start  timestamptz   not null,
  period_minutes  integer       not null,
  obis            text          not null,
  value           numeric(24,8) not null,
  unit            text,
  quality         text,
  raw_exchange_id uuid,
  primary key (id, interval_start)
) partition by range (interval_start);

create table if not exists measurements.interval_reading_default
  partition of measurements.interval_reading default;

create index if not exists ix_interval_reading_meter_time
  on measurements.interval_reading (meter_id, interval_start desc);

-- Meter event log (журнал событий ПУ).
-- Stores events from the meter's standard and manufacturer event logs.
-- Partitioned by occurred_at for retention management.
create table if not exists measurements.meter_log (
  id              uuid        not null,
  meter_id        uuid        not null,
  occurred_at     timestamptz not null,
  -- 'standard'   = events from standard DLMS event log (Appendix Д СТО-006-2023)
  -- 'extended'   = manufacturer-specific event log
  log_type        text        not null check (log_type in ('standard', 'extended')),
  event_code      integer     not null,
  obis            text,
  description     text,
  raw_exchange_id uuid,
  primary key (id, occurred_at)
) partition by range (occurred_at);

create table if not exists measurements.meter_log_default
  partition of measurements.meter_log default;

create index if not exists ix_meter_log_meter_time
  on measurements.meter_log (meter_id, occurred_at desc);

-- ---------------------------------------------------------------------------
-- audit schema
-- ---------------------------------------------------------------------------

-- Append-only audit log — never update or delete rows.
create table if not exists audit.audit_event (
  id            uuid        not null,
  event_type    text        not null,
  user_id       uuid,
  meter_id      uuid,
  resource_type text,
  resource_id   text,
  action        text,
  result        text,
  correlation_id uuid,
  trace_id      text,
  payload       jsonb       not null default '{}'::jsonb,
  created_at    timestamptz not null default now(),
  primary key (id, created_at)
) partition by range (created_at);

create table if not exists audit.audit_event_default
  partition of audit.audit_event default;

-- ---------------------------------------------------------------------------
-- auth schema
-- ---------------------------------------------------------------------------

create table if not exists auth.user_account (
  id            uuid        primary key,
  username      text        not null unique,
  password_hash text        not null,
  email         text,
  is_active     boolean     not null default true,
  created_at    timestamptz not null default now(),
  last_login_at timestamptz
);

-- Roles per §6.2 of the master design doc.
create table if not exists auth.role (
  id   uuid primary key,
  name text not null unique check (name in ('admin', 'operator', 'viewer', 'integrator', 'security_auditor'))
);

create table if not exists auth.user_role (
  user_id uuid not null references auth.user_account(id) on delete cascade,
  role_id uuid not null references auth.role(id) on delete cascade,
  primary key (user_id, role_id)
);

-- Object-level ACL. resource_type maps to hierarchy: branch → site → meter_group → meter.
-- A grant at a higher level implies access to all children (enforced in Auth Service logic,
-- NOT via database cascades — keep enforcement in application code for auditability).
create table if not exists auth.acl_entry (
  id            uuid        primary key,
  user_id       uuid        not null references auth.user_account(id) on delete cascade,
  resource_type text        not null check (resource_type in ('branch', 'site', 'meter_group', 'meter')),
  resource_id   uuid        not null,
  permission    text        not null check (permission in ('read', 'write', 'configure', 'export')),
  granted_at    timestamptz not null default now(),
  granted_by    uuid        references auth.user_account(id),
  unique (user_id, resource_type, resource_id, permission)
);

create index if not exists ix_acl_user_resource
  on auth.acl_entry (user_id, resource_type, resource_id);

-- ---------------------------------------------------------------------------
-- exports schema
-- ---------------------------------------------------------------------------

create table if not exists exports.export_file (
  id           uuid    primary key,
  requested_by uuid,
  format       text    not null check (format in ('CSV', 'XLSX', 'JSON')),
  scope_json   jsonb   not null,
  file_name    text,
  content_type text,
  size_bytes   bigint,
  state        text    not null check (state in ('PENDING', 'RUNNING', 'COMPLETED', 'FAILED')),
  created_at   timestamptz not null default now(),
  completed_at timestamptz
);

-- ---------------------------------------------------------------------------
-- idempotency schema
-- ---------------------------------------------------------------------------

create table if not exists idempotency.operation (
  idempotency_key text        primary key,
  operation_type  text        not null,
  status          text        not null check (status in ('PROCESSING', 'COMPLETED', 'FAILED')),
  result_ref      text,
  created_at      timestamptz not null default now(),
  completed_at    timestamptz
);

-- TTL cleanup: delete completed operations older than 48h via pg_cron or application job.
create index if not exists ix_idempotency_created
  on idempotency.operation (created_at)
  where status = 'COMPLETED';
