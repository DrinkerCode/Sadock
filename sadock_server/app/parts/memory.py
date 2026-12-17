from __future__ import annotations

from typing import Any

from app.core.time_utils import now_local
from app.parts.base import Part
from app.services.deepseek import DeepSeekClient
from app.storage.local_store import LocalStore


class MemoryPart(Part):
    name = "memory"
    description = "Long-term memory: summarize, store and search."
    version = "0.2.0"

    def __init__(self, store: LocalStore, client: DeepSeekClient | None = None) -> None:
        self.store = store
        self.client = client

    async def handle(self, payload: dict[str, Any]) -> dict[str, Any]:
        action = str(payload.get("action") or "list").lower()
        if action == "list":
            return {"memories": self.store.list_memories(limit=50)}
        if action == "search":
            keyword = str(payload.get("text") or payload.get("keyword") or "").strip()
            memories = self.store.search_memories(keyword, limit=10) if keyword else []
            return {"memories": memories, "count": len(memories)}
        if action == "add":
            summary = str(payload.get("summary") or payload.get("text") or "").strip()
            if not summary:
                return {"error": "memory content is required"}
            memory = self.store.add_memory(
                summary=summary,
                importance=float(payload.get("importance") or 0.6),
            )
            return {"created": memory}
        if action == "summarize":
            content = str(payload.get("content") or payload.get("text") or "").strip()
            if not content:
                return {"error": "content is required"}
            summary = await self._summarize(content)
            memory = self.store.add_memory(
                summary=summary,
                importance=float(payload.get("importance") or 0.7),
            )
            return {"created": memory, "summary": summary}
        if action == "sink":
            return await self._sink(payload)
        return {"error": f"unknown memory action: {action}"}

    async def _sink(self, payload: dict[str, Any]) -> dict[str, Any]:
        force = bool(payload.get("force"))
        latest_id = self.store.max_message_id()
        last_sink_id = int(self.store.get_kv("last_memory_sink_id") or 0)
        if latest_id <= last_sink_id and not force:
            return {"sunk": False, "reason": "no_new_messages", "latest_message_id": latest_id}
        messages = self.store.list_messages(limit=8)
        if not messages:
            return {"sunk": False, "reason": "empty_conversation"}
        content = "\n".join(
            f"{item['role']}: {item['content']}" for item in messages
        )
        summary = await self._summarize(content)
        memory = self.store.add_memory(
            summary=summary,
            importance=float(payload.get("importance") or 0.55),
        )
        self.store.set_kv("last_memory_sink_id", str(latest_id))
        self.store.set_kv("last_memory_sink_at", now_local().isoformat())
        return {
            "sunk": True,
            "created": memory,
            "summary": summary,
            "messages": len(messages),
            "latest_message_id": latest_id,
        }

    async def _summarize(self, content: str) -> str:
        if self.client and self.client.settings.deepseek_api_key:
            reply, _ = await self.client.chat(
                "请用一句中文总结以下内容，保留关键人物、时间、地点和待办：\n" + content
            )
            return reply.strip()
        if len(content) <= 80:
            return content
        return content[:70].rsplit("，", 1)[0] + "……"
