from __future__ import annotations

from typing import Any

from app.parts.base import Part
from app.services.news import NewsService


class NewsPart(Part):
    name = "news"
    description = "News summary from RSS or local fallback."
    version = "0.2.0"

    def __init__(self, service: NewsService) -> None:
        self.service = service

    async def handle(self, payload: dict[str, Any]) -> dict[str, Any]:
        result = await self.service.get(
            query=str(payload.get("query") or payload.get("text") or ""),
            limit=int(payload.get("limit") or 5),
        )
        return {"news": result}
