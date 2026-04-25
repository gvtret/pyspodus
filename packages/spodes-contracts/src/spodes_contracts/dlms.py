from datetime import datetime
from pydantic import BaseModel

from .common import ClientType, SecurityMode


class ReadCurrentCommand(BaseModel):
  command_id: str
  idempotency_key: str
  meter_id: str
  channel_id: str
  client_type: ClientType
  security_mode: SecurityMode
  obis_list: list[str]
  timeout_ms: int
  requested_at: datetime


class ReadProfile30Command(BaseModel):
  command_id: str
  idempotency_key: str
  meter_id: str
  channel_id: str
  client_type: ClientType
  security_mode: SecurityMode
  profile_obis: str
  range_from: datetime
  range_to: datetime
  selective_access: bool = True
  timeout_ms: int


class ReadLogsCommand(BaseModel):
  command_id: str
  idempotency_key: str
  meter_id: str
  channel_id: str
  log_obis: str
  range_from: datetime
  range_to: datetime
  timeout_ms: int
