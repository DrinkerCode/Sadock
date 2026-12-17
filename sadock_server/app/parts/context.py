from __future__ import annotations

from typing import Any

from app.core.time_utils import now_local, period_label
from app.parts.base import Part
from app.storage.local_store import LocalStore


class ContextPart(Part):
    name = "context"
    description = "Time, location, device and user context aggregator."
    version = "0.2.0"

    def __init__(self, store: LocalStore) -> None:
        self.store = store

    async def handle(self, payload: dict[str, Any]) -> dict[str, Any]:
        location = payload.get("location") or self.store.get_kv("location") or "家"
        battery = payload.get("battery")
        network = payload.get("network")
        activity = payload.get("activity")
        if location:
            self.store.set_kv("location", str(location))
        if battery is not None:
            self.store.set_kv("battery", str(battery))
        if network:
            self.store.set_kv("network", str(network))
        if activity:
            self.store.set_kv("last_activity", str(activity))

        now = now_local()
        return {
            "time": now.isoformat(),
            "period": period_label(now),
            "weekday": now.strftime("%A"),
            "location": location,
            "battery": battery if battery is not None else self.store.get_kv("battery"),
            "network": network or self.store.get_kv("network") or "wifi",
            "last_activity": self.store.get_kv("last_activity"),
            "recent_memories": self.store.list_memories(limit=5),
            "upcoming_events": self.store.upcoming_events(now.isoformat(), limit=5),
            "reminders": self.store.list_reminders(limit=5),
            "notes": self.store.list_notes(limit=3),
            "todos": self.store.list_todos(limit=5),
        }
