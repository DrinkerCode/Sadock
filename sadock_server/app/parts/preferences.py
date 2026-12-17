from __future__ import annotations

from typing import Any

from app.parts.base import Part
from app.storage.local_store import LocalStore


DEFAULTS = {
    "wake_word": "嘿萨多克",
    "tts_voice": "zh-CN-XiaoyiNeural",
    "tts_rate": "+0%",
    "tts_volume": "+0%",
    "proactive_enabled": "1",
    "proactive_frequency": "normal",
    "cloud_asr": "1",
    "confirmation_high_risk": "1",
    "privacy_mode": "1",
    "vad_threshold": "0.08",
    "vad_endpoint_ms": "1200",
    "memory_sink_after": "30",
    "idle_threshold_minutes": "15",
}


class PreferencesPart(Part):
    name = "preferences"
    description = "User preferences and privacy switches."
    version = "0.2.0"

    def __init__(self, store: LocalStore) -> None:
        self.store = store

    async def handle(self, payload: dict[str, Any]) -> dict[str, Any]:
        self._migrate_legacy_voice()
        action = str(payload.get("action") or "get").lower()
        if action == "get":
            preferences = {
                key: self.store.get_kv(key) or value for key, value in DEFAULTS.items()
            }
            return {"preferences": preferences}
        if action == "set":
            updated = {}
            for key in DEFAULTS:
                if key in payload:
                    self.store.set_kv(key, str(payload[key]))
                    updated[key] = payload[key]
            return {"updated": updated}
        return {"error": f"unknown preferences action: {action}"}

    def _migrate_legacy_voice(self) -> None:
        """Write the default voice only when none exists; keep user choice."""
        if self.store.get_kv("tts_voice_migrated") == "1":
            return
        if not self.store.get_kv("tts_voice"):
            self.store.set_kv("tts_voice", DEFAULTS["tts_voice"])
        self.store.set_kv("tts_voice_migrated", "1")
