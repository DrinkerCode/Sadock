from __future__ import annotations

import asyncio
import base64
import json
import logging
from contextlib import asynccontextmanager
from datetime import datetime, timezone
from typing import Any

import uvicorn
from dotenv import load_dotenv
from fastapi import FastAPI, WebSocket, WebSocketDisconnect
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles

from app.api.routes import router
from app.core.config import Settings
from app.core.runtime import build_runtime
from app.core.runtime import rebuild_app_runtime
from app.core.time_utils import now_local

load_dotenv()

_runtime = build_runtime(Settings.from_env())
settings = _runtime["settings"]
store = _runtime["store"]
parts = _runtime["parts"]
tts_dir = _runtime["data_dir"] / "tts"

_event_logger = logging.getLogger("sadock.events")
_event_logger.setLevel(logging.INFO)
if not _event_logger.handlers:
    _log_dir = _runtime["data_dir"]
    _log_dir.mkdir(parents=True, exist_ok=True)
    _file_handler = logging.FileHandler(
        _log_dir / "sadock_events.log",
        encoding="utf-8",
    )
    _file_handler.setFormatter(
        logging.Formatter("%(asctime)s|%(levelname)s|%(message)s")
    )
    _stream_handler = logging.StreamHandler()
    _stream_handler.setFormatter(logging.Formatter("[sadock] %(message)s"))
    _event_logger.addHandler(_file_handler)
    _event_logger.addHandler(_stream_handler)
    _event_logger.propagate = False


def _log_event(event: str, **fields: Any) -> None:
    try:
        _event_logger.info(
            "%s %s",
            event,
            json.dumps(fields, ensure_ascii=False, default=str),
        )
    except Exception:
        _event_logger.info("%s %s", event, repr(fields))


@asynccontextmanager
async def lifespan(app: FastAPI):
    try:
        if app.state.settings.asr_engine.lower() in {
            "qwen-asr-flash",
            "aliyun-asr",
            "dashscope",
        }:
            _log_event(
                "asr_warmup",
                available=app.state.settings.dashscope_configured,
                engine=app.state.settings.asr_engine,
                model=app.state.settings.dashscope_asr_model,
                error=(
                    None
                    if app.state.settings.dashscope_configured
                    else "missing SADOCK_DASHSCOPE_API_KEY"
                ),
            )
        else:
            asr_ready = await asyncio.to_thread(
                lambda: app.state.asr_service.available
            )
            _log_event(
                "asr_warmup",
                available=asr_ready,
                model=app.state.settings.asr_model,
                error=getattr(app.state.asr_service, "_model_error", None),
            )
    except Exception as exc:
        _log_event("asr_warmup", available=False, error=str(exc))
    tasks = [
        asyncio.create_task(reminder_scheduler(app)),
        asyncio.create_task(memory_sink_scheduler(app)),
    ]
    yield
    for task in tasks:
        task.cancel()
    await asyncio.gather(*tasks, return_exceptions=True)


app = FastAPI(
    title="Sadock Local Gateway",
    version=settings.version,
    description="Local FastAPI gateway for the Sadock mobile app.",
    lifespan=lifespan,
)
for _key, _value in _runtime.items():
    setattr(app.state, _key, _value)
app.state.connections = set()
app.state.audio_sessions: dict[str, dict[str, Any]] = {}

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)
app.include_router(router)
app.mount("/audio/tts", StaticFiles(directory=tts_dir), name="tts")


async def broadcast(app: FastAPI, message: dict[str, Any]) -> None:
    connections = getattr(app.state, "connections", set())
    for websocket in list(connections):
        try:
            await websocket.send_json(message)
        except Exception:
            connections.discard(websocket)


async def reminder_scheduler(app: FastAPI) -> None:
    while True:
        await asyncio.sleep(4)
        try:
            result = await app.state.parts.handle("scenario", {"action": "check"})
            for message in result.get("proactive", []):
                await broadcast(app, message)
        except Exception:
            continue


async def memory_sink_scheduler(app: FastAPI) -> None:
    while True:
        await asyncio.sleep(5)
        try:
            store = app.state.store
            last_activity = store.get_kv("last_activity") or store.get_kv(
                "last_voice_activity"
            )
            if not last_activity:
                continue
            last = datetime.fromisoformat(last_activity)
            now = now_local()
            if last.tzinfo is None:
                last = last.replace(tzinfo=now.tzinfo)
            sink_after = int(
                store.get_kv("memory_sink_after")
                or app.state.settings.memory_sink_after
            )
            if (now - last).total_seconds() < sink_after:
                continue
            if store.get_kv("sink_running") == "1":
                continue
            store.set_kv("sink_running", "1")
            try:
                await app.state.parts.handle("memory", {"action": "sink"})
            finally:
                store.set_kv("sink_running", "0")
        except Exception:
            continue


@app.websocket("/ws")
async def websocket_endpoint(websocket: WebSocket) -> None:
    await websocket.accept()
    connections: set[WebSocket] = app.state.connections
    connections.add(websocket)
    await websocket.send_json(
        {
            "type": "welcome",
            "app": app.state.settings.app_name,
            "version": app.state.settings.version,
            "parts": app.state.parts.list_parts(),
        }
    )
    try:
        while True:
            raw = await websocket.receive_text()
            try:
                payload = json.loads(raw)
            except json.JSONDecodeError:
                await websocket.send_json({"type": "error", "message": "invalid json"})
                continue

            message_type = payload.get("type")
            if message_type == "ping":
                await websocket.send_json(
                    {"type": "pong", "time": datetime.now(timezone.utc).isoformat()}
                )
            elif message_type == "chat":
                _log_event(
                    "chat_request",
                    source="text",
                    text=payload.get("text", ""),
                    history_count=len(payload.get("history") or []),
                )
                result = await app.state.parts.handle(
                    "conversation",
                    {
                        "text": payload.get("text", ""),
                        "history": payload.get("history", []),
                    },
                )
                reply = result.get("reply", "")
                _log_event(
                    "ai_reply",
                    source="text",
                    text=payload.get("text", ""),
                    reply=reply,
                    ai_source=result.get("source", ""),
                )
                await websocket.send_json(
                    {
                        "type": "assistant",
                        "reply": reply,
                        "source": result.get("source", ""),
                        "parts": result.get("parts", []),
                        "context": result.get("context", {}),
                        "time": datetime.now(timezone.utc).isoformat(),
                    }
                )
                await _send_tts_message(websocket, reply)
            elif message_type == "voice_text":
                _log_event(
                    "voice_text",
                    text=payload.get("text", ""),
                    auto_chat=payload.get("auto_chat", True),
                )
                voice_result = await app.state.parts.handle(
                    "voice",
                    {
                        "action": "asr",
                        "text": payload.get("text", ""),
                        "audio": payload.get("audio"),
                    },
                )
                corrected = voice_result.get("corrected") or ""
                _log_event(
                    "asr_result",
                    source="voice_text",
                    raw=voice_result.get("raw", ""),
                    corrected=corrected,
                    engine=voice_result.get("asr", {}).get("engine", "system"),
                    confidence=voice_result.get("asr", {}).get("confidence"),
                    error=voice_result.get("asr", {}).get("error"),
                )
                await websocket.send_json(
                    {
                        "type": "asr_result",
                        "raw": voice_result.get("raw", ""),
                        "corrected": corrected,
                        "engine": voice_result.get("asr", {}).get("engine", "system"),
                        "confidence": voice_result.get("asr", {}).get("confidence"),
                        "error": voice_result.get("asr", {}).get("error"),
                        "low_confidence": voice_result.get("low_confidence", False),
                    }
                )
                if payload.get("auto_chat", True) and corrected:
                    await _send_chat_with_tts(websocket, corrected, payload)
            elif message_type == "audio_start":
                session_id = str(payload.get("session_id") or f"audio-{len(app.state.audio_sessions) + 1}")
                app.state.audio_sessions[session_id] = {
                    "buffer": bytearray(),
                    "sample_rate": int(payload.get("sample_rate") or 16000),
                    "format": payload.get("format") or "pcm16",
                    "log_watermark": 0,
                }
                _log_event(
                    "audio_start",
                    session_id=session_id,
                    sample_rate=app.state.audio_sessions[session_id]["sample_rate"],
                    format=app.state.audio_sessions[session_id]["format"],
                )
                vad_result = await app.state.parts.handle(
                    "vad",
                    {"listening": True, "level": 0},
                )
                if vad_result.get("event"):
                    await broadcast(app, {"type": "vad_event", **vad_result})
                await websocket.send_json(
                    {"type": "audio_started", "session_id": session_id}
                )
            elif message_type == "audio_chunk":
                session_id = str(payload.get("session_id") or "")
                session = app.state.audio_sessions.get(session_id)
                if session is None:
                    await websocket.send_json(
                        {"type": "error", "message": "unknown audio session"}
                    )
                    continue
                try:
                    chunk = base64.b64decode(payload.get("data") or "")
                except (ValueError, TypeError):
                    chunk = b""
                session["buffer"].extend(chunk)
                buffer_bytes = len(session["buffer"])
                log_watermark = int(session.get("log_watermark") or 0)
                if chunk and (
                    buffer_bytes - log_watermark >= 512 * 1024
                    or log_watermark == 0
                ):
                    _log_event(
                        "audio_chunk",
                        session_id=session_id,
                        chunk_bytes=len(chunk),
                        buffer_bytes=buffer_bytes,
                    )
                    session["log_watermark"] = buffer_bytes
                await websocket.send_json(
                    {"type": "audio_chunked", "session_id": session_id, "bytes": len(chunk)}
                )
            elif message_type == "audio_end":
                await _finish_audio_session(websocket, payload)
            elif message_type == "tts":
                _log_event(
                    "tts_request",
                    text=payload.get("text", ""),
                    voice=payload.get("voice"),
                    rate=payload.get("rate"),
                    volume=payload.get("volume"),
                )
                tts_result = await app.state.parts.handle(
                    "voice",
                    {
                        "action": "tts",
                        "text": payload.get("text", ""),
                        "voice": payload.get("voice"),
                        "rate": payload.get("rate"),
                        "volume": payload.get("volume"),
                    },
                )
                _log_event(
                    "tts_result",
                    text=tts_result.get("tts", {}).get("text", ""),
                    audio_url=tts_result.get("tts", {}).get("audio_url"),
                    engine=tts_result.get("tts", {}).get("engine"),
                    error=tts_result.get("tts", {}).get("error"),
                )
                await websocket.send_json(
                    {
                        "type": "tts",
                        **tts_result.get("tts", {}),
                        "segments": tts_result.get("segments"),
                        "request": payload,
                    }
                )
            elif message_type == "state":
                state = payload.get("state", "idle")
                _log_event("state", state=state)
                if state in ("listening", "speaking"):
                    app.state.store.set_kv("last_activity", now_local().isoformat())
                    app.state.store.set_kv("proactive_sent:idle", "0")
                await websocket.send_json(
                    {
                        "type": "ack",
                        "state": state,
                        "time": datetime.now(timezone.utc).isoformat(),
                    }
                )
            elif message_type == "part":
                name = payload.get("name", "ping")
                handler_payload = dict(payload.get("payload", {}) or {})
                request_id = handler_payload.pop("request_id", None)
                _log_event(
                    "part_request",
                    name=name,
                    action=handler_payload.get("action"),
                    request_id=request_id,
                )
                try:
                    result = await app.state.parts.handle(name, handler_payload)
                    if name == "vad" and result.get("event"):
                        await broadcast(app, {"type": "vad_event", **result})
                    response = {"type": "part_result", "name": name, **result}
                    if request_id is not None:
                        response["request_id"] = request_id
                    _log_event(
                        "part_result",
                        name=name,
                        action=handler_payload.get("action"),
                        request_id=request_id,
                        keys=list(result.keys()),
                    )
                    await websocket.send_json(response)
                except KeyError as exc:
                    await websocket.send_json(
                        {"type": "error", "message": str(exc)}
                    )
            elif message_type == "reload":
                part_name = payload.get("name")
                _log_event("reload", part=part_name)
                if part_name:
                    result = await app.state.parts.reload(part_name)
                    await websocket.send_json(
                        {"type": "reloaded", "part": result}
                    )
                else:
                    settings = Settings.reload_from_env()
                    runtime = rebuild_app_runtime(app, settings)
                    await websocket.send_json(
                        {
                            "type": "reloaded",
                            "version": settings.version,
                            "parts": runtime["parts"].list_parts(),
                        }
                    )
            else:
                await websocket.send_json(
                    {"type": "error", "message": "unknown message type"}
                )
    except WebSocketDisconnect:
        return
    except Exception as exc:  # pragma: no cover - defensive socket cleanup
        _log_event("ws_error", error=str(exc))
        try:
            await websocket.send_json({"type": "error", "message": str(exc)})
        except Exception:
            pass
    finally:
        connections.discard(websocket)


async def _finish_audio_session(websocket: WebSocket, payload: dict[str, Any]) -> None:
    session_id = str(payload.get("session_id") or "")
    session = app.state.audio_sessions.pop(session_id, None)
    if session is None:
        _log_event("audio_end", session_id=session_id, error="unknown session")
        await websocket.send_json(
            {"type": "error", "message": "unknown audio session"}
        )
        return
    vad_result = await app.state.parts.handle(
        "vad",
        {"listening": False, "level": 0},
    )
    if vad_result.get("event"):
        await broadcast(app, {"type": "vad_event", **vad_result})
    buffer = bytes(session.get("buffer") or b"")
    _log_event(
        "audio_end",
        session_id=session_id,
        buffer_bytes=len(buffer),
        auto_chat=payload.get("auto_chat", True),
    )
    if not buffer:
        _log_event(
            "asr_result",
            source="audio_stream",
            session_id=session_id,
            raw="",
            corrected="",
            engine="empty",
            confidence=None,
            error="no audio received",
        )
        await websocket.send_json(
            {
                "type": "asr_result",
                "raw": "",
                "corrected": "",
                "engine": "empty",
                "confidence": None,
            }
        )
        return
    voice_result = await app.state.parts.handle(
        "voice",
        {
            "action": "asr",
            "pcm": base64.b64encode(buffer).decode(),
            "sample_rate": session.get("sample_rate", 16000),
            "hotwords": _asr_hotwords(app),
        },
    )
    corrected = voice_result.get("corrected") or ""
    _log_event(
        "asr_result",
        source="audio_stream",
        session_id=session_id,
        raw=voice_result.get("raw", ""),
        corrected=corrected,
        engine=voice_result.get("asr", {}).get("engine", "faster-whisper"),
        confidence=voice_result.get("asr", {}).get("confidence"),
        error=voice_result.get("asr", {}).get("error"),
        avg_logprob=voice_result.get("asr", {}).get("avg_logprob"),
        low_confidence=voice_result.get("low_confidence", False),
    )
    await websocket.send_json(
        {
            "type": "asr_result",
            "raw": voice_result.get("raw", ""),
            "corrected": corrected,
            "engine": voice_result.get("asr", {}).get("engine", "faster-whisper"),
            "confidence": voice_result.get("asr", {}).get("confidence"),
            "error": voice_result.get("asr", {}).get("error"),
            "avg_logprob": voice_result.get("asr", {}).get("avg_logprob"),
            "low_confidence": voice_result.get("low_confidence", False),
        }
    )
    if payload.get("auto_chat", True) and corrected:
        await _send_chat_with_tts(websocket, corrected, payload)


async def _send_chat_with_tts(
    websocket: WebSocket,
    corrected: str,
    payload: dict[str, Any],
) -> None:
    _log_event(
        "chat_request",
        source="voice",
        text=corrected,
        history_count=len(payload.get("history") or []),
    )
    chat_result = await app.state.parts.handle(
        "conversation",
        {"text": corrected, "history": payload.get("history", [])},
    )
    reply = chat_result.get("reply", "")
    _log_event(
        "ai_reply",
        source="voice",
        text=corrected,
        reply=reply,
        ai_source=chat_result.get("source", ""),
    )
    await websocket.send_json(
        {
            "type": "assistant",
            "reply": reply,
            "source": chat_result.get("source", ""),
            "parts": chat_result.get("parts", []),
            "time": datetime.now(timezone.utc).isoformat(),
        }
    )
    await _send_tts_message(websocket, reply)


async def _send_tts_message(websocket: WebSocket, text: str) -> None:
    _log_event("tts_request", text=text)
    try:
        tts_result = await app.state.parts.handle(
            "voice",
            {"action": "tts", "text": text},
        )
        tts = tts_result.get("tts") or {}
        segments = tts_result.get("segments")
    except Exception:
        tts = {"text": text, "audio_url": None, "engine": "text"}
        segments = None
    _log_event(
        "tts_result",
        text=tts.get("text", ""),
        audio_url=tts.get("audio_url"),
        engine=tts.get("engine"),
        error=tts.get("error"),
    )
    await websocket.send_json(
        {
            "type": "tts",
            **tts,
            "segments": segments,
        }
    )


def _asr_hotwords(app: FastAPI) -> str:
    words: list[str] = []
    app_store = app.state.store
    for contact in app_store.list_contacts(limit=10):
        if contact.get("name"):
            words.append(contact["name"])
    for address in app_store.list_addresses():
        if address.get("label"):
            words.append(address["label"])
    for memory in app_store.list_memories(limit=3):
        if memory.get("summary"):
            words.append(memory["summary"][:20])
    return " ".join(words)


if __name__ == "__main__":
    uvicorn.run(
        "main:app",
        host=settings.host,
        port=settings.port,
        reload=False,
    )
