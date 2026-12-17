from __future__ import annotations

from typing import Any

from app.parts.base import Part
from app.storage.local_store import LocalStore


class ContactsPart(Part):
    name = "contacts"
    description = "Contact management."
    version = "0.2.0"

    def __init__(self, store: LocalStore) -> None:
        self.store = store

    async def handle(self, payload: dict[str, Any]) -> dict[str, Any]:
        action = str(payload.get("action") or "list").lower()
        if action == "list":
            return {"contacts": self.store.list_contacts(limit=100)}
        if action == "create":
            name = str(payload.get("name") or "").strip()
            if not name:
                return {"error": "contact name is required"}
            contact = self.store.create_contact(
                name=name,
                phone=payload.get("phone"),
                email=payload.get("email"),
                address=payload.get("address"),
                relation=payload.get("relation"),
            )
            return {"created": contact}
        if action == "search":
            keyword = str(payload.get("text") or payload.get("keyword") or "").strip()
            contacts = [
                contact
                for contact in self.store.list_contacts(limit=200)
                if not keyword
                or keyword in contact.get("name", "")
                or keyword in (contact.get("phone") or "")
            ]
            return {"contacts": contacts, "count": len(contacts)}
        if action == "delete":
            self.store.delete_contact(int(payload.get("id", 0)))
            return {"deleted": True}
        return {"error": f"unknown contacts action: {action}"}
