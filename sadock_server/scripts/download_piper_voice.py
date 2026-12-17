#!/usr/bin/env python3
"""Download a free local Piper TTS voice for Sadock.

Usage:
    python scripts/download_piper_voice.py
    python scripts/download_piper_voice.py --voice zh_CN-huayan-medium
    python scripts/download_piper_voice.py --voice zh_CN-chaowen-medium

After downloading, install the optional runtime and restart the gateway:
    pip install piper-tts
    SADOCK_TTS_ENGINE=auto
"""

from __future__ import annotations

import argparse
import os
from pathlib import Path


VOICES = {
    "zh_CN-chaowen-medium": {
        "onnx": "zh/zh_CN/chaowen/medium/zh_CN-chaowen-medium.onnx",
        "json": "zh/zh_CN/chaowen/medium/zh_CN-chaowen-medium.onnx.json",
        "size": "about 100MB",
    },
    "zh_CN-huayan-medium": {
        "onnx": "zh/zh_CN/huayan/medium/zh_CN-huayan-medium.onnx",
        "json": "zh/zh_CN/huayan/medium/zh_CN-huayan-medium.onnx.json",
        "size": "about 100MB",
    },
    "zh_CN-huayan-x_low": {
        "onnx": "zh/zh_CN/huayan/x_low/zh_CN-huayan-x_low.onnx",
        "json": "zh/zh_CN/huayan/x_low/zh_CN-huayan-x_low.onnx.json",
        "size": "about 20MB",
    },
    "zh_CN-xiao_ya-medium": {
        "onnx": "zh/zh_CN/xiao_ya/medium/zh_CN-xiao_ya-medium.onnx",
        "json": "zh/zh_CN/xiao_ya/medium/zh_CN-xiao_ya-medium.onnx.json",
        "size": "about 100MB",
    },
}


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Download a free local Piper voice for Sadock."
    )
    parser.add_argument(
        "--voice",
        choices=sorted(VOICES),
        default="zh_CN-chaowen-medium",
        help="Piper Chinese voice to download.",
    )
    parser.add_argument(
        "--repo",
        default="rhasspy/piper-voices",
        help="Hugging Face repository that hosts Piper voices.",
    )
    parser.add_argument(
        "--output",
        default=None,
        help="Target directory; defaults to sadock_server/data/piper.",
    )
    args = parser.parse_args()

    root = (
        Path(args.output)
        if args.output
        else Path(__file__).resolve().parents[1] / "data" / "piper"
    )
    root.mkdir(parents=True, exist_ok=True)
    os.environ.setdefault("HF_ENDPOINT", "https://hf-mirror.com")

    try:
        from huggingface_hub import hf_hub_download
    except ImportError as exc:
        print(f"huggingface_hub is not installed: {exc}")
        return 1

    voice = VOICES[args.voice]
    print(f"Downloading {args.voice} ({voice['size']}) to {root}")
    for relative_path in (voice["onnx"], voice["json"]):
        local_path = hf_hub_download(
            repo_id=args.repo,
            filename=relative_path,
            local_dir=str(root),
        )
        print(f"OK {relative_path} -> {local_path}")

    print("\nDone. Enable the local offline voice with:")
    print("1) pip install piper-tts")
    print("2) Set SADOCK_TTS_ENGINE=auto in sadock_server/.env")
    print("3) Restart the local backend")
    print("\nChaowen is the closest local male voice; huayan and xiao_ya are also available.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
