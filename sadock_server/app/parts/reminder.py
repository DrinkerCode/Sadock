from __future__ import annotations

from datetime import timedelta
from typing import Any

from app.core.time_utils import now_local, parse_datetime, to_utc_iso
from app.parts.base import Part
from app.storage.local_store import LocalStore


class ReminderPart(Part):
    name = "reminder"
    description = "Reminders, alarms and countdowns."
    version = "0.2.0"

    def __init__(self, store: LocalStore) -> None:
        self.store = store

    async def handle(self, payload: dict[str, Any]) -> dict[str, Any]:
        action = str(payload.get("action") or "list").lower()
        if action == "list":
            return {"reminders": self.store.list_reminders(limit=30)}
        if action in ("create", "add"):
            title = str(payload.get("title") or payload.get("text") or "").strip()
            if not title:
                return {"error": "reminder text is required"}
            due = parse_datetime(payload.get("due_at") or payload.get("when"))
            if due is None:
                due = now_local() + timedelta(minutes=20)
            reminder = self.store.create_reminder(
                title=title,
                due_at=to_utc_iso(due),
                channel=str(payload.get("channel") or "notification"),
                payload=payload.get("payload"),
            )
            return {"created": reminder}
        if action == "mark":
            self.store.mark_reminder_status(int(payload.get("id", 0)), "done")
            return {"updated": True}
        if action == "delete":
            self.store.delete_reminder(int(payload.get("id", 0)))
            return {"deleted": True}
        if action == "due":
            return {"reminders": self.store.due_reminders(now_local().isoformat())}
        return {"error": f"unknown reminder action: {action}"}
