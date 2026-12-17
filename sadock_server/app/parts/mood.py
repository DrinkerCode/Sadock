from __future__ import annotations

from typing import Any

from app.parts.base import Part
from app.storage.local_store import LocalStore


class MoodPart(Part):
    name = "mood"
    description = "Mood tracking and review."
    version = "0.2.0"

    def __init__(self, store: LocalStore) -> None:
        self.store = store

    async def handle(self, payload: dict[str, Any]) -> dict[str, Any]:
        action = str(payload.get("action") or "list").lower()
        if action == "list":
            moods = self.store.list_moods(limit=30)
            average = sum(item["score"] for item in moods) / len(moods) if moods else 0
            return {"moods": moods, "average": round(average, 1)}
        if action in ("add", "record"):
            score = int(payload.get("score") or 5)
            mood = self.store.add_mood(score=score, note=payload.get("note") or payload.get("text"))
            return {"created": mood}
        return {"error": f"unknown mood action: {action}"}
