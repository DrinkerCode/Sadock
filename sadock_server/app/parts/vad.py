from __future__ import annotations

from datetime import datetime
from typing import Any

from app.core.config import Settings
from app.core.time_utils import now_local
from app.parts.base import Part
from app.storage.local_store import LocalStore


class VadPart(Part):
    name = "vad"
    description = "Voice activity detection state from the mobile microphone."
    version = "0.2.0"

    def __init__(self, store: LocalStore, settings: Settings | None = None) -> None:
        self.store = store
        self.settings = settings
        self.state = "idle"
        self.silence_started_at: datetime | None = None

    async def handle(self, payload: dict[str, Any]) -> dict[str, Any]:
        try:
            level = float(payload.get("level") or 0)
        except (TypeError, ValueError):
            level = 0.0
        listening = bool(payload.get("listening", False))
        text = str(payload.get("text") or "").strip()
        threshold = float(
            payload.get("threshold")
            or self.store.get_kv("vad_threshold")
            or getattr(self.settings, "vad_threshold", 0.08)
            or 0.08
        )
        endpoint_ms = int(
            payload.get("endpoint_ms")
            or self.store.get_kv("vad_endpoint_ms")
            or getattr(self.settings, "vad_endpoint_ms", 1200)
            or 1200
        )
        active = listening or level >= threshold or bool(text)
        now = now_local()
        if active:
            self.store.set_kv("last_voice_activity", now.isoformat())
            self.store.set_kv("proactive_sent:idle", "0")
        self.store.set_kv("last_vad_level", f"{level:.2f}")

        event: str | None = None
        if active:
            self.silence_started_at = None
            if self.state in ("idle", "voice_end"):
                self.state = "voice_start"
                event = "voice_start"
        else:
            if self.state in ("voice_start", "voice_end"):
                if self.silence_started_at is None:
                    self.silence_started_at = now
                elif (now - self.silence_started_at).total_seconds() * 1000 >= endpoint_ms:
                    self.state = "voice_end"
                    event = "voice_end"
                    self.silence_started_at = None
            else:
                self.silence_started_at = None

        result: dict[str, Any] = {
            "state": self.state,
            "active": active,
            "level": level,
            "listening": listening,
            "text": text,
            "threshold": threshold,
            "endpoint_ms": endpoint_ms,
            "time": now.isoformat(),
        }
        if event:
            result["event"] = event
            result["event_time"] = now.isoformat()
        return {
            **result,
        }
