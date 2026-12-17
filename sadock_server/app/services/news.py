from __future__ import annotations

import xml.etree.ElementTree as ET
from typing import Any

import httpx


class NewsService:
    async def get(self, query: str = "", limit: int = 5) -> dict[str, Any]:
        feed_url = "https://www.bing.com/news/search"
        try:
            async with httpx.AsyncClient(timeout=8.0, follow_redirects=True) as client:
                response = await client.get(
                    feed_url,
                    params={"q": query or "中国 科技 头条", "format": "rss"},
                    headers={"User-Agent": "Sadock/0.1"},
                )
                response.raise_for_status()
            root = ET.fromstring(response.text)
            items = []
            for item in root.iter("item"):
                title = (item.findtext("title") or "").strip()
                description = (item.findtext("description") or "").strip()
                link = (item.findtext("link") or "").strip()
                if title:
                    items.append({"title": title, "summary": description, "url": link})
                if len(items) >= limit:
                    break
            if items:
                return {"source": "bing-news", "query": query, "items": items}
        except Exception:
            pass
        fallback = [
            {"title": "科技早报：AI 助手进入日常设备", "summary": "主流手机厂商持续把大模型能力整合进系统助手。", "url": ""},
            {"title": "天气提醒：未来两天有降温", "summary": "出门记得加一件外套。", "url": ""},
            {"title": "城市生活：通勤高峰提前", "summary": "建议避开早高峰路段。", "url": ""},
        ]
        return {"source": "local", "query": query, "items": fallback[:limit]}
