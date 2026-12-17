from __future__ import annotations

import base64
import math
import os
import uuid
import wave
from pathlib import Path
from typing import Any

from app.core.config import Settings


class ASRService:
    """Local faster-whisper ASR with graceful fallback."""

    REQUIRED_MODEL_FILES = (
        "config.json",
        "model.bin",
        "tokenizer.json",
        "vocabulary.txt",
    )

    def __init__(self, settings: Settings, work_dir: Path) -> None:
        self.settings = settings
        self.work_dir = work_dir
        self.work_dir.mkdir(parents=True, exist_ok=True)
        self._model: Any = None
        self._model_error: str | None = None

    @property
    def available(self) -> bool:
        return self._load_model() is not None

    def _load_model(self) -> Any:
        if self._model is not None or self._model_error is not None:
            return self._model
        try:
            # 国内网络直接访问 Hugging Face 经常超时，默认走镜像并延长下载等待。
            os.environ.setdefault("HF_ENDPOINT", "https://hf-mirror.com")
            os.environ.setdefault("HF_HUB_DOWNLOAD_TIMEOUT", "120")
            from faster_whisper import WhisperModel

            local_dir = self.work_dir / self.settings.asr_model
            local_files = [
                name
                for name in self.REQUIRED_MODEL_FILES
                if (local_dir / name).is_file()
            ]
            model_ref = (
                str(local_dir)
                if len(local_files) == len(self.REQUIRED_MODEL_FILES)
                else self.settings.asr_model
            )
            self._model = WhisperModel(
                model_ref,
                device="cpu",
                compute_type="int8",
                download_root=str(self.work_dir),
            )
        except Exception as exc:  # pragma: no cover - depends on optional model
            self._model_error = str(exc)
            return None
        return self._model

    async def transcribe(
        self,
        audio: str | bytes | None = None,
        *,
        audio_path: str | None = None,
        pcm: bytes | None = None,
        sample_rate: int = 16000,
        context: str = "",
        hotwords: str | None = None,
        language: str = "zh",
    ) -> dict[str, Any]:
        model = self._load_model()
        if model is None:
            return {
                "text": "",
                "engine": "unavailable",
                "error": self._model_error or "faster-whisper not installed",
            }

        path = audio_path
        if path is None and pcm is not None:
            path = self._write_pcm_wav(pcm, sample_rate)
        if path is None and audio is not None:
            raw = base64.b64decode(audio) if isinstance(audio, str) else audio
            if raw.startswith(b"RIFF") or raw[:4] == b"RIFF":
                path = str(self.work_dir / f"input_{uuid.uuid4().hex}.wav")
                with open(path, "wb") as handle:
                    handle.write(raw)
            else:
                path = self._write_pcm_wav(raw, sample_rate)

        if not path or not os.path.exists(path):
            return {"text": "", "engine": self.settings.asr_engine, "error": "no audio"}

        prompt_parts = [part for part in (context.strip(), (hotwords or "").strip()) if part]
        initial_prompt = " ".join(prompt_parts) or None
        segments, info = model.transcribe(
            path,
            language=language,
            initial_prompt=initial_prompt,
            vad_filter=True,
            beam_size=5,
        )
        segment_list = list(segments)
        text = "".join(segment.text for segment in segment_list).strip()
        weighted_logprob = 0.0
        total_duration = 0.0
        for segment in segment_list:
            duration = max(float(getattr(segment, "duration", 0) or 0), 0.001)
            weighted_logprob += float(getattr(segment, "avg_logprob", -1) or -1) * duration
            total_duration += duration
        avg_logprob = (
            weighted_logprob / total_duration if segment_list and total_duration else -1.0
        )
        confidence = max(0.0, min(1.0, math.exp(max(avg_logprob, -4.0))))
        return {
            "text": text,
            "engine": self.settings.asr_engine,
            "language": getattr(info, "language", language),
            "duration": getattr(info, "duration", None),
            "confidence": round(confidence, 4),
            "avg_logprob": round(avg_logprob, 4),
            "segments": len(segment_list),
            "hotwords": hotwords,
        }

    def _write_pcm_wav(self, pcm: bytes, sample_rate: int) -> str:
        path = str(self.work_dir / f"pcm_{uuid.uuid4().hex}.wav")
        with wave.open(path, "wb") as handle:
            handle.setnchannels(1)
            handle.setsampwidth(2)
            handle.setframerate(sample_rate)
            handle.writeframes(pcm)
        return path
