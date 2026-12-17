from __future__ import annotations

import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from app.core.config import Settings
from app.services.tts import TTSService


class FakeResponse:
    status_code = 200
    content = b"fake-audio-bytes"
    text = ""
    reason_phrase = "OK"


class FakeClient:
    captured: dict | None = None

    def __init__(self, **kwargs) -> None:
        self.kwargs = kwargs

    async def __aenter__(self) -> "FakeClient":
        return self

    async def __aexit__(self, *args) -> bool:
        return False

    async def post(self, url: str, *, json: dict, headers: dict):
        FakeClient.captured = {
            "url": url,
            "json": json,
            "headers": headers,
        }
        return FakeResponse()


class TTSOpenAIEdgeTest(unittest.IsolatedAsyncioTestCase):
    def setUp(self) -> None:
        self.temp_dir = tempfile.TemporaryDirectory()
        self.output_dir = Path(self.temp_dir.name) / "tts"
        self.output_dir.mkdir(parents=True, exist_ok=True)
        self.settings = Settings(
            tts_engine="openai-edge-tts",
            tts_voice="zh-CN-XiaoyiNeural",
            tts_rate="+25%",
            tts_openai_base_url="http://127.0.0.1:5050/v1",
            tts_openai_api_key="REDACTED",
            tts_openai_model="tts-1",
            tts_openai_response_format="mp3",
        )
        self.service = TTSService(self.settings, self.output_dir)

    def tearDown(self) -> None:
        self.temp_dir.cleanup()

    async def test_synthesizes_with_openai_compatible_edge_api(self) -> None:
        FakeClient.captured = None
        with patch("app.services.tts.httpx.AsyncClient", FakeClient):
            result = await self.service.synthesize("hello **world**")

        self.assertEqual(result["engine"], "openai-edge-tts")
        self.assertTrue(result["audio_url"].endswith(".mp3"))
        filename = Path(result["audio_url"]).name
        self.assertTrue((self.output_dir / filename).exists())
        self.assertNotIn("*", result["text"])
        captured = FakeClient.captured
        self.assertIsNotNone(captured)
        self.assertEqual(
            captured["url"],
            "http://127.0.0.1:5050/v1/audio/speech",
        )
        self.assertEqual(captured["json"]["input"], "hello world")
        self.assertEqual(captured["json"]["speed"], 1.25)
        self.assertEqual(captured["json"]["voice"], "zh-CN-XiaoyiNeural")
        self.assertEqual(
            captured["headers"]["Authorization"],
            "Bearer test-key",
        )

    async def test_explicit_engine_returns_error_when_api_fails(self) -> None:
        class ErrorClient(FakeClient):
            async def post(self, url: str, *, json: dict, headers: dict):
                response = FakeResponse()
                response.status_code = 503
                response.text = "service unavailable"
                response.content = b""
                return response

        with patch("app.services.tts.httpx.AsyncClient", ErrorClient):
            result = await self.service.synthesize("hello")

        self.assertEqual(result["engine"], "text")
        self.assertIsNone(result["audio_url"])
        self.assertIn("503", result["error"])


if __name__ == "__main__":
    unittest.main()
