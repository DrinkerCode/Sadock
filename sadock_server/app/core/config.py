from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path


@dataclass(frozen=True)
class Settings:
    app_name: str = "sadock"
    version: str = "0.1.0"
    host: str = "127.0.0.1"
    port: int = 8765
    database_path: str = "data/sadock.db"
    deepseek_api_key: str = ""
    deepseek_base_url: str = "https://api.deepseek.com"
    deepseek_model: str = "deepseek-chat"
    tts_engine: str = "auto"
    tts_voice: str = "zh-CN-XiaoyiNeural"
    tts_piper_model: str = "zh_CN-chaowen-medium"
    tts_rate: str = "+0%"
    tts_volume: str = "+0%"
    tts_fallback_sapi: bool = False
    tts_openai_base_url: str = ""
    tts_openai_api_key: str = ""
    tts_openai_model: str = "tts-1"
    tts_openai_response_format: str = "mp3"
    asr_engine: str = "faster-whisper"
    asr_model: str = "small"
    dashscope_api_key: str = ""
    dashscope_workspace_id: str = ""
    dashscope_region: str = "cn-beijing"
    dashscope_asr_model: str = "qwen-audio-3.0-asr-flash-streaming"
    dashscope_asr_timeout: float = 120.0
    vad_threshold: float = 0.08
    vad_endpoint_ms: int = 1200
    memory_sink_after: int = 30
    weather_latitude: float = 31.2304
    weather_longitude: float = 121.4737
    proactive_enabled: bool = True

    @classmethod
    def from_env(cls) -> "Settings":
        return cls(
            host=os.getenv("SADOCK_HOST", "127.0.0.1"),
            port=int(os.getenv("SADOCK_PORT", "8765")),
            database_path=os.getenv("SADOCK_DB_PATH", "data/sadock.db"),
            deepseek_api_key=os.getenv("DEEPSEEK_API_KEY", "").strip(),
            deepseek_base_url=os.getenv(
                "DEEPSEEK_BASE_URL", "https://api.deepseek.com"
            ).rstrip("/"),
            deepseek_model=os.getenv("DEEPSEEK_MODEL", "deepseek-chat"),
            tts_engine=os.getenv("SADOCK_TTS_ENGINE", "auto").lower().strip(),
            tts_voice=os.getenv("SADOCK_TTS_VOICE", "zh-CN-XiaoyiNeural"),
            tts_piper_model=os.getenv(
                "SADOCK_TTS_PIPER_MODEL", "zh_CN-chaowen-medium"
            ),
            tts_rate=os.getenv("SADOCK_TTS_RATE", "+0%"),
            tts_volume=os.getenv("SADOCK_TTS_VOLUME", "+0%"),
            tts_fallback_sapi=(os.getenv("SADOCK_TTS_FALLBACK_SAPI", "0") or "0")
            .strip()
            not in ("0", "false", "no"),
            tts_openai_base_url=os.getenv(
                "SADOCK_TTS_OPENAI_BASE_URL", ""
            ).strip(),
            tts_openai_api_key=os.getenv(
                "SADOCK_TTS_OPENAI_API_KEY", ""
            ).strip(),
            tts_openai_model=os.getenv(
                "SADOCK_TTS_OPENAI_MODEL", "tts-1"
            ).strip(),
            tts_openai_response_format=os.getenv(
                "SADOCK_TTS_OPENAI_RESPONSE_FORMAT", "mp3"
            ).lower().strip(),
            asr_engine=os.getenv("SADOCK_ASR_ENGINE", "faster-whisper"),
            asr_model=os.getenv("SADOCK_ASR_MODEL", "small"),
            dashscope_api_key=os.getenv("SADOCK_DASHSCOPE_API_KEY", "").strip(),
            dashscope_workspace_id=os.getenv(
                "SADOCK_DASHSCOPE_WORKSPACE_ID", ""
            ).strip(),
            dashscope_region=os.getenv(
                "SADOCK_DASHSCOPE_REGION", "cn-beijing"
            ).strip(),
            dashscope_asr_model=os.getenv(
                "SADOCK_DASHSCOPE_MODEL", "qwen-audio-3.0-asr-flash-streaming"
            ).strip(),
            dashscope_asr_timeout=float(
                os.getenv("SADOCK_DASHSCOPE_ASR_TIMEOUT", "120")
            ),
            vad_threshold=float(os.getenv("SADOCK_VAD_THRESHOLD", "0.08")),
            vad_endpoint_ms=int(os.getenv("SADOCK_VAD_ENDPOINT_MS", "1200")),
            memory_sink_after=int(os.getenv("SADOCK_MEMORY_SINK_AFTER", "30")),
            weather_latitude=float(os.getenv("SADOCK_WEATHER_LAT", "31.2304")),
            weather_longitude=float(os.getenv("SADOCK_WEATHER_LON", "121.4737")),
            proactive_enabled=(os.getenv("SADOCK_PROACTIVE", "1") or "1").strip()
            not in ("0", "false", "no"),
        )

    @classmethod
    def reload_from_env(cls) -> "Settings":
        return cls.from_env()

    @property
    def resolved_database_path(self) -> Path:
        path = Path(self.database_path)
        if not path.is_absolute():
            path = Path(__file__).resolve().parents[2] / path
        return path

    @property
    def dashscope_configured(self) -> bool:
        return bool(self.dashscope_api_key)

    @property
    def tts_openai_configured(self) -> bool:
        return bool(self.tts_openai_base_url)
