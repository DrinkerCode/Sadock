from __future__ import annotations

from datetime import datetime
from typing import Any

from app.core.time_utils import now_local, period_label
from app.parts.base import Part
from app.storage.local_store import LocalStore


class ScenarioPart(Part):
    name = "scenario"
    description = "Proactive scenario engine: conditions, events and actions."
    version = "0.2.0"

    def __init__(self, store: LocalStore) -> None:
        self.store = store

    async def handle(self, payload: dict[str, Any]) -> dict[str, Any]:
        action = str(payload.get("action") or "check").lower()
        if action == "check":
            return await self.check(payload)
        if action == "wake":
            self.store.set_kv("wake_time", now_local().isoformat())
            return await self.check(payload)
        if action == "acknowledge":
            key = str(payload.get("key") or "")
            if key:
                self.store.set_kv(f"proactive_sent:{key}", "1")
            return {"acknowledged": True}
        return {"error": f"unknown scenario action: {action}"}

    async def check(self, payload: dict[str, Any]) -> dict[str, Any]:
        now = now_local()
        period = period_label(now)
        messages: list[dict[str, Any]] = []

        proactive_enabled = self.store.get_kv("proactive_enabled")
        if proactive_enabled is None or proactive_enabled not in ("0", "false", "no"):
            idle_minutes = int(payload.get("idle_threshold_minutes") or self.store.get_kv("idle_threshold_minutes") or 15)
            last_activity = self.store.get_kv("last_activity") or self.store.get_kv("last_voice_activity")
            active_recently = False
            if last_activity:
                try:
                    last = datetime.fromisoformat(last_activity)
                    if last.tzinfo is None:
                        last = last.replace(tzinfo=now.tzinfo)
                    active_recently = (now - last).total_seconds() <= idle_minutes * 60
                except ValueError:
                    active_recently = False
            if active_recently:
                self.store.set_kv("proactive_sent:idle", "0")

            morning_key = "proactive_sent:morning"
            if period == "早晨" and not self.store.get_kv(morning_key):
                self.store.set_kv(morning_key, "1")
                messages.append(
                    {
                        "type": "proactive",
                        "key": "morning",
                        "title": "早上好",
                        "text": "早上好。今天有天气和日程播报，需要我念给你听吗？",
                    }
                )

            idle_key = "proactive_sent:idle"
            if not active_recently and not self.store.get_kv(idle_key):
                self.store.set_kv(idle_key, "1")
                messages.append(
                    {
                        "type": "proactive",
                        "key": "idle",
                        "title": "萨多克",
                        "text": "手机安静一段时间了，需要我帮你梳理一下接下来要做的事吗？",
                    }
                )
            meal_key = "proactive_sent:meal"
            if period in ("中午", "晚上") and not self.store.get_kv(meal_key):
                self.store.set_kv(meal_key, "1")
                messages.append(
                    {
                        "type": "proactive",
                        "key": "meal",
                        "title": "该吃饭了",
                        "text": "快到饭点了，要看看附近的外卖推荐吗？",
                    }
                )

        due = self.store.due_reminders(now.isoformat())
        for reminder in due:
            self.store.mark_reminder_status(reminder["id"], "sent")
            messages.append(
                {
                    "type": "reminder",
                    "key": f"reminder:{reminder['id']}",
                    "title": "提醒",
                    "text": reminder["title"],
                    "reminder": reminder,
                }
            )
        return {"proactive": messages, "time": now.isoformat(), "period": period}
