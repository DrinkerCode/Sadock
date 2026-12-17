#!/usr/bin/env python3
"""Download a free local faster-whisper ASR model for Sadock.

Usage:
    python scripts/download_asr_model.py
    python scripts/download_asr_model.py --model medium

The model is stored under sadock_server/data/asr/<model> and is used by the
local gateway without any cloud ASR dependency.
"""

from __future__ import annotations

import argparse
import os
from pathlib import Path


REQUIRED_FILES = ("config.json", "model.bin", "tokenizer.json", "vocabulary.txt")
MIN_MODEL_BYTES = {
    "small": 400 * 1024 * 1024,
    "medium": 1_200 * 1024 * 1024,
}


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Download the local faster-whisper ASR model for Sadock."
    )
    parser.add_argument(
        "--model",
        choices=sorted(MIN_MODEL_BYTES),
        default="small",
        help="Whisper model size. small is recommended for CPU; medium is more accurate.",
    )
    parser.add_argument(
        "--repo",
        default=None,
        help="Hugging Face repository, defaults to Systran/faster-whisper-<model>.",
    )
    parser.add_argument(
        "--output",
        default=None,
        help="Target root directory; defaults to sadock_server/data/asr.",
    )
    args = parser.parse_args()

    root = (
        Path(args.output)
        if args.output
        else Path(__file__).resolve().parents[1] / "data" / "asr"
    )
    target = root / args.model
    target.mkdir(parents=True, exist_ok=True)
    os.environ.setdefault("HF_ENDPOINT", "https://hf-mirror.com")
    os.environ.setdefault("HF_HUB_DOWNLOAD_TIMEOUT", "120")

    repo_id = args.repo or f"Systran/faster-whisper-{args.model}"
    min_model_size = MIN_MODEL_BYTES[args.model]
    print(f"Model repo: {repo_id}")
    print(f"Target dir: {target}")

    try:
        from huggingface_hub import hf_hub_download
    except ImportError as exc:
        print(f"huggingface_hub 未安装：{exc}")
        return 1

    for filename in REQUIRED_FILES:
        local_path = target / filename
        already_ok = False
        if local_path.exists() and local_path.stat().st_size > 0:
            if filename == "model.bin":
                already_ok = local_path.stat().st_size >= min_model_size
            else:
                already_ok = True
        if already_ok:
            print(
                f"OK {filename} 已存在，跳过下载 "
                f"({local_path.stat().st_size / 1024 / 1024:.1f} MB)"
            )
            continue
        print(f"Downloading {filename} ...")
        downloaded = hf_hub_download(
            repo_id=repo_id,
            filename=filename,
            local_dir=str(target),
        )
        print(f"OK {filename} -> {downloaded}")

    model_size = (target / "model.bin").stat().st_size
    if model_size < min_model_size:
        print(
            f"错误：model.bin 只有 {model_size / 1024 / 1024:.1f} MB，"
            "疑似下载不完整，请删除该文件后重试。"
        )
        return 1

    print("\n完成。本地 ASR 模型已就绪，无需任何云端识别服务。")
    print("重启本地后端后，SADOCK_ASR_ENGINE=faster-whisper 会自动使用该模型。")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
