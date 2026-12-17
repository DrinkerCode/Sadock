from __future__ import annotations

import asyncio
import httpx
import os
import re
import time
from pathlib import Path
from typing import Any

from app.core.config import Settings


class TTSService:
    """TTS with optional OpenAI Edge TTS API, local Piper, and Edge fallback."""

    OPENAI_EDGE_ENGINES = {
        "openai-edge-tts",
        "openai-edge",
        "edge-api",
        "edge-openai",
        "openai-edge-api",
    }

    def __init__(self, settings: Settings, output_dir: Path, url_prefix: str = "/audio/tts") -> None:
        self.settings = settings
        self.output_dir = output_dir
        self.url_prefix = url_prefix
        self.piper_dir = self.output_dir.parent / "piper"
        self.output_dir.mkdir(parents=True, exist_ok=True)

    async def synthesize(
        self,
        text: str,
        *,
        voice: str | None = None,
        rate: str | None = None,
        volume: str | None = None,
    ) -> dict[str, Any]:
        text = self.clean_text(text).strip()
        if not text:
            return {"text": "", "audio_url": None, "engine": "none"}

        engine = (self.settings.tts_engine or "auto").lower().strip()
        piper_result: dict[str, Any] | None = None
        edge_error: str | None = None
        openai_edge_error: str | None = None
        openai_edge_engine = engine in self.OPENAI_EDGE_ENGINES

        if openai_edge_engine or (
            engine == "auto" and self.settings.tts_openai_configured
        ):
            openai_edge_result = await self._synthesize_openai_edge(
                text, voice, rate, volume
            )
            if openai_edge_result is not None and openai_edge_result.get("audio_url"):
                return openai_edge_result
            openai_edge_error = (
                (openai_edge_result or {}).get("error")
                or "OpenAI Edge TTS is unavailable"
            )
            if openai_edge_engine:
                if self.settings.tts_fallback_sapi:
                    fallback = await self._synthesize_windows_sapi(
                        text, rate, volume
                    )
                    if fallback is not None:
                        return fallback
                return {
                    "text": text,
                    "audio_url": None,
                    "engine": "text",
                    "error": openai_edge_error,
                }

        if engine in ("auto", "piper", "local", "offline"):
            piper_result = await self._synthesize_piper(text, rate, volume)
            if piper_result is not None and piper_result.get("audio_url"):
                return piper_result
            if engine in ("piper", "local", "offline"):
                error = (piper_result or {}).get("error") or "local Piper model is not available"
                return {
                    "text": text,
                    "audio_url": None,
                    "engine": "text",
                    "error": error,
                }

        if engine in ("auto", "edge-tts", "edge"):
            edge_result = await self._synthesize_edge(text, voice, rate, volume)
            if edge_result is not None and edge_result.get("audio_url"):
                return edge_result
            edge_error = (edge_result or {}).get("error") or "Edge TTS is unavailable"

        if self.settings.tts_fallback_sapi:
            fallback = await self._synthesize_windows_sapi(text, rate, volume)
            if fallback is not None:
                return fallback

        errors = [
            error
            for error in (
                (piper_result or {}).get("error") if piper_result else None,
                edge_error,
                openai_edge_error,
            )
            if error
        ]
        return {
            "text": text,
            "audio_url": None,
            "engine": "text",
            "error": "; ".join(errors) if errors else "TTS synthesis failed",
        }

    async def _synthesize_openai_edge(
        self,
        text: str,
        voice: str | None,
        rate: str | None,
        volume: str | None,
    ) -> dict[str, Any] | None:
        base_url = (self.settings.tts_openai_base_url or "").strip().rstrip("/")
        if not base_url:
            return {
                "text": text,
                "audio_url": None,
                "engine": "text",
                "error": "OpenAI Edge TTS base URL is not configured",
            }
        endpoint = (
            f"{base_url}/audio/speech"
            if base_url.endswith("/v1")
            else f"{base_url}/v1/audio/speech"
        )
        response_format = (
            self.settings.tts_openai_response_format or "mp3"
        ).lower().strip()
        if response_format not in {"mp3", "opus", "aac", "flac", "wav", "pcm"}:
            response_format = "mp3"
        payload = {
            "model": self.settings.tts_openai_model or "tts-1",
            "input": text,
            "voice": voice or self.settings.tts_voice,
            "response_format": response_format,
            "speed": self._parse_speed(rate or self.settings.tts_rate),
        }
        headers = {"Content-Type": "application/json"}
        if self.settings.tts_openai_api_key:
            headers["Authorization"] = (
                f"Bearer {self.settings.tts_openai_api_key}"
            )
        try:
            async with httpx.AsyncClient(timeout=60.0) as client:
                response = await client.post(
                    endpoint,
                    json=payload,
                    headers=headers,
                )
            if response.status_code != 200:
                detail = response.text[:200] or response.reason_phrase
                return {
                    "text": text,
                    "audio_url": None,
                    "engine": "text",
                    "error": f"OpenAI Edge TTS HTTP {response.status_code}: {detail}",
                }
            if not response.content:
                return {
                    "text": text,
                    "audio_url": None,
                    "engine": "text",
                    "error": "OpenAI Edge TTS returned empty audio",
                }
            filename = f"tts_{asyncio.get_running_loop().time():.3f}.{response_format}"
            target = self.output_dir / filename
            target.write_bytes(response.content)
            return {
                "text": text,
                "audio_url": f"{self.url_prefix}/{filename}",
                "engine": "openai-edge-tts",
            }
        except Exception as exc:
            return {
                "text": text,
                "audio_url": None,
                "engine": "text",
                "error": str(exc),
            }

    async def _synthesize_edge(
        self,
        text: str,
        voice: str | None,
        rate: str | None,
        volume: str | None,
    ) -> dict[str, Any] | None:
        try:
            import edge_tts
        except ImportError:
            return {"text": text, "audio_url": None, "engine": "text", "error": "edge-tts is not installed"}
        try:
            communicate = edge_tts.Communicate(
                text,
                voice=voice or self.settings.tts_voice,
                rate=rate or self.settings.tts_rate,
                volume=volume or self.settings.tts_volume,
            )
        except TypeError:
            communicate = edge_tts.Communicate(
                text,
                voice=voice or self.settings.tts_voice,
                rate=rate or self.settings.tts_rate,
            )
        try:
            filename = f"tts_{asyncio.get_running_loop().time():.3f}.mp3"
            target = self.output_dir / filename
            await communicate.save(str(target))
            return {
                "text": text,
                "audio_url": f"{self.url_prefix}/{filename}",
                "engine": "edge-tts",
            }
        except Exception as exc:
            return {"text": text, "audio_url": None, "engine": "text", "error": str(exc)}

    @property
    def _piper_model(self) -> Path | None:
        if not self.piper_dir.exists():
            return None
        candidates = sorted(self.piper_dir.rglob("*.onnx"))
        if not candidates:
            return None
        configured = f"{self.settings.tts_piper_model}.onnx"
        for candidate in candidates:
            if candidate.name == configured:
                return candidate
        return candidates[0]

    async def _synthesize_piper(
        self,
        text: str,
        rate: str | None,
        volume: str | None,
    ) -> dict[str, Any] | None:
        model = self._piper_model
        if model is None:
            return None
        try:
            import wave

            import sentence_stream  # noqa: F401
            from g2pw import G2PWConverter  # noqa: F401
            from piper import PiperVoice
            from piper.config import SynthesisConfig
        except ImportError:
            return None

        def build() -> dict[str, Any] | None:
            try:
                os.environ.setdefault("HF_ENDPOINT", "https://hf-mirror.com")
                os.environ.setdefault("HF_HUB_OFFLINE", "1")
                filename = f"tts_{time.time():.3f}.wav"
                target = self.output_dir / filename
                voice = PiperVoice.load(
                    str(model),
                    download_dir=str(self.piper_dir),
                )
                with wave.open(str(target), "wb") as wav_file:
                    voice.synthesize_wav(
                        text,
                        wav_file,
                        syn_config=self._piper_synthesis_config(rate, volume),
                    )
                if not target.exists() or target.stat().st_size < 1024:
                    return None
                return {
                    "text": text,
                    "audio_url": f"{self.url_prefix}/{filename}",
                    "engine": "piper",
                }
            except Exception as exc:
                return {"text": text, "audio_url": None, "engine": "piper", "error": str(exc)}

        try:
            return await asyncio.to_thread(build)
        except Exception as exc:
            return {"text": text, "audio_url": None, "engine": "piper", "error": str(exc)}

    def _piper_synthesis_config(self, rate: str | None, volume: str | None):
        from piper.config import SynthesisConfig

        speed = self._parse_speed(rate)
        return SynthesisConfig(
            length_scale=1.0 / speed if speed > 0 else 1.0,
            volume=max(0.0, min(2.0, self._parse_volume(volume))),
        )

    @staticmethod
    def _parse_speed(rate: str | None) -> float:
        try:
            value = float(str(rate or "+0%").strip().replace("%", ""))
            return max(0.5, min(3.0, 1.0 + value / 100.0))
        except (TypeError, ValueError):
            return 1.0

    @staticmethod
    def _parse_volume(volume: str | None) -> float:
        try:
            value = float(str(volume or "+0%").strip().replace("%", ""))
            return max(0.0, min(2.0, 1.0 + value / 100.0))
        except (TypeError, ValueError):
            return 1.0

    async def _synthesize_windows_sapi(
        self,
        text: str,
        rate: str | None,
        volume: str | None,
    ) -> dict[str, Any] | None:
        try:
            import win32com.client
            import pythoncom
        except ImportError:
            return None

        def build() -> dict[str, Any] | None:
            pythoncom.CoInitialize()
            stream = None
            try:
                filename = f"tts_{time.time():.3f}.wav"
                target = self.output_dir / filename
                voice = win32com.client.Dispatch("SAPI.SpVoice")
                stream = win32com.client.Dispatch("SAPI.SpFileStream")
                try:
                    for index in range(voice.GetVoices().Count):
                        token = voice.GetVoices().Item(index)
                        description = token.GetDescription()
                        if "Chinese" in description or "Huihui" in description:
                            voice.Voice = token
                            break
                except Exception:
                    pass
                try:
                    voice.Rate = max(-10, min(10, int(float(str(rate or "+0%").rstrip("%")) / 10)))
                except (TypeError, ValueError):
                    voice.Rate = 0
                try:
                    voice.Volume = max(0, min(100, int(float(str(volume or "+0%").rstrip("%")) + 100)))
                except (TypeError, ValueError):
                    voice.Volume = 100
                stream.Format.Type = 39
                stream.Open(str(target), 3)
                voice.AudioOutputStream = stream
                voice.Speak(text)
                stream.Close()
                if not target.exists() or target.stat().st_size < 1024:
                    return None
                return {
                    "text": text,
                    "audio_url": f"{self.url_prefix}/{filename}",
                    "engine": "windows-sapi",
                }
            except Exception:
                return None
            finally:
                if stream is not None:
                    try:
                        stream.Close()
                    except Exception:
                        pass
                pythoncom.CoUninitialize()

        try:
            return await asyncio.to_thread(build)
        except Exception:
            return None

    async def synthesize_segments(
        self,
        text: str,
        *,
        voice: str | None = None,
        rate: str | None = None,
        volume: str | None = None,
        max_length: int = 180,
    ) -> list[dict[str, Any]]:
        segments = self.split_text(self.clean_text(text), max_length=max_length)
        results = []
        for segment in segments:
            results.append(
                await self.synthesize(
                    segment,
                    voice=voice,
                    rate=rate,
                    volume=volume,
                )
            )
        return results

    @staticmethod
    def split_text(text: str, max_length: int = 180) -> list[str]:
        text = TTSService.clean_text(text).strip()
        if not text:
            return []
        if len(text) <= max_length:
            return [text]
        pieces = re.split(r"(?<=[。！？!?；;\n])", text)
        chunks: list[str] = []
        current = ""
        for piece in pieces:
            if not piece:
                continue
            if len(current) + len(piece) > max_length and current:
                chunks.append(current.strip())
                current = piece
            else:
                current += piece
            if len(current) >= max_length:
                chunks.append(current.strip())
                current = ""
        if current.strip():
            chunks.append(current.strip())
        if not chunks:
            chunks = [text]
        return chunks

    @staticmethod
    def clean_text(text: str) -> str:
        """Strip markdown and decorative symbols so TTS does not read them aloud."""
        if not text:
            return text
        cleaned = re.sub(r"```[\s\S]*?```", " ", text)
        cleaned = re.sub(r"`[^`]*`", " ", cleaned)
        cleaned = re.sub(r"\[([^\]]+)\]\([^)]*\)", r"\1", cleaned)
        cleaned = re.sub(r"(https?://|www\.)\S+", " ", cleaned)
        cleaned = re.sub(r"(?m)^[ \t]*[#>+\-]\s+", "", cleaned)
        cleaned = cleaned.replace("**", " ").replace("__", " ")
        cleaned = re.sub(r"[*_#>|\\\[\](){}]", " ", cleaned)
        cleaned = re.sub(r"[—–-]", " ", cleaned)
        cleaned = re.sub(r"[→←↑↓⇒⇐⇔]", " ", cleaned)
        cleaned = re.sub(r"(?:->|=>)", " ", cleaned)
        cleaned = re.sub(r"[•·◆◇●]", " ", cleaned)
        cleaned = re.sub(r"\s+", " ", cleaned)
        return cleaned.strip(" \t\r\n")
