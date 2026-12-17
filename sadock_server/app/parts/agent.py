from __future__ import annotations

from typing import Any

from app.parts.base import Part
from app.parts.manager import PartManager


class AgentPart(Part):
    name = "agent"
    description = "Multi-step scenario orchestrator."
    version = "0.2.0"

    def __init__(self, parts: PartManager) -> None:
        self.parts = parts

    async def handle(self, payload: dict[str, Any]) -> dict[str, Any]:
        steps = payload.get("steps") or payload.get("plan") or []
        results = []
        for step in steps:
            name = step.get("part") or step.get("name")
            if not name:
                continue
            try:
                results.append(
                    {
                        "part": name,
                        "result": await self.parts.handle(name, step.get("payload", {})),
                    }
                )
            except Exception as exc:
                results.append({"part": name, "error": str(exc)})
        return {"results": results, "steps": len(steps), "completed": len(results)}
