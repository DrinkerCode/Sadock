from __future__ import annotations

from datetime import datetime, timezone
from typing import Any

from app.parts.base import Part


class PingPart(Part):
    name = "ping"
    description = "Liveness check for the local Sadock backend."
    version = "1.0.0"

    async def handle(self, payload: dict[str, Any]) -> dict[str, Any]:
        return {
            "result": "pong",
            "received": payload,
            "time": datetime.now(timezone.utc).isoformat(),
        }
