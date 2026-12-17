from __future__ import annotations

import asyncio
import base64
import json
import logging
import re
import uuid
from pathlib import Path
from typing import Any

import websockets

from app.core.config import Settings

logger = logging.getLogger("sadock.dashscope_asr")

AUDIO_CHUNK_BYTES = 3200
CLOUD_ENGINE = "qwen-asr-flash"


class DashScopeASRError(RuntimeError):
    pass


class DashScopeASRService:
    """Qwen-Audio realtime ASR via the DashScope WebSocket API."""

    def __init__(self, settings: Settings, work_dir: Path) -> None:
        self.settings = settings
        self.work_dir = work_dir
        self.work_dir.mkdir(parents=True, exist_ok=True)

    @property
    def configured(self) -> bool:
        return bool(self.settings.dashscope_api_key)

    @property
    def endpoint(self) -> str:
        workspace = self.settings.dashscope_workspace_id.strip()
        region = (self.settings.dashscope_region or "cn-beijing").strip().lower()
        if workspace:
            host = f"{workspace}.{region}.maas.aliyuncs.com"
        elif region == "ap-southeast-1":
            host = "dashscope-intl.aliyuncs.com"
        else:
            host = "dashscope.aliyuncs.com"
        return f"wss://{host}/api-ws/v1/inference"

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
        if not self.configured:
            return {
                "text": "",
                "engine": CLOUD_ENGINE,
                "error": "missing DashScope API key (SADOCK_DASHSCOPE_API_KEY)",
            }

        try:
            audio_format, raw = self._prepare_audio(
                audio,
                audio_path=audio_path,
                pcm=pcm,
            )
        except DashScopeASRError as exc:
            return self._error(str(exc))

        task_id = str(uuid.uuid4())
        run_task = {
            "header": {
                "action": "run-task",
                "task_id": task_id,
                "streaming": "duplex",
            },
            "payload": {
                "task_group": "audio",
                "task": "asr",
                "function": "recognition",
                "model": self.settings.dashscope_asr_model,
                "parameters": {
                    "format": audio_format,
                    "sample_rate": int(sample_rate),
                },
                "input": {},
            },
        }
        parameters = run_task["payload"]["parameters"]
        if language and language != "auto":
            parameters["language_hints"] = [language]

        vocabulary = self._vocabulary(hotwords)
        if vocabulary:
            parameters["vocabulary"] = vocabulary

        dialogue_context = self._context_messages(context)
        if dialogue_context:
            run_task["payload"]["input"]["context"] = dialogue_context

        finish_task = {
            "header": {
                "action": "finish-task",
                "task_id": task_id,
                "streaming": "duplex",
            },
            "payload": {"input": {}},
        }

        headers = {
            "Authorization": f"Bearer {self.settings.dashscope_api_key}",
            "User-Agent": "sadock-local-gateway/0.1",
        }
        if self.settings.dashscope_workspace_id.strip():
            headers["X-DashScope-WorkSpace"] = (
                self.settings.dashscope_workspace_id.strip()
            )

        try:
            async with websockets.connect(
                self.endpoint,
                additional_headers=headers,
                open_timeout=15,
                max_size=4 * 1024 * 1024,
            ) as websocket:
                await websocket.send(json.dumps(run_task, ensure_ascii=False))
                await self._wait_until_started(
                    websocket,
                    task_id,
                    timeout=self.settings.dashscope_asr_timeout,
                )
                for index in range(0, len(raw), AUDIO_CHUNK_BYTES):
                    await websocket.send(raw[index : index + AUDIO_CHUNK_BYTES])
                await websocket.send(json.dumps(finish_task, ensure_ascii=False))
                final_sentences, partial, duration = await self._collect_results(
                    websocket,
                    task_id,
                    timeout=self.settings.dashscope_asr_timeout,
                )
        except (websockets.exceptions.WebSocketException, TimeoutError) as exc:
            return self._error(f"DashScope WebSocket error: {exc}")
        except DashScopeASRError as exc:
            return self._error(str(exc))
        except Exception as exc:  # pragma: no cover - defensive network handling
            return self._error(str(exc))

        text = "".join(final_sentences).strip() or partial
        return {
            "text": text,
            "engine": CLOUD_ENGINE,
            "model": self.settings.dashscope_asr_model,
            "language": language,
            "duration": duration,
            "confidence": None,
            "avg_logprob": None,
            "segments": len(final_sentences),
            "hotwords": hotwords,
        }

    def _prepare_audio(
        self,
        audio: str | bytes | None,
        *,
        audio_path: str | None,
        pcm: bytes | None,
    ) -> tuple[str, bytes]:
        if audio_path:
            try:
                raw = Path(audio_path).read_bytes()
            except OSError as exc:
                raise DashScopeASRError(f"audio file not found: {audio_path}") from exc
        elif pcm is not None:
            raw = bytes(pcm)
        elif audio is not None:
            raw = base64.b64decode(audio) if isinstance(audio, str) else bytes(audio)
        else:
            raise DashScopeASRError("no audio")
        if raw.startswith(b"RIFF") and raw[8:12] == b"WAVE":
            return "wav", raw
        return "pcm", raw

    def _vocabulary(self, hotwords: str | None) -> dict[str, int]:
        if not hotwords:
            return {}
        words = [
            item
            for item in re.split(r"[\s,，。;；、]+", hotwords.strip())
            if len(item) >= 2
        ]
        unique_words = list(dict.fromkeys(words))[:30]
        return {word: 5 for word in unique_words}

    def _context_messages(self, context: str) -> list[dict[str, Any]]:
        text = (context or "").strip()
        if not text:
            return []
        return [
            {
                "role": "user",
                "content": [{"type": "input_text", "text": text[:400]}],
            }
        ]

    async def _wait_until_started(
        self,
        websocket: Any,
        task_id: str,
        *,
        timeout: float,
    ) -> None:
        while True:
            raw = await asyncio.wait_for(websocket.recv(), timeout=timeout)
            if isinstance(raw, bytes):
                continue
            data = json.loads(raw)
            header = data.get("header") or {}
            event = header.get("event")
            if event == "task-started" and header.get("task_id") == task_id:
                return
            if event == "task-failed":
                raise DashScopeASRError(self._failure_message(header))

    async def _collect_results(
        self,
        websocket: Any,
        task_id: str,
        *,
        timeout: float,
    ) -> tuple[list[str], str, int | None]:
        final_sentences: list[str] = []
        partial = ""
        duration: int | None = None
        while True:
            raw = await asyncio.wait_for(websocket.recv(), timeout=timeout)
            if isinstance(raw, bytes):
                continue
            data = json.loads(raw)
            header = data.get("header") or {}
            event = header.get("event")
            if event == "task-finished":
                return final_sentences, partial, duration
            if event == "task-failed":
                raise DashScopeASRError(self._failure_message(header))
            if event != "result-generated":
                continue
            payload = data.get("payload") or {}
            sentence = (payload.get("output") or {}).get("sentence") or {}
            text = (sentence.get("text") or "").strip()
            if not text or sentence.get("heartbeat"):
                continue
            if sentence.get("sentence_end"):
                final_sentences.append(text)
            else:
                partial = text
            usage = payload.get("usage") or {}
            if isinstance(usage, dict) and usage.get("duration") is not None:
                duration = int(usage["duration"])

    @staticmethod
    def _failure_message(header: dict[str, Any]) -> str:
        code = header.get("error_code") or "UNKNOWN"
        message = header.get("error_message") or "DashScope ASR task failed"
        return f"{code}: {message}"

    @staticmethod
    def _error(message: str) -> dict[str, Any]:
        return {
            "text": "",
            "engine": CLOUD_ENGINE,
            "confidence": None,
            "avg_logprob": None,
            "error": message,
        }
