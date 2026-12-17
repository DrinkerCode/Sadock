from __future__ import annotations

from typing import Any

from pydantic import BaseModel, Field


class ChatRequest(BaseModel):
    text: str = Field(min_length=1, max_length=4000)
    history: list[dict[str, str]] = Field(default_factory=list)


class PartRequest(BaseModel):
    payload: dict[str, Any] = Field(default_factory=dict)


class TTSRequest(BaseModel):
    text: str = Field(min_length=1, max_length=4000)
    voice: str | None = None
    rate: str | None = None
    volume: str | None = None


class ASRRequest(BaseModel):
    audio: str | None = None
    audio_path: str | None = None
    text: str | None = None
    pcm: str | None = None
    sample_rate: int = 16000
    hotwords: str | None = None
