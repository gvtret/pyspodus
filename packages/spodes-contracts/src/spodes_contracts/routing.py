class Exchanges:
  COMMANDS = "spodes.commands.v1"
  EVENTS = "spodes.events.v1"
  REPLIES = "spodes.replies.v1"
  RETRY = "spodes.retry.v1"
  DLX = "spodes.dlx.v1"
  AUDIT = "spodes.audit.v1"


class RoutingKeys:
  DLMS_READ_CURRENT = "dlms.read_current.normal"
  DLMS_READ_PROFILE30 = "dlms.read_profile30.low"
  DLMS_READ_LOGS = "dlms.read_logs.low"
  DLMS_DIRECT_EXECUTE = "dlms.direct_execute.high"

  STORAGE_SAVE_RAW = "storage.save_raw.normal"
  READING_CURRENT_RECEIVED = "reading.current.received"
  READING_PROFILE30_RECEIVED = "reading.profile30.received"

  POLL_TASK_COMPLETED = "poll.task.completed"
  POLL_TASK_FAILED = "poll.task.failed"

  AUDIT_USER_ACTION_CREATED = "audit.user_action.created"
  AUDIT_DIRECT_EXECUTED = "audit.direct_channel.executed"
  SECURITY_AUTH_FAILED = "security.auth.failed"

  EXPORT_GENERATE = "export.generate.low"
  EXPORT_FILE_CREATED = "export.file.created"
