from __future__ import annotations

import re
from datetime import datetime, time, timedelta, timezone
from zoneinfo import ZoneInfo


LOCAL_TZ = ZoneInfo("Asia/Shanghai")


def now_local() -> datetime:
    return datetime.now(LOCAL_TZ)


def to_utc_iso(value: datetime) -> str:
    return value.astimezone(timezone.utc).isoformat()


def parse_datetime(value: str | None, base: datetime | None = None) -> datetime | None:
    """Parse common Chinese and ISO date/time expressions into a local datetime."""
    if not value:
        return None
    text = value.strip()
    base = base or now_local()

    try:
        parsed = datetime.fromisoformat(text)
        if parsed.tzinfo is None:
            parsed = parsed.replace(tzinfo=LOCAL_TZ)
        return parsed.astimezone(LOCAL_TZ)
    except ValueError:
        pass

    lowered = text.lower()
    if lowered in ("now", "现在", "立即", "马上"):
        return base
    if lowered in ("today", "今天"):
        return base.replace(hour=9, minute=0, second=0, microsecond=0)
    if lowered in ("tonight", "今晚"):
        return base.replace(hour=21, minute=0, second=0, microsecond=0)
    if lowered in ("tomorrow", "明天"):
        return base.replace(hour=9, minute=0, second=0, microsecond=0) + timedelta(days=1)
    if lowered in ("day after tomorrow", "后天"):
        return base.replace(hour=9, minute=0, second=0, microsecond=0) + timedelta(days=2)

    relative = re.search(r"(\d+)\s*(分钟|分钟|小时后|小时|天后|天)", text)
    if relative:
        amount = int(relative.group(1))
        unit = relative.group(2)
        if unit in ("分钟后", "分钟"):
            return base + timedelta(minutes=amount)
        if unit in ("小时后", "小时"):
            return base + timedelta(hours=amount)
        if unit in ("天后", "天"):
            return base + timedelta(days=amount)

    weekday_map = {
        "一": 0,
        "二": 1,
        "三": 2,
        "四": 3,
        "五": 4,
        "六": 5,
        "日": 6,
        "天": 6,
    }
    for name, target in weekday_map.items():
        if f"周{name}" in text or f"星期{name}" in text:
            days_ahead = (target - base.weekday()) % 7
            if days_ahead == 0:
                days_ahead = 7
            return base.replace(hour=9, minute=0, second=0, microsecond=0) + timedelta(
                days=days_ahead
            )

    clock_match = re.search(r"(今天|明天|后天)?\s*(\d{1,2})[:：点](\d{1,2})?", text)
    if clock_match:
        prefix = clock_match.group(1) or "今天"
        hour = int(clock_match.group(2))
        minute = int(clock_match.group(3) or 0)
        day_offset = {"明天": 1, "后天": 2}.get(prefix, 0)
        result = base.replace(
            hour=hour, minute=minute, second=0, microsecond=0
        ) + timedelta(days=day_offset)
        if result <= base:
            result += timedelta(days=1)
        return result

    return None


def period_label(value: datetime | None = None) -> str:
    value = value or now_local()
    hour = value.hour
    if hour < 5:
        return "深夜"
    if hour < 9:
        return "早晨"
    if hour < 12:
        return "上午"
    if hour < 14:
        return "中午"
    if hour < 18:
        return "下午"
    if hour < 22:
        return "晚上"
    return "深夜"


def humanize_relative(value: datetime) -> str:
    now = now_local()
    delta = value - now
    if delta.total_seconds() <= 0:
        return "现在"
    minutes = int(delta.total_seconds() // 60)
    if minutes < 60:
        return f"{minutes}分钟后"
    hours = minutes // 60
    if hours < 24:
        return f"{hours}小时后"
    days = hours // 24
    return f"{days}天后"
