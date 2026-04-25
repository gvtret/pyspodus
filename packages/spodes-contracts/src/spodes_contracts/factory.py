from datetime import datetime, timezone
from uuid import uuid4
from typing import Any

from .common import MessageType, Priority
from .envelope import MessageEnvelope


def make_message(
  *,
  message_type: MessageType,
  routing_key: str,
  producer: str,
  payload: Any,
  priority: Priority,
  user_id: str | None = None,
  correlation_id: str | None = None,
  causation_id: str | None = None,
  ttl_ms: int | None = None,
) -> MessageEnvelope[Any]:
  message_id = str(uuid4())
  return MessageEnvelope(
    message_id=message_id,
    message_type=message_type,
    routing_key=routing_key,
    created_at=datetime.now(timezone.utc),
    producer=producer,
    correlation_id=correlation_id or message_id,
    causation_id=causation_id,
    user_id=user_id,
    priority=priority,
    ttl_ms=ttl_ms,
    payload=payload,
  )


def make_command(**kwargs: Any) -> MessageEnvelope[Any]:
  return make_message(message_type=MessageType.COMMAND, **kwargs)


def make_event(**kwargs: Any) -> MessageEnvelope[Any]:
  return make_message(message_type=MessageType.EVENT, **kwargs)


def make_audit(**kwargs: Any) -> MessageEnvelope[Any]:
  return make_message(message_type=MessageType.AUDIT, **kwargs)
