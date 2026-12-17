from __future__ import annotations

import base64
from typing import Any

from app.core.config import Settings
from app.parts.base import Part
from app.services.asr import ASRService
from app.services.dashscope_asr import DashScopeASRService
from app.services.deepseek import DeepSeekClient
from app.services.tts import TTSService
from app.storage.local_store import LocalStore


CLOUD_ASR_ENGINES = {"qwen-asr-flash", "aliyun-asr", "dashscope"}


class VoicePart(Part):
    name = "voice"
    description = "ASR correction and TTS synthesis."
    version = "0.3.0"

    def __init__(
        self,
        settings: Settings,
        store: LocalStore,
        asr: ASRService,
        dashscope_asr: DashScopeASRService,
        tts: TTSService,
        client: DeepSeekClient,
    ) -> None:
        self.settings = settings
        self.store = store
        self.asr = asr
        self.dashscope_asr = dashscope_asr
        self.tts = tts
        self.client = client

    async def handle(self, payload: dict[str, Any]) -> dict[str, Any]:
        action = str(payload.get("action") or "tts").lower()
        if action == "tts":
            text = str(payload.get("text") or "").strip()
            if not text:
                return {"error": "text is required"}
            voice = (
                payload.get("voice")
                or self.store.get_kv("tts_voice")
                or self.settings.tts_voice
            )
            rate = (
                payload.get("rate")
                or self.store.get_kv("tts_rate")
                or self.settings.tts_rate
            )
            volume = (
                payload.get("volume")
                or self.store.get_kv("tts_volume")
                or self.settings.tts_volume
            )
            result = await self.tts.synthesize(
                text,
                voice=voice,
                rate=rate,
                volume=volume,
            )
            segments = None
            if len(text) > 180:
                segments = await self.tts.synthesize_segments(
                    text,
                    voice=voice,
                    rate=rate,
                    volume=volume,
                )
            return {"tts": result, "segments": segments}
        if action == "asr":
            audio = payload.get("audio")
            text = str(payload.get("text") or "").strip()
            context = self._context_for_asr()
            pcm: bytes | None = None
            if payload.get("pcm") is not None:
                raw_pcm = payload.get("pcm")
                pcm = base64.b64decode(raw_pcm) if isinstance(raw_pcm, str) else bytes(raw_pcm)
            if audio or payload.get("audio_path") or pcm is not None:
                asr_service = self._asr_service()
                result = await asr_service.transcribe(
                    audio,
                    audio_path=payload.get("audio_path"),
                    pcm=pcm,
                    sample_rate=int(payload.get("sample_rate") or 16000),
                    context=context,
                    hotwords=payload.get("hotwords"),
                )
                raw_text = result.get("text", "")
            else:
                raw_text = text
                result = {"engine": "system", "text": raw_text}
            corrected = await self._correct(raw_text) if raw_text else ""
            if corrected:
                self.store.set_kv("last_asr", corrected)
            confidence = result.get("confidence")
            low_confidence = (
                isinstance(confidence, (int, float))
                and confidence >= 0
                and confidence < 0.35
                and bool(raw_text)
            )
            return {
                "asr": result,
                "corrected": corrected or raw_text,
                "raw": raw_text,
                "low_confidence": low_confidence,
            }
        if action == "settings":
            return {
                "engine": self.settings.asr_engine,
                "model": self.settings.asr_model,
                "effective_engine": self._asr_engine_name(),
                "cloud_asr": self.store.get_kv("cloud_asr"),
                "dashscope_configured": self.settings.dashscope_configured,
                "dashscope_model": self.settings.dashscope_asr_model,
                "dashscope_region": self.settings.dashscope_region,
                "tts_engine": self.settings.tts_engine,
                "tts_piper_model": self.settings.tts_piper_model,
                "voice": self.settings.tts_voice,
                "rate": self.settings.tts_rate,
                "volume": self.settings.tts_volume,
                "tts_openai_configured": self.settings.tts_openai_configured,
                "tts_openai_model": self.settings.tts_openai_model,
                "tts_openai_response_format": self.settings.tts_openai_response_format,
                "vad_threshold": self.settings.vad_threshold,
                "vad_endpoint_ms": self.settings.vad_endpoint_ms,
                "memory_sink_after": self.settings.memory_sink_after,
                "store_voice": self.store.get_kv("tts_voice"),
                "store_rate": self.store.get_kv("tts_rate"),
                "store_volume": self.store.get_kv("tts_volume"),
            }
        return {"error": f"unknown voice action: {action}"}

    def _asr_engine_name(self) -> str:
        cloud_pref = self.store.get_kv("cloud_asr")
        if cloud_pref == "1":
            return "qwen-asr-flash"
        if cloud_pref == "0":
            return (
                self.settings.asr_engine
                if self.settings.asr_engine.lower() not in CLOUD_ASR_ENGINES
                else "faster-whisper"
            )
        if self.settings.asr_engine.lower() in CLOUD_ASR_ENGINES:
            return "qwen-asr-flash"
        return self.settings.asr_engine

    def _asr_service(self) -> ASRService | DashScopeASRService:
        return self.dashscope_asr if self._asr_engine_name() == "qwen-asr-flash" else self.asr

    def _context_for_asr(self) -> str:
        events = self.store.upcoming_events("", limit=2)
        notes = self.store.list_notes(limit=2)
        memories = self.store.list_memories(limit=2)
        contacts = self.store.list_contacts(limit=5)
        addresses = self.store.list_addresses()
        parts = (
            [item.get("title", "") for item in events]
            + [item.get("content", "")[:40] for item in notes]
            + [item.get("summary", "")[:40] for item in memories]
            + [item.get("name", "") for item in contacts]
            + [item.get("label", "") for item in addresses]
            + [item.get("detail", "")[:30] for item in addresses]
        )
        return " ".join(part for part in parts if part)

    async def _correct(self, text: str) -> str:
        if not text or not self.client.settings.deepseek_api_key:
            return text
        try:
            reply, _ = await self.client.chat(
                "你是中文语音识别纠错助手。只修正同音字、漏字、标点，不改变意思，"
                "直接输出修正后的文本：\n" + text
            )
            return reply.strip()
        except Exception:
            return text
