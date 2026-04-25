from datetime import datetime
from enum import StrEnum
from pydantic import BaseModel


class ExportFormat(StrEnum):
  CSV = "CSV"
  XLSX = "XLSX"
  JSON = "JSON"


class GenerateExportCommand(BaseModel):
  export_id: str
  requested_by: str
  format: ExportFormat
  scope: dict
  data_type: str
  range_from: datetime
  range_to: datetime


class ExportFileCreatedEvent(BaseModel):
  export_id: str
  status: str
  file_id: str
  file_name: str
  content_type: str
  size_bytes: int
  created_at: datetime
