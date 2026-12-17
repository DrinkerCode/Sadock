#!/usr/bin/env python3
"""Verify the local ASR and offline Piper TTS stack.

Usage:
    python scripts/verify_voice_stack.py
    python scripts/verify_voice_stack.py --no-asr
    python scripts/verify_voice_stack.py --expected 萨多克

The script checks that required Python packages and local model files exist,
then optionally synthesizes a short WAV with Piper and transcribes it with
faster-whisper. It never starts the gateway and never depends on the network.
"""

from __future__ import annotations

import argparse
import asyncio
import importlib.util
import os
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

REQUIRED_PACKAGES = {
    "huggingface_hub": "huggingface_hub",
    "faster_whisper": "faster-whisper",
    "piper": "piper-tts",
    "g2pw": "g2pw",
    "sentence_stream": "sentence_stream",
}

ASR_FILES = ("config.json", "model.bin", "tokenizer.json", "vocabulary.txt")
MIN_MODEL_BYTES = {
    "small": 400 * 1024 * 1024,
    "medium": 1200 * 1024 * 1024,
}
G2PW_FILES = (
    "config.py",
    "g2pw.onnx",
    "MONOPHONIC_CHARS.txt",
    "POLYPHONIC_CHARS.txt",
    "version",
)


def ok(message: str) -> None:
    print(f"[OK] {message}")


def fail(message: str) -> int:
    print(f"[FAIL] {message}")
    return 1


def check_dependencies() -> bool:
    missing = [
        package
        for module, package in REQUIRED_PACKAGES.items()
        if importlib.util.find_spec(module) is None
    ]
    if missing:
        print(f"[FAIL] missing packages: {', '.join(missing)}")
        print("       Run: pip install piper-tts g2pw sentence_stream faster-whisper")
        return False
    ok("all required Python packages are installed")
    return True


def check_asr(asr_root: Path, model_name: str) -> bool:
    model_dir = asr_root / model_name
    missing = [name for name in ASR_FILES if not (model_dir / name).is_file()]
    if missing:
        print(f"[FAIL] ASR model {model_name} is missing: {', '.join(missing)}")
        print("       Run: python scripts/download_asr_model.py --model " + model_name)
        return False

    model_bin = model_dir / "model.bin"
    min_bytes = MIN_MODEL_BYTES.get(model_name, MIN_MODEL_BYTES["small"])
    if model_bin.stat().st_size < min_bytes:
        print(
            f"[FAIL] ASR model.bin looks incomplete "
            f"({model_bin.stat().st_size / 1024 / 1024:.1f} MB)"
        )
        return False
    ok(f"ASR model {model_name} is present and complete")
    return True


def check_piper(piper_dir: Path, piper_model: str) -> bool:
    onnx = next(piper_dir.rglob(f"{piper_model}.onnx"), None)
    if onnx is None:
        print(f"[FAIL] Piper voice {piper_model}.onnx not found under {piper_dir}")
        print("       Run: python scripts/download_piper_voice.py --voice " + piper_model)
        return False
    if not onnx.with_suffix(".onnx.json").is_file():
        print(f"[FAIL] {onnx.name}.json is missing")
        return False

    g2pw_dir = piper_dir / "g2pW"
    missing = [name for name in G2PW_FILES if not (g2pw_dir / name).is_file()]
    if missing:
        print(f"[FAIL] Piper g2pW resources are missing: {', '.join(missing)}")
        return False
    ok(f"Piper voice {piper_model} and g2pW resources are present")
    return True


async def run_synthesis(
    output_dir: Path,
    text: str,
    rate: str,
) -> tuple[bool, str]:
    sys.path.insert(0, str(ROOT))
    from app.core.config import Settings
    from app.services.tts import TTSService

    settings = Settings.from_env()
    service = TTSService(settings, output_dir)
    result = await service.synthesize(text, rate=rate)
    print(f"[INFO] synthesis result: {result}")
    if result.get("engine") != "piper" or not result.get("audio_url"):
        print("[FAIL] expected local Piper engine, got " + str(result.get("engine")))
        return False, ""

    wav_path = output_dir / Path(result["audio_url"]).name
    if not wav_path.is_file() or wav_path.stat().st_size < 1024:
        print(f"[FAIL] synthesized WAV is missing or too small: {wav_path}")
        return False, ""
    ok(f"Piper synthesized {wav_path.name} ({wav_path.stat().st_size} bytes)")
    return True, str(wav_path)


async def run_transcription(asr_root: Path, wav_path: str) -> bool:
    sys.path.insert(0, str(ROOT))
    from app.core.config import Settings
    from app.services.asr import ASRService

    settings = Settings.from_env()
    service = ASRService(settings, asr_root)
    result = await service.transcribe(audio_path=wav_path)
    text = str(result.get("text", "")).strip()
    print(f"[INFO] transcription result: {result}")
    if not text:
        print("[FAIL] ASR returned empty text for the Piper WAV")
        return False
    ok(f"ASR transcribed the Piper WAV as: {text}")
    return True


async def verify(args: argparse.Namespace) -> int:
    checks_ok = True
    checks_ok = check_dependencies() and checks_ok
    asr_root = ROOT / "data" / "asr"
    piper_dir = ROOT / "data" / "piper"
    checks_ok = check_asr(asr_root, args.model) and checks_ok
    checks_ok = check_piper(piper_dir, args.piper_model) and checks_ok
    if not checks_ok:
        return 1

    wav_path = ""
    if not args.no_synthesize:
        output_dir = ROOT / "data" / "tts"
        synth_ok, wav_path = await run_synthesis(output_dir, args.text, args.rate)
        if not synth_ok:
            return 1

    if not args.no_asr and wav_path:
        if not await run_transcription(asr_root, wav_path):
            return 1

    print("[OK] local voice stack verified")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Verify Sadock local ASR + Piper TTS.")
    parser.add_argument("--model", default="small", help="faster-whisper model size")
    parser.add_argument(
        "--piper-model",
        default="zh_CN-chaowen-medium",
        help="Piper Chinese voice name",
    )
    parser.add_argument(
        "--text",
        default="你好，萨多克在。这是一次本地语音合成测试。",
        help="Text used for the local synthesis check",
    )
    parser.add_argument(
        "--rate",
        default="+25%",
        help="Piper speaking-rate override used by the gateway",
    )
    parser.add_argument(
        "--no-synthesize",
        action="store_true",
        help="Only check model files, do not synthesize audio",
    )
    parser.add_argument(
        "--no-asr",
        action="store_true",
        help="Skip the ASR transcription check",
    )
    args = parser.parse_args()

    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    os.environ.setdefault("HF_ENDPOINT", "https://hf-mirror.com")
    os.environ.setdefault("HF_HUB_OFFLINE", "1")

    try:
        from dotenv import load_dotenv

        load_dotenv(ROOT / ".env")
    except ImportError:
        pass

    return asyncio.run(verify(args))


if __name__ == "__main__":
    raise SystemExit(main())
