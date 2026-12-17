from __future__ import annotations

from typing import Any

from app.core.time_utils import parse_datetime, to_utc_iso
from app.parts.base import Part
from app.storage.local_store import LocalStore


class TaskPart(Part):
    name = "task"
    description = "Todo and task management."
    version = "0.2.0"

    def __init__(self, store: LocalStore) -> None:
        self.store = store

    async def handle(self, payload: dict[str, Any]) -> dict[str, Any]:
        action = str(payload.get("action") or "list").lower()
        if action == "list":
            return {"todos": self.store.list_todos(limit=50)}
        if action in ("add", "create"):
            title = str(payload.get("title") or payload.get("text") or "").strip()
            if not title:
                return {"error": "todo title is required"}
            due = parse_datetime(payload.get("due_at") or payload.get("when"))
            todo = self.store.add_todo(title, to_utc_iso(due) if due else None)
            return {"created": todo}
        if action == "toggle":
            self.store.toggle_todo(int(payload.get("id", 0)))
            return {"updated": True}
        if action == "delete":
            self.store.delete_todo(int(payload.get("id", 0)))
            return {"deleted": True}
        return {"error": f"unknown task action: {action}"}
