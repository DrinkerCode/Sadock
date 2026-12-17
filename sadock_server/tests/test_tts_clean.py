from __future__ import annotations

import unittest

from app.services.tts import TTSService


class TTSCleanTextTest(unittest.TestCase):
    def test_removes_markdown_stars(self) -> None:
        cleaned = TTSService.clean_text("你好 **世界**，这是*重点*！")
        self.assertNotIn("*", cleaned)
        self.assertIn("重点", cleaned)

    def test_removes_dashes_and_arrows(self) -> None:
        cleaned = TTSService.clean_text("这是 -- 重点 -- 和 — 破折号 → 箭头")
        self.assertNotIn("-", cleaned)
        self.assertNotIn("—", cleaned)
        self.assertNotIn("→", cleaned)
        self.assertIn("破折号", cleaned)

    def test_keeps_chinese_punctuation_for_rhythm(self) -> None:
        cleaned = TTSService.clean_text("你好！萨多克在。你还在吗？")
        self.assertIn("！", cleaned)
        self.assertIn("。", cleaned)
        self.assertIn("？", cleaned)

    def test_split_text_uses_chinese_punctuation(self) -> None:
        text = "第一句。第二句！第三句？"
        self.assertEqual(TTSService.split_text(text), [text])

        long_text = "第一句。" * 50
        chunks = TTSService.split_text(long_text, max_length=20)
        self.assertGreater(len(chunks), 1)
        self.assertTrue(all(chunk.endswith("。") for chunk in chunks))


if __name__ == "__main__":
    unittest.main()
