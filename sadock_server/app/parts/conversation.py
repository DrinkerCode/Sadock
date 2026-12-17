from __future__ import annotations

import json
from typing import Any

from app.parts.base import Part
from app.parts.manager import PartManager
from app.services.deepseek import DeepSeekClient
from app.storage.local_store import LocalStore


TOOL_SCHEMAS = [
    {
        "type": "function",
        "function": {
            "name": "weather",
            "description": "查询天气",
            "parameters": {
                "type": "object",
                "properties": {"text": {"type": "string"}},
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "calendar",
            "description": "查询或创建日程",
            "parameters": {
                "type": "object",
                "properties": {
                    "action": {"type": "string"},
                    "title": {"type": "string"},
                    "when": {"type": "string"},
                },
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "reminder",
            "description": "创建或查询提醒",
            "parameters": {
                "type": "object",
                "properties": {
                    "action": {"type": "string"},
                    "title": {"type": "string"},
                    "when": {"type": "string"},
                },
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "notes",
            "description": "创建或查询备忘录",
            "parameters": {
                "type": "object",
                "properties": {
                    "action": {"type": "string"},
                    "title": {"type": "string"},
                    "content": {"type": "string"},
                },
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "takeout",
            "description": "推荐外卖或下单",
            "parameters": {
                "type": "object",
                "properties": {
                    "action": {"type": "string"},
                    "title": {"type": "string"},
                    "price": {"type": "number"},
                    "confirmed": {"type": "boolean"},
                },
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "news",
            "description": "查询新闻摘要",
            "parameters": {
                "type": "object",
                "properties": {"query": {"type": "string"}},
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "contacts",
            "description": "查询或创建联系人",
            "parameters": {
                "type": "object",
                "properties": {
                    "action": {"type": "string"},
                    "name": {"type": "string"},
                    "phone": {"type": "string"},
                },
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "task",
            "description": "创建或查询待办",
            "parameters": {
                "type": "object",
                "properties": {
                    "action": {"type": "string"},
                    "title": {"type": "string"},
                    "when": {"type": "string"},
                },
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "mood",
            "description": "记录或查询心情",
            "parameters": {
                "type": "object",
                "properties": {
                    "action": {"type": "string"},
                    "score": {"type": "integer"},
                    "note": {"type": "string"},
                },
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "idea",
            "description": "记录或查询灵感",
            "parameters": {
                "type": "object",
                "properties": {
                    "action": {"type": "string"},
                    "title": {"type": "string"},
                    "note": {"type": "string"},
                },
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "memory",
            "description": "搜索或保存长期记忆",
            "parameters": {
                "type": "object",
                "properties": {
                    "action": {"type": "string"},
                    "text": {"type": "string"},
                    "summary": {"type": "string"},
                },
            },
        },
    },
]


class ConversationPart(Part):
    name = "conversation"
    description = "Text conversation with DeepSeek, context and tool routing."
    version = "0.4.0"

    def __init__(
        self,
        client: DeepSeekClient,
        store: LocalStore,
        parts: PartManager,
    ) -> None:
        self.client = client
        self.store = store
        self.parts = parts

    async def handle(self, payload: dict[str, Any]) -> dict[str, Any]:
        text = str(payload.get("text", "")).strip()
        history = payload.get("history") or []
        if not text:
            return {"reply": "没有收到可处理的内容。", "source": "local"}

        context = await self._build_context()
        context_blocks = self._format_context(context)
        reply, source, tool_calls, messages = await self.client.chat_with_tools(
            text,
            history,
            context_blocks=context_blocks,
            tools=TOOL_SCHEMAS,
        )
        used_parts: list[str] = []

        if source == "deepseek" and tool_calls:
            tool_results, used_parts = await self._execute_tool_calls(tool_calls)
            messages.append(
                {
                    "role": "assistant",
                    "content": reply,
                    "tool_calls": tool_calls,
                }
            )
            for result in tool_results:
                messages.append({"role": "tool", "tool_call_id": result["id"], "content": json.dumps(result["data"], ensure_ascii=False)})
            reply, source, extra_calls, messages = await self.client._complete(
                messages,
                TOOL_SCHEMAS,
            )
            if extra_calls:
                extra_results, extra_parts = await self._execute_tool_calls(extra_calls)
                used_parts.extend(extra_parts)
                messages.append(
                    {
                        "role": "assistant",
                        "content": reply,
                        "tool_calls": extra_calls,
                    }
                )
                for result in extra_results:
                    messages.append({"role": "tool", "tool_call_id": result["id"], "content": json.dumps(result["data"], ensure_ascii=False)})
                reply, source, _, _ = await self.client._complete(messages, TOOL_SCHEMAS)
        elif source == "local":
            route = self._local_route(text)
            if route:
                part_name, local_payload = route
                try:
                    result = await self.parts.handle(part_name, local_payload)
                    used_parts.append(part_name)
                    reply = self._summarize_tool_result(part_name, result)
                except Exception as exc:
                    reply = f"本地工具执行失败：{exc}"

        self.store.add_message("user", text)
        self.store.add_message("assistant", reply)
        if source == "deepseek" and not used_parts:
            self.store.add_memory(f"对话主题：{text[:40]}", importance=0.5)
        return {
            "reply": reply,
            "source": source,
            "stored": True,
            "parts": used_parts or ["conversation"],
            "context": context,
        }

    async def _build_context(self) -> dict[str, Any]:
        try:
            result = await self.parts.handle("context", {})
            if isinstance(result, dict):
                return result
        except Exception:
            pass
        return {}

    def _format_context(self, context: dict[str, Any]) -> list[str]:
        blocks = []
        if context.get("time"):
            blocks.append(
                f"现在：{context.get('time')}（{context.get('period')}，{context.get('weekday')}）"
            )
        if context.get("location"):
            blocks.append(f"位置：{context['location']}；设备：{context.get('battery')} 电量，{context.get('network')}")
        events = context.get("upcoming_events") or []
        if events:
            blocks.append("近期日程：" + "；".join(item["title"] for item in events[:3]))
        reminders = context.get("reminders") or []
        if reminders:
            blocks.append("待响提醒：" + "；".join(item["title"] for item in reminders[:3]))
        memories = context.get("recent_memories") or []
        if memories:
            blocks.append("最近记忆：" + "；".join(item["summary"] for item in memories[:3]))
        return blocks

    async def _execute_tool_calls(
        self,
        tool_calls: list[dict[str, Any]],
    ) -> tuple[list[dict[str, Any]], list[str]]:
        results: list[dict[str, Any]] = []
        used: list[str] = []
        for call in tool_calls:
            call_id = call.get("id") or "call"
            function = call.get("function") or {}
            name = function.get("name") or ""
            raw_arguments = function.get("arguments") or "{}"
            try:
                arguments = json.loads(raw_arguments) if isinstance(raw_arguments, str) else raw_arguments
            except json.JSONDecodeError:
                arguments = {}
            try:
                result = await self.parts.handle(name, arguments)
                used.append(name)
            except Exception as exc:
                result = {"error": str(exc)}
            results.append({"id": call_id, "name": name, "data": result})
        return results, used

    def _local_route(self, text: str) -> tuple[str, dict[str, Any]] | None:
        lowered = text.lower()
        if any(word in text for word in ("天气", "下雨", "雨", "伞", "温度", "降温")):
            return "weather", {"text": text}
        if any(word in text for word in ("日程", "日历", "会议", "安排")):
            return "calendar", {"text": text, "action": "list"}
        if any(word in text for word in ("提醒", "闹钟", "计时")):
            return "reminder", {"text": text, "action": "create"}
        if any(word in text for word in ("备忘", "记一下", "记录", "笔记")):
            return "notes", {"text": text, "action": "create"}
        if any(word in text for word in ("外卖", "吃", "点餐", "菜单", "下单")):
            return "takeout", {"text": text, "action": "recommend"}
        if "新闻" in text:
            return "news", {"text": text, "query": text}
        if any(word in text for word in ("联系人", "电话")):
            return "contacts", {"text": text, "action": "search"}
        if any(word in text for word in ("待办", "任务", "要做")):
            return "task", {"text": text, "action": "list"}
        if any(word in text for word in ("心情", "情绪")):
            return "mood", {"text": text, "action": "list"}
        if any(word in text for word in ("灵感", "点子", "想法")):
            return "idea", {"text": text, "action": "list"}
        if any(word in text for word in ("记忆", "之前", "上次", "还记得")):
            return "memory", {"text": text, "action": "search"}
        return None

    def _summarize_tool_result(self, part: str, result: dict[str, Any]) -> str:
        if part == "weather":
            weather = result.get("weather", {})
            current = weather.get("current", {})
            forecast = weather.get("forecast", [])
            summary = f"{current.get('condition', '未知')}，{current.get('temperature')}°C"
            if forecast:
                summary += f"；明天{forecast[1].get('condition')} {forecast[1].get('high')}°C"
            return summary
        if part == "calendar":
            events = result.get("events", [])
            if not events:
                return "最近没有安排日程。"
            return "近期日程：" + "；".join(f"{item['title']}（{item['start_at'][:16]}）" for item in events[:3])
        if part == "reminder":
            created = result.get("created")
            if created:
                return f"已设置提醒：{created['title']}，时间 {created['due_at'][:16]}。"
            reminders = result.get("reminders", [])
            return "当前提醒：" + "；".join(item["title"] for item in reminders[:3]) if reminders else "没有待响提醒。"
        if part == "notes":
            created = result.get("created")
            if created:
                return f"已记下：{created['title']}。"
            notes = result.get("notes", [])
            return "备忘录：" + "；".join(item["title"] for item in notes[:3]) if notes else "还没有备忘录。"
        if part == "takeout":
            if result.get("confirmation"):
                return result.get("message", "需要确认订单。")
            order = result.get("order")
            if order:
                return f"已下单：{order['title']}，{order['price']:.0f} 元。"
            recommendations = result.get("recommendations", [])
            preferred = result.get("preferred", "")
            names = "、".join(item["name"] for item in recommendations[:3])
            return f"推荐：{names}。上次你点过{preferred}，需要我下单吗？"
        if part == "news":
            news = result.get("news", {})
            items = news.get("items", [])
            return "新闻摘要：" + "；".join(item["title"] for item in items[:3]) if items else "暂时没有新闻。"
        if part == "contacts":
            contacts = result.get("contacts", [])
            return "联系人：" + "；".join(item["name"] for item in contacts[:3]) if contacts else "没有找到联系人。"
        if part == "task":
            todos = result.get("todos", [])
            return "待办：" + "；".join(item["title"] for item in todos[:3]) if todos else "当前没有待办。"
        if part == "mood":
            moods = result.get("moods", [])
            return f"最近心情平均 {result.get('average', 0)} 分，共 {len(moods)} 条记录。" if moods else "还没有心情记录。"
        if part == "idea":
            ideas = result.get("ideas", [])
            return "灵感：" + "；".join(item["title"] for item in ideas[:3]) if ideas else "还没有灵感记录。"
        if part == "memory":
            memories = result.get("memories", [])
            return "相关记忆：" + "；".join(item["summary"] for item in memories[:3]) if memories else "没有找到相关记忆。"
        return str(result)
