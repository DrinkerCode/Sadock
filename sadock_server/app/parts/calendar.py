from __future__ import annotations

from datetime import timedelta
from typing import Any

from app.core.time_utils import now_local, parse_datetime, to_utc_iso
from app.parts.base import Part
from app.storage.local_store import LocalStore


class CalendarPart(Part):
    name = "calendar"
    description = "Read and write calendar events."
    version = "0.2.0"

    def __init__(self, store: LocalStore) -> None:
        self.store = store

    async def handle(self, payload: dict[str, Any]) -> dict[str, Any]:
        action = str(payload.get("action") or "list").lower()
        if action in ("list", "today", "week", "upcoming"):
            now = now_local()
            events = self.store.upcoming_events(now.isoformat(), limit=20)
            return {"events": events, "count": len(events)}
        if action == "create":
            title = str(payload.get("title") or "").strip()
            if not title:
                return {"error": "title is required"}
            start_at = parse_datetime(payload.get("start_at") or payload.get("when"))
            if start_at is None:
                start_at = now_local() + timedelta(hours=1)
            end_at = parse_datetime(payload.get("end_at"))
            event = self.store.create_event(
                title=title,
                start_at=to_utc_iso(start_at),
                end_at=to_utc_iso(end_at) if end_at else None,
                location=payload.get("location"),
                note=payload.get("note"),
            )
            return {"created": event}
        if action == "delete":
            self.store.delete_event(int(payload.get("id", 0)))
            return {"deleted": True}
        if action == "search":
            keyword = str(payload.get("text") or payload.get("keyword") or "").strip()
            events = [
                event
                for event in self.store.list_events(limit=100)
                if not keyword or keyword in event.get("title", "")
            ]
            return {"events": events, "count": len(events)}
        return {"error": f"unknown calendar action: {action}"}
