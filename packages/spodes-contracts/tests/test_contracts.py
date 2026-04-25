from datetime import datetime, timezone
from uuid import uuid4

from spodes_contracts.common import ClientType, Priority, SecurityMode
from spodes_contracts.dlms import ReadCurrentCommand
from spodes_contracts.factory import make_command
from spodes_contracts.routing import RoutingKeys


def test_read_current_command_envelope():
  payload = ReadCurrentCommand(
    command_id=str(uuid4()),
    idempotency_key="meter-001:READ_CURRENT:2026-04-25T20:00",
    meter_id="meter-001",
    channel_id="channel-001",
    client_type=ClientType.READER,
    security_mode=SecurityMode.GMAC,
    obis_list=["1.0.1.8.0.255"],
    timeout_ms=30000,
    requested_at=datetime.now(timezone.utc),
  )

  message = make_command(
    routing_key=RoutingKeys.DLMS_READ_CURRENT,
    producer="scheduler-service",
    payload=payload,
    priority=Priority.NORMAL,
  )

  assert message.routing_key == RoutingKeys.DLMS_READ_CURRENT
  assert message.payload.meter_id == "meter-001"
