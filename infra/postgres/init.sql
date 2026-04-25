-- PostgreSQL DDL skeleton for SPODES/SPODUS system

create schema if not exists registry;
create schema if not exists scheduler;
create schema if not exists measurements;
create schema if not exists audit;
create schema if not exists auth;
create schema if not exists exports;
create schema if not exists idempotency;

create table if not exists registry.branch (
  id uuid primary key,
  name text not null,
  created_at timestamptz not null default now()
);

create table if not exists registry.site (
  id uuid primary key,
  branch_id uuid not null references registry.branch(id),
  name text not null,
  created_at timestamptz not null default now()
);

create table if not exists registry.meter_group (
  id uuid primary key,
  site_id uuid not null references registry.site(id),
  name text not null,
  created_at timestamptz not null default now()
);

create table if not exists registry.channel (
  id uuid primary key,
  kind text not null check (kind in ('RS485', 'ETHERNET')),
  transport text not null check (transport in ('HDLC', 'WRAPPER_TCP')),
  endpoint text not null,
  params_json jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create table if not exists registry.meter (
  id uuid primary key,
  meter_group_id uuid not null references registry.meter_group(id),
  channel_id uuid not null references registry.channel(id),
  vendor text not null,
  model text not null,
  serial_no text,
  logical_name text,
  hdlc_server_address integer,
  hdlc_client_address integer,
  direct_id integer unique,
  security_mode text not null check (security_mode in ('NONE', 'AUTH', 'GMAC')),
  status text not null default 'NEW',
  created_at timestamptz not null default now()
);

create table if not exists scheduler.poll_task (
  id uuid primary key,
  meter_id uuid not null,
  task_type text not null,
  priority text not null check (priority in ('HIGH', 'NORMAL', 'LOW')),
  state text not null check (state in ('NEW', 'QUEUED', 'RUNNING', 'COMPLETED', 'FAILED', 'CANCELLED')),
  scheduled_at timestamptz not null,
  deadline_at timestamptz,
  attempt integer not null default 0,
  max_attempts integer not null default 5,
  idempotency_key text not null unique,
  error_code text,
  error_message text,
  created_at timestamptz not null default now(),
  started_at timestamptz,
  completed_at timestamptz
);

create table if not exists measurements.raw_exchange (
  id uuid not null,
  meter_id uuid not null,
  channel_id uuid,
  transport text not null,
  security_mode text not null,
  started_at timestamptz not null,
  completed_at timestamptz,
  request_bytes bytea,
  response_bytes bytea,
  result_code text,
  primary key (id, started_at)
) partition by range (started_at);

create table if not exists measurements.raw_exchange_default
  partition of measurements.raw_exchange default;

create table if not exists measurements.current_reading (
  id uuid primary key,
  meter_id uuid not null,
  read_at timestamptz not null,
  obis text not null,
  value numeric(24,8) not null,
  unit text,
  quality text,
  raw_exchange_id uuid,
  created_at timestamptz not null default now()
);

create index if not exists ix_current_reading_meter_time
  on measurements.current_reading (meter_id, read_at desc);

create table if not exists measurements.interval_reading (
  id uuid not null,
  meter_id uuid not null,
  interval_start timestamptz not null,
  period_minutes integer not null,
  obis text not null,
  value numeric(24,8) not null,
  unit text,
  quality text,
  raw_exchange_id uuid,
  primary key (id, interval_start)
) partition by range (interval_start);

create table if not exists measurements.interval_reading_default
  partition of measurements.interval_reading default;

create index if not exists ix_interval_reading_meter_time
  on measurements.interval_reading (meter_id, interval_start desc);

create table if not exists audit.audit_event (
  id uuid not null,
  event_type text not null,
  user_id uuid,
  meter_id uuid,
  resource_type text,
  resource_id text,
  action text,
  result text,
  correlation_id uuid,
  trace_id text,
  payload jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  primary key (id, created_at)
) partition by range (created_at);

create table if not exists audit.audit_event_default
  partition of audit.audit_event default;

create table if not exists idempotency.operation (
  idempotency_key text primary key,
  operation_type text not null,
  status text not null,
  result_ref text,
  created_at timestamptz not null default now(),
  completed_at timestamptz
);

create table if not exists exports.export_file (
  id uuid primary key,
  requested_by uuid,
  format text not null check (format in ('CSV', 'XLSX', 'JSON')),
  scope_json jsonb not null,
  file_name text,
  content_type text,
  size_bytes bigint,
  state text not null,
  created_at timestamptz not null default now(),
  completed_at timestamptz
);
