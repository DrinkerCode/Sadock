from __future__ import annotations

from datetime import datetime, timezone
from typing import Any

from fastapi import APIRouter, HTTPException, Request

from app.core.config import Settings
from app.core.runtime import rebuild_app_runtime
from app.models import ASRRequest, ChatRequest, PartRequest, TTSRequest

router = APIRouter()


@router.get("/health")
async def health(request: Request) -> dict[str, Any]:
    parts = request.app.state.parts
    return {
        "status": "ok",
        "app": request.app.state.settings.app_name,
        "version": request.app.state.settings.version,
        "parts": parts.list_parts(),
        "time": datetime.now(timezone.utc).isoformat(),
    }


@router.get("/api/v1/parts")
async def list_parts(request: Request) -> dict[str, Any]:
    parts = request.app.state.parts
    return {"parts": parts.list_parts()}


@router.get("/api/v1/parts/status")
async def parts_status(request: Request) -> dict[str, Any]:
    parts = request.app.state.parts
    return {"parts": parts.status()}


@router.post("/api/v1/parts/{name}/load")
async def load_part(name: str, request: Request) -> dict[str, Any]:
    parts = request.app.state.parts
    try:
        return await parts.load(name)
    except KeyError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc


@router.post("/api/v1/parts/{name}/unload")
async def unload_part(name: str, request: Request) -> dict[str, Any]:
    parts = request.app.state.parts
    try:
        return await parts.unload(name)
    except KeyError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc


@router.post("/api/v1/parts/{name}/reload")
async def reload_part(name: str, request: Request) -> dict[str, Any]:
    parts = request.app.state.parts
    try:
        return await parts.reload(name)
    except KeyError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc


@router.post("/api/v1/parts/{name}")
async def execute_part(
    name: str,
    request: Request,
    body: PartRequest,
) -> dict[str, Any]:
    parts = request.app.state.parts
    try:
        return await parts.handle(name, body.payload)
    except KeyError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc


@router.get("/api/v1/messages")
async def list_messages(
    request: Request,
    limit: int = 50,
) -> dict[str, Any]:
    store = request.app.state.store
    return {"messages": store.list_messages(limit=min(limit, 200))}


@router.get("/api/v1/memories")
async def list_memories(
    request: Request,
    limit: int = 50,
) -> dict[str, Any]:
    store = request.app.state.store
    return {"memories": store.list_memories(limit=min(limit, 200))}


@router.post("/api/v1/chat")
async def chat(request: Request, body: ChatRequest) -> dict[str, Any]:
    parts = request.app.state.parts
    return await parts.handle(
        "conversation",
        {"text": body.text, "history": body.history},
    )


@router.get("/api/v1/context")
async def context(request: Request) -> dict[str, Any]:
    parts = request.app.state.parts
    return await parts.handle("context", {})


@router.get("/api/v1/reminders/next")
async def next_reminders(request: Request) -> dict[str, Any]:
    parts = request.app.state.parts
    result = await parts.handle("reminder", {"action": "due"})
    due = result.get("reminders", [])
    for reminder in due:
        await parts.handle("reminder", {"action": "mark", "id": reminder["id"]})
    return {"reminders": due}


@router.post("/api/v1/tts")
async def synthesize_tts(request: Request, body: TTSRequest) -> dict[str, Any]:
    parts = request.app.state.parts
    return await parts.handle(
        "voice",
        {
            "action": "tts",
            "text": body.text,
            "voice": body.voice,
            "rate": body.rate,
            "volume": body.volume,
        },
    )


@router.post("/api/v1/asr")
async def transcribe_asr(request: Request, body: ASRRequest) -> dict[str, Any]:
    parts = request.app.state.parts
    return await parts.handle(
        "voice",
        {
            "action": "asr",
            "audio": body.audio,
            "audio_path": body.audio_path,
            "text": body.text,
            "pcm": body.pcm,
            "sample_rate": body.sample_rate,
            "hotwords": body.hotwords,
        },
    )


@router.get("/api/v1/usage")
async def usage(request: Request) -> dict[str, Any]:
    client = request.app.state.deepseek_client
    return client.usage_summary()


@router.post("/api/v1/reload")
async def reload_runtime(request: Request) -> dict[str, Any]:
    settings = Settings.reload_from_env()
    runtime = rebuild_app_runtime(request.app, settings)
    return {
        "reloaded": True,
        "version": settings.version,
        "parts": runtime["parts"].list_parts(),
    }
