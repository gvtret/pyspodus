from datetime import datetime
from pydantic import BaseModel

from .common import SecurityMode, Transport


class ReadingValue(BaseModel):
  obis: str
  value: str
  unit: str | None = None
  quality: str


class CurrentReadingReceivedEvent(BaseModel):
  reading_id: str
  meter_id: str
  read_at: datetime
  values: list[ReadingValue]
  raw_exchange_id: str


class SaveRawExchangeCommand(BaseModel):
  raw_exchange_id: str
  meter_id: str
  channel_id: str
  transport: Transport
  security_mode: SecurityMode
  started_at: datetime
  completed_at: datetime | None = None
  request_bytes_b64: str | None = None
  response_bytes_b64: str | None = None
  result_code: str
