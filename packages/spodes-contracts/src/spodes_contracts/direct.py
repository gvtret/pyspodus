from datetime import datetime
from enum import StrEnum
from pydantic import BaseModel

from .common import ClientType, CommandStatus, SecurityMode


class DlmsOperationType(StrEnum):
  GET = "GET"
  SET = "SET"
  ACTION = "ACTION"


class DlmsOperation(BaseModel):
  type: DlmsOperationType
  class_id: int
  logical_name: str
  attribute_id: int | None = None
  method_id: int | None = None
  data: dict | None = None


class DirectExecuteCommand(BaseModel):
  command_id: str
  idempotency_key: str
  direct_request_id: str
  meter_id: str
  channel_id: str
  client_type: ClientType
  security_mode: SecurityMode
  operation: DlmsOperation
  timeout_ms: int
  reply_required: bool = True


class DirectExecuteReply(BaseModel):
  command_id: str
  direct_request_id: str
  meter_id: str
  status: CommandStatus
  result: dict | None = None
  raw_exchange_id: str | None = None
  completed_at: datetime
  error: str | None = None
