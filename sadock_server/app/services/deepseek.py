from __future__ import annotations

import asyncio
import json
from typing import Any, AsyncIterator

import httpx

from app.core.config import Settings
from app.storage.local_store import LocalStore


INPUT_COST_PER_MILLION = 0.27
OUTPUT_COST_PER_MILLION = 1.10


class DeepSeekClient:
    """DeepSeek chat client with retry, streaming and tool-call support."""

    def __init__(self, settings: Settings, store: LocalStore | None = None) -> None:
        self.settings = settings
        self.store = store
        self.last_usage: dict[str, Any] = {}

    def usage_summary(self) -> dict[str, Any]:
        if self.store:
            return self.store.usage_summary()
        return {
            "requests": 1 if self.last_usage else 0,
            "prompt_tokens": self.last_usage.get("prompt_tokens", 0),
            "completion_tokens": self.last_usage.get("completion_tokens", 0),
            "total_tokens": self.last_usage.get("total_tokens", 0),
            "cost_estimate": self._cost_estimate(self.last_usage),
            "last_used": None,
        }

    @staticmethod
    def _cost_estimate(usage: dict[str, Any]) -> float:
        prompt = float(usage.get("prompt_tokens") or 0)
        completion = float(usage.get("completion_tokens") or 0)
        return round(
            prompt / 1_000_000 * INPUT_COST_PER_MILLION
            + completion / 1_000_000 * OUTPUT_COST_PER_MILLION,
            6,
        )

    async def chat(
        self,
        text: str,
        history: list[dict[str, str]] | None = None,
    ) -> tuple[str, str]:
        reply, source, _, _ = await self.chat_with_tools(
            text,
            history,
            context_blocks=[],
            tools=None,
        )
        return reply, source

    async def chat_with_tools(
        self,
        text: str,
        history: list[dict[str, str]] | None = None,
        *,
        context_blocks: list[str] | None = None,
        tools: list[dict[str, Any]] | None = None,
    ) -> tuple[str, str, list[dict[str, Any]], list[dict[str, Any]]]:
        messages = self._build_messages(text, history, context_blocks or [])
        return await self._complete(messages, tools)

    async def _complete(
        self,
        messages: list[dict[str, Any]],
        tools: list[dict[str, Any]] | None,
    ) -> tuple[str, str, list[dict[str, Any]], list[dict[str, Any]]]:
        if not self.settings.deepseek_api_key:
            reply = self._local_fallback(str(messages[-1]["content"]))
            return reply, "local", [], messages

        url = f"{self.settings.deepseek_base_url}/chat/completions"
        headers = {
            "Authorization": f"Bearer {self.settings.deepseek_api_key}",
            "Content-Type": "application/json",
        }
        payload: dict[str, Any] = {
            "model": self.settings.deepseek_model,
            "messages": messages,
            "temperature": 0.6,
            "stream": False,
        }
        if tools:
            payload["tools"] = tools
            payload["tool_choice"] = "auto"

        last_error: Exception | None = None
        for attempt in range(3):
            try:
                async with httpx.AsyncClient(timeout=30.0) as client:
                    response = await client.post(url, headers=headers, json=payload)
                    response.raise_for_status()
                    data = response.json()
                usage = data.get("usage") or {}
                self.last_usage = usage
                if self.store:
                    self.store.record_usage(
                        model=self.settings.deepseek_model,
                        prompt_tokens=int(usage.get("prompt_tokens") or 0),
                        completion_tokens=int(usage.get("completion_tokens") or 0),
                        total_tokens=int(usage.get("total_tokens") or 0),
                        cost_estimate=self._cost_estimate(usage),
                    )
                choice = data["choices"][0]["message"]
                content = str(choice.get("content") or "").strip()
                tool_calls = choice.get("tool_calls") or []
                if not content and not tool_calls:
                    last_error = RuntimeError("DeepSeek returned an empty completion")
                    if attempt < 2:
                        await asyncio.sleep(0.5 * (attempt + 1))
                        continue
                    fallback_text = self._last_user_text(messages)
                    return self._local_fallback(fallback_text), "local", [], messages
                return content, "deepseek", tool_calls, messages
            except (httpx.HTTPError, KeyError, ValueError) as exc:
                last_error = exc
                if attempt < 2:
                    await asyncio.sleep(0.4 * (attempt + 1))
        return (
            f"DeepSeek 请求失败：{last_error}",
            "error",
            [],
            messages,
        )

    @staticmethod
    def _last_user_text(messages: list[dict[str, Any]]) -> str:
        for message in reversed(messages):
            if message.get("role") == "user":
                content = message.get("content") or ""
                if isinstance(content, str) and content.strip():
                    return content.strip()
        return "你刚才说了什么"

    async def chat_stream(
        self,
        messages: list[dict[str, Any]],
        tools: list[dict[str, Any]] | None = None,
    ) -> AsyncIterator[str]:
        if not self.settings.deepseek_api_key:
            yield self._local_fallback(str(messages[-1]["content"]))
            return
        payload: dict[str, Any] = {
            "model": self.settings.deepseek_model,
            "messages": messages,
            "temperature": 0.6,
            "stream": True,
        }
        if tools:
            payload["tools"] = tools
            payload["tool_choice"] = "auto"
        async with httpx.AsyncClient(timeout=30.0) as client:
            async with client.stream(
                "POST",
                f"{self.settings.deepseek_base_url}/chat/completions",
                headers={
                    "Authorization": f"Bearer {self.settings.deepseek_api_key}",
                    "Content-Type": "application/json",
                },
                json=payload,
            ) as response:
                response.raise_for_status()
                async for line in response.aiter_lines():
                    if not line.startswith("data:"):
                        continue
                    data = line[5:].strip()
                    if data == "[DONE]":
                        break
                    try:
                        chunk = json.loads(data)
                        delta = chunk["choices"][0]["delta"].get("content")
                        if delta:
                            yield delta
                    except (ValueError, KeyError, IndexError):
                        continue

    def _build_messages(
        self,
        text: str,
        history: list[dict[str, str]] | None,
        context_blocks: list[str],
    ) -> list[dict[str, Any]]:
        context = "\n".join(context_blocks)
        system = (
            "你是萨多克，一个沉默、可靠、带一点英式幽默的 AI 管家。"
            "回答要简洁，重要时主动提醒。需要查天气、日程、提醒、备忘、外卖、新闻、"
            "联系人、待办、心情、灵感或记忆时，调用对应工具；工具结果返回后给出自然回复。"
            "输出必须是纯中文文字，禁止使用 Markdown、星号、井号、减号、破折号、"
            "箭头、反引号、列表符号或任何装饰性标点；需要分点时直接用句号或逗号衔接，"
            "不要使用列表格式。"
        )
        if context:
            system += "\n\n当前上下文：\n" + context
        messages: list[dict[str, Any]] = [{"role": "system", "content": system}]
        for item in (history or [])[-8:]:
            role = "assistant" if item.get("role") == "assistant" else "user"
            content = item.get("content", "")
            if content:
                messages.append({"role": role, "content": content})
        messages.append({"role": "user", "content": text})
        return messages

    def _local_fallback(self, text: str) -> str:
        lowered = text.strip().lower()
        if any(word in lowered for word in ("你好", "hi", "hello", "在吗")):
            return "我在。萨多克本地模式在线，随时听你安排。"
        if "时间" in text:
            return "现在是本地时间，我可以帮你安排日程、提醒和待办。"
        if "外卖" in text or "吃" in text:
            return "外卖 Part 已就绪，我可以为你推荐附近店铺；下单前会先和你确认。"
        if "记忆" in text or "记住" in text:
            return "我已经把这条内容放进本地记忆库，随时可以调出来。"
        return (
            "本地模式已收到你的消息。当前没有配置 DeepSeek API Key，"
            "我先用规则引擎回应；配置后会自动切换为云端智能回复。"
        )
