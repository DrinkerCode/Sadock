from __future__ import annotations

from typing import Any

from app.parts.base import Part
from app.storage.local_store import LocalStore


SAMPLE_MENU = [
    {"name": "煎饼果子", "price": 12, "store": "巷口早餐", "rating": 4.7},
    {"name": "牛肉面", "price": 22, "store": "老张面馆", "rating": 4.6},
    {"name": "黄焖鸡米饭", "price": 26, "store": "三姐家", "rating": 4.8},
    {"name": "轻食沙拉", "price": 28, "store": "绿野轻食", "rating": 4.5},
]


class TakeoutPart(Part):
    name = "takeout"
    description = "Takeout recommendation, history and confirmed ordering."
    version = "0.3.0"

    def __init__(self, store: LocalStore) -> None:
        self.store = store

    async def handle(self, payload: dict[str, Any]) -> dict[str, Any]:
        action = str(payload.get("action") or "recommend").lower()
        if action == "recommend":
            history = self.store.list_orders(limit=5)
            preferred = history[-1]["title"] if history else "煎饼果子"
            address = self.store.default_address()
            return {
                "recommendations": SAMPLE_MENU,
                "preferred": preferred,
                "history": history,
                "address": address,
                "requires_confirmation": True,
            }
        if action == "menu":
            return {"menu": SAMPLE_MENU}
        if action == "history":
            return {"orders": self.store.list_orders(limit=20)}
        if action == "address_list":
            return {"addresses": self.store.list_addresses()}
        if action == "address_create":
            label = str(payload.get("label") or payload.get("text") or "").strip()
            detail = str(payload.get("detail") or "").strip()
            if not label or not detail:
                return {"error": "label and detail are required"}
            address = self.store.create_address(
                label,
                detail,
                is_default=bool(payload.get("is_default", True)),
            )
            return {"created": address}
        if action == "address_set_default":
            address_id = int(payload.get("address_id") or 0)
            if not address_id:
                return {"error": "address_id is required"}
            self.store.set_default_address(address_id)
            return {"updated": self.store.default_address()}
        if action == "address_delete":
            address_id = int(payload.get("address_id") or 0)
            if not address_id:
                return {"error": "address_id is required"}
            self.store.delete_address(address_id)
            return {"deleted": address_id}
        if action == "order":
            title = str(payload.get("title") or payload.get("text") or "").strip()
            if not title:
                return {"error": "order item is required"}
            price = float(payload.get("price") or 0)
            address = self._resolve_address(payload)
            requires_confirmation = self.store.get_kv(
                "confirmation_high_risk"
            ) not in ("0", "false", "no")
            if not payload.get("confirmed") and requires_confirmation:
                return {
                    "confirmation": True,
                    "message": (
                        f"确认下单：{title}，价格 {price:.0f} 元"
                        + (f"，送到{address['label']}？" if address else "？请先添加外卖地址")
                    ),
                    "title": title,
                    "price": price,
                    "address": address,
                    "needs_address": address is None,
                }
            if not address:
                return {
                    "error": "请先添加外卖地址",
                    "needs_address": True,
                    "action": "address_create",
                }
            order = self.store.create_order(
                provider=str(payload.get("provider") or "local-demo"),
                title=title,
                price=price,
                status="placed",
                address_label=f"{address['label']} {address['detail']}".strip(),
            )
            return {
                "order": order,
                "message": f"已下单：{title}，送到{address['label']}",
            }
        if action == "status":
            return {"orders": self.store.list_orders(limit=20)}
        return {"error": f"unknown takeout action: {action}"}

    def _resolve_address(self, payload: dict[str, Any]) -> dict[str, Any] | None:
        if payload.get("address_label"):
            return {
                "label": str(payload["address_label"]),
                "detail": str(payload.get("address_detail") or ""),
            }
        address_id = payload.get("address_id")
        if address_id:
            for address in self.store.list_addresses():
                if int(address["id"]) == int(address_id):
                    return address
        return self.store.default_address()
