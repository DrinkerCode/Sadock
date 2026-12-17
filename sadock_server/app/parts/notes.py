from __future__ import annotations

from typing import Any

from app.parts.base import Part
from app.storage.local_store import LocalStore


class NotesPart(Part):
    name = "notes"
    description = "Voice memos and notes."
    version = "0.2.0"

    def __init__(self, store: LocalStore) -> None:
        self.store = store

    async def handle(self, payload: dict[str, Any]) -> dict[str, Any]:
        action = str(payload.get("action") or "list").lower()
        if action == "list":
            return {"notes": self.store.list_notes(limit=50)}
        if action in ("create", "add"):
            title = str(payload.get("title") or "").strip()
            content = str(payload.get("content") or payload.get("text") or "").strip()
            if not title and not content:
                return {"error": "note content is required"}
            if not title:
                title = content[:18] or "未命名备忘"
            note = self.store.create_note(
                title=title,
                content=content,
                tags=payload.get("tags"),
                pinned=bool(payload.get("pinned")),
            )
            return {"created": note}
        if action == "search":
            keyword = str(payload.get("keyword") or payload.get("text") or "").strip()
            notes = [
                note
                for note in self.store.list_notes(limit=200)
                if not keyword
                or keyword in note.get("title", "")
                or keyword in note.get("content", "")
            ]
            return {"notes": notes, "count": len(notes)}
        if action == "update":
            self.store.update_note(int(payload.get("id", 0)), str(payload.get("content", "")))
            return {"updated": True}
        if action == "delete":
            self.store.delete_note(int(payload.get("id", 0)))
            return {"deleted": True}
        return {"error": f"unknown notes action: {action}"}
