from datetime import datetime
from enum import StrEnum
from pydantic import BaseModel

from .common import Priority


class TaskType(StrEnum):
  READ_CURRENT = "READ_CURRENT"
  READ_PROFILE30 = "READ_PROFILE30"
  READ_LOGS = "READ_LOGS"
  DIRECT = "DIRECT"


class CreateTaskCommand(BaseModel):
  task_id: str
  plan_id: str | None = None
  meter_id: str
  task_type: TaskType
  priority: Priority
  scheduled_at: datetime
  deadline_at: datetime | None = None
  idempotency_key: str


class TaskCompletedEvent(BaseModel):
  task_id: str
  meter_id: str
  task_type: TaskType
  started_at: datetime
  completed_at: datetime
  duration_ms: int
  result_refs: list[dict]


class TaskFailedEvent(BaseModel):
  task_id: str
  meter_id: str
  task_type: TaskType
  error_code: str
  retryable: bool
  attempt: int
  max_attempts: int
  error_message: str
  failed_at: datetime
