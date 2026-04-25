from datetime import datetime
from pydantic import BaseModel


class UserActionAuditEvent(BaseModel):
  audit_id: str
  user_id: str | None = None
  action: str
  resource_type: str | None = None
  resource_id: str | None = None
  result: str
  ip_address: str | None = None
  user_agent: str | None = None
  correlation_id: str | None = None
  created_at: datetime


class SecurityAuditEvent(BaseModel):
  security_event_id: str
  event_type: str
  user_id: str | None = None
  meter_id: str | None = None
  source_service: str
  details: dict
  created_at: datetime
