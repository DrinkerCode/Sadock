from __future__ import annotations

from typing import Any

from app.parts.base import Part
from app.services.weather import WeatherService


class WeatherPart(Part):
    name = "weather"
    description = "Weather query with local fallback."
    version = "0.2.0"

    def __init__(self, service: WeatherService) -> None:
        self.service = service

    async def handle(self, payload: dict[str, Any]) -> dict[str, Any]:
        result = await self.service.get(
            payload.get("latitude"),
            payload.get("longitude"),
        )
        return {"weather": result, "query": payload.get("text", "")}
