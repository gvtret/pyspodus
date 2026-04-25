from enum import StrEnum


class MessageType(StrEnum):
  COMMAND = "command"
  EVENT = "event"
  REPLY = "reply"
  AUDIT = "audit"


class Priority(StrEnum):
  HIGH = "HIGH"
  NORMAL = "NORMAL"
  LOW = "LOW"


class SecurityMode(StrEnum):
  NONE = "NONE"
  AUTH = "AUTH"
  GMAC = "GMAC"


class Transport(StrEnum):
  HDLC = "HDLC"
  WRAPPER_TCP = "WRAPPER_TCP"


class ClientType(StrEnum):
  PUBLIC = "PUBLIC"
  READER = "READER"
  CONFIGURATOR = "CONFIGURATOR"


class CommandStatus(StrEnum):
  OK = "OK"
  ERROR = "ERROR"
  TIMEOUT = "TIMEOUT"
  AUTH_FAILED = "AUTH_FAILED"
  ACCESS_DENIED = "ACCESS_DENIED"
