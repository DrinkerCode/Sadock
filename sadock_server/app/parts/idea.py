from __future__ import annotations

from typing import Any

from app.parts.base import Part
from app.storage.local_store import LocalStore


class IdeaPart(Part):
    name = "idea"
    description = "Idea capture and organization."
    version = "0.2.0"

    def __init__(self, store: LocalStore) -> None:
        self.store = store

    async def handle(self, payload: dict[str, Any]) -> dict[str, Any]:
        action = str(payload.get("action") or "list").lower()
        if action == "list":
            return {"ideas": self.store.list_ideas(limit=50)}
        if action in ("add", "create"):
            title = str(payload.get("title") or payload.get("text") or "").strip()
            if not title:
                return {"error": "idea title is required"}
            idea = self.store.add_idea(
                title=title,
                note=payload.get("note"),
                tags=payload.get("tags"),
            )
            return {"created": idea}
        if action == "delete":
            self.store.delete_idea(int(payload.get("id", 0)))
            return {"deleted": True}
        return {"error": f"unknown idea action: {action}"}
