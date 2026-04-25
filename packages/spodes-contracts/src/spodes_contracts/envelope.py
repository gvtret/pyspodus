from datetime import datetime
from typing import Generic, TypeVar
from pydantic import BaseModel

from .common import MessageType, Priority


PayloadT = TypeVar("PayloadT")


class MessageEnvelope(BaseModel, Generic[PayloadT]):
  message_id: str
  schema_version: str = "1.0"
  message_type: MessageType
  routing_key: str
  created_at: datetime
  producer: str
  correlation_id: str
  causation_id: str | None = None
  tenant_id: str = "default"
  user_id: str | None = None
  trace_id: str | None = None
  priority: Priority
  ttl_ms: int | None = None
  payload: PayloadT
