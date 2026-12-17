from __future__ import annotations

import json
import sqlite3
from datetime import datetime, timezone
from pathlib import Path
from typing import Any


class LocalStore:
    """SQLite-backed local store for every Sadock Part."""

    def __init__(self, database_path: Path) -> None:
        self.database_path = database_path
        self.database_path.parent.mkdir(parents=True, exist_ok=True)
        self._initialize()

    def _connect(self) -> sqlite3.Connection:
        connection = sqlite3.connect(self.database_path)
        connection.row_factory = sqlite3.Row
        return connection

    def _initialize(self) -> None:
        with self._connect() as connection:
            connection.executescript(
                """
                CREATE TABLE IF NOT EXISTS messages (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    role TEXT NOT NULL,
                    content TEXT NOT NULL,
                    created_at TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS memories (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    summary TEXT NOT NULL,
                    importance REAL NOT NULL DEFAULT 0.5,
                    created_at TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS events (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    title TEXT NOT NULL,
                    start_at TEXT NOT NULL,
                    end_at TEXT,
                    location TEXT,
                    note TEXT,
                    created_at TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS reminders (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    title TEXT NOT NULL,
                    due_at TEXT NOT NULL,
                    channel TEXT NOT NULL DEFAULT 'notification',
                    status TEXT NOT NULL DEFAULT 'pending',
                    payload_json TEXT,
                    created_at TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS notes (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    title TEXT NOT NULL,
                    content TEXT NOT NULL,
                    tags TEXT,
                    pinned INTEGER NOT NULL DEFAULT 0,
                    created_at TEXT NOT NULL,
                    updated_at TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS contacts (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    name TEXT NOT NULL,
                    phone TEXT,
                    email TEXT,
                    address TEXT,
                    relation TEXT,
                    created_at TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS orders (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    provider TEXT NOT NULL,
                    title TEXT NOT NULL,
                    price REAL NOT NULL DEFAULT 0,
                    status TEXT NOT NULL DEFAULT 'pending',
                    address_label TEXT,
                    created_at TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS addresses (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    label TEXT NOT NULL,
                    detail TEXT NOT NULL DEFAULT '',
                    is_default INTEGER NOT NULL DEFAULT 0,
                    created_at TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS usage (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    model TEXT NOT NULL,
                    prompt_tokens INTEGER NOT NULL DEFAULT 0,
                    completion_tokens INTEGER NOT NULL DEFAULT 0,
                    total_tokens INTEGER NOT NULL DEFAULT 0,
                    cost_estimate REAL NOT NULL DEFAULT 0,
                    created_at TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS moods (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    score INTEGER NOT NULL,
                    note TEXT,
                    created_at TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS ideas (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    title TEXT NOT NULL,
                    note TEXT,
                    tags TEXT,
                    created_at TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS todos (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    title TEXT NOT NULL,
                    done INTEGER NOT NULL DEFAULT 0,
                    due_at TEXT,
                    created_at TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS kv (
                    key TEXT PRIMARY KEY,
                    value TEXT NOT NULL,
                    updated_at TEXT NOT NULL
                );
                """
            )
        with self._connect() as connection:
            order_columns = {
                row["name"] for row in connection.execute("PRAGMA table_info(orders)")
            }
            if "address_label" not in order_columns:
                connection.execute("ALTER TABLE orders ADD COLUMN address_label TEXT")

    @staticmethod
    def _now() -> str:
        return datetime.now(timezone.utc).isoformat()

    def _execute(
        self,
        sql: str,
        params: tuple[Any, ...] = (),
        fetch: str = "none",
    ) -> Any:
        with self._connect() as connection:
            cursor = connection.execute(sql, params)
            if fetch == "one":
                return cursor.fetchone()
            if fetch == "all":
                return cursor.fetchall()
            return cursor.lastrowid

    # ---------- messages ----------

    def add_message(self, role: str, content: str) -> dict[str, Any]:
        created_at = self._now()
        message_id = self._execute(
            "INSERT INTO messages (role, content, created_at) VALUES (?, ?, ?)",
            (role, content, created_at),
        )
        return {
            "id": message_id,
            "role": role,
            "content": content,
            "created_at": created_at,
        }

    def list_messages(self, limit: int = 50) -> list[dict[str, Any]]:
        rows = self._execute(
            "SELECT id, role, content, created_at FROM messages ORDER BY id DESC LIMIT ?",
            (limit,),
            fetch="all",
        )
        return [dict(row) for row in reversed(rows)]

    def max_message_id(self) -> int:
        row = self._execute(
            "SELECT COALESCE(MAX(id), 0) AS max_id FROM messages",
            fetch="one",
        )
        return int(row["max_id"] or 0)

    # ---------- memories ----------

    def add_memory(self, summary: str, importance: float = 0.5) -> dict[str, Any]:
        created_at = self._now()
        memory_id = self._execute(
            "INSERT INTO memories (summary, importance, created_at) VALUES (?, ?, ?)",
            (summary, importance, created_at),
        )
        return {
            "id": memory_id,
            "summary": summary,
            "importance": importance,
            "created_at": created_at,
        }

    def list_memories(self, limit: int = 50) -> list[dict[str, Any]]:
        rows = self._execute(
            "SELECT id, summary, importance, created_at FROM memories ORDER BY id DESC LIMIT ?",
            (limit,),
            fetch="all",
        )
        return [dict(row) for row in reversed(rows)]

    def search_memories(self, query: str, limit: int = 10) -> list[dict[str, Any]]:
        keyword = f"%{query}%"
        rows = self._execute(
            "SELECT id, summary, importance, created_at FROM memories "
            "WHERE summary LIKE ? OR summary LIKE ? ORDER BY id DESC LIMIT ?",
            (keyword, keyword, limit),
            fetch="all",
        )
        return [dict(row) for row in rows]

    # ---------- kv ----------

    def get_kv(self, key: str) -> str | None:
        row = self._execute(
            "SELECT value FROM kv WHERE key = ?",
            (key,),
            fetch="one",
        )
        return row["value"] if row else None

    def set_kv(self, key: str, value: str) -> None:
        self._execute(
            "INSERT INTO kv (key, value, updated_at) VALUES (?, ?, ?) "
            "ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at",
            (key, value, self._now()),
        )

    # ---------- events ----------

    def create_event(
        self,
        title: str,
        start_at: str,
        end_at: str | None = None,
        location: str | None = None,
        note: str | None = None,
    ) -> dict[str, Any]:
        created_at = self._now()
        event_id = self._execute(
            "INSERT INTO events (title, start_at, end_at, location, note, created_at) "
            "VALUES (?, ?, ?, ?, ?, ?)",
            (title, start_at, end_at, location, note, created_at),
        )
        return {
            "id": event_id,
            "title": title,
            "start_at": start_at,
            "end_at": end_at,
            "location": location,
            "note": note,
            "created_at": created_at,
        }

    def list_events(self, limit: int = 30) -> list[dict[str, Any]]:
        rows = self._execute(
            "SELECT * FROM events ORDER BY start_at ASC LIMIT ?",
            (limit,),
            fetch="all",
        )
        return [dict(row) for row in rows]

    def upcoming_events(self, now: str, limit: int = 10) -> list[dict[str, Any]]:
        rows = self._execute(
            "SELECT * FROM events WHERE start_at >= ? ORDER BY start_at ASC LIMIT ?",
            (now, limit),
            fetch="all",
        )
        return [dict(row) for row in rows]

    def delete_event(self, event_id: int) -> None:
        self._execute("DELETE FROM events WHERE id = ?", (event_id,))

    # ---------- reminders ----------

    def create_reminder(
        self,
        title: str,
        due_at: str,
        channel: str = "notification",
        payload: dict[str, Any] | None = None,
    ) -> dict[str, Any]:
        created_at = self._now()
        reminder_id = self._execute(
            "INSERT INTO reminders (title, due_at, channel, status, payload_json, created_at) "
            "VALUES (?, ?, ?, 'pending', ?, ?)",
            (title, due_at, channel, json.dumps(payload or {}, ensure_ascii=False), created_at),
        )
        return {
            "id": reminder_id,
            "title": title,
            "due_at": due_at,
            "channel": channel,
            "status": "pending",
            "created_at": created_at,
        }

    def list_reminders(self, limit: int = 30) -> list[dict[str, Any]]:
        rows = self._execute(
            "SELECT * FROM reminders ORDER BY due_at ASC LIMIT ?",
            (limit,),
            fetch="all",
        )
        return [dict(row) for row in rows]

    def due_reminders(self, now: str) -> list[dict[str, Any]]:
        rows = self._execute(
            "SELECT * FROM reminders WHERE status = 'pending' AND due_at <= ? "
            "ORDER BY due_at ASC LIMIT 20",
            (now,),
            fetch="all",
        )
        return [dict(row) for row in rows]

    def mark_reminder_status(self, reminder_id: int, status: str) -> None:
        self._execute(
            "UPDATE reminders SET status = ? WHERE id = ?",
            (status, reminder_id),
        )

    def delete_reminder(self, reminder_id: int) -> None:
        self._execute("DELETE FROM reminders WHERE id = ?", (reminder_id,))

    # ---------- notes ----------

    def create_note(
        self,
        title: str,
        content: str,
        tags: str | None = None,
        pinned: bool = False,
    ) -> dict[str, Any]:
        now = self._now()
        note_id = self._execute(
            "INSERT INTO notes (title, content, tags, pinned, created_at, updated_at) "
            "VALUES (?, ?, ?, ?, ?, ?)",
            (title, content, tags, int(pinned), now, now),
        )
        return {
            "id": note_id,
            "title": title,
            "content": content,
            "tags": tags,
            "pinned": pinned,
            "created_at": now,
            "updated_at": now,
        }

    def list_notes(self, limit: int = 50) -> list[dict[str, Any]]:
        rows = self._execute(
            "SELECT * FROM notes ORDER BY pinned DESC, updated_at DESC LIMIT ?",
            (limit,),
            fetch="all",
        )
        return [dict(row) for row in rows]

    def update_note(self, note_id: int, content: str) -> None:
        self._execute(
            "UPDATE notes SET content = ?, updated_at = ? WHERE id = ?",
            (content, self._now(), note_id),
        )

    def delete_note(self, note_id: int) -> None:
        self._execute("DELETE FROM notes WHERE id = ?", (note_id,))

    # ---------- contacts ----------

    def create_contact(
        self,
        name: str,
        phone: str | None = None,
        email: str | None = None,
        address: str | None = None,
        relation: str | None = None,
    ) -> dict[str, Any]:
        created_at = self._now()
        contact_id = self._execute(
            "INSERT INTO contacts (name, phone, email, address, relation, created_at) "
            "VALUES (?, ?, ?, ?, ?, ?)",
            (name, phone, email, address, relation, created_at),
        )
        return {
            "id": contact_id,
            "name": name,
            "phone": phone,
            "email": email,
            "address": address,
            "relation": relation,
            "created_at": created_at,
        }

    def list_contacts(self, limit: int = 100) -> list[dict[str, Any]]:
        rows = self._execute(
            "SELECT * FROM contacts ORDER BY name ASC LIMIT ?",
            (limit,),
            fetch="all",
        )
        return [dict(row) for row in rows]

    def delete_contact(self, contact_id: int) -> None:
        self._execute("DELETE FROM contacts WHERE id = ?", (contact_id,))

    # ---------- orders ----------

    def create_order(
        self,
        provider: str,
        title: str,
        price: float,
        status: str = "pending",
        address_label: str | None = None,
    ) -> dict[str, Any]:
        created_at = self._now()
        order_id = self._execute(
            "INSERT INTO orders (provider, title, price, status, address_label, created_at) "
            "VALUES (?, ?, ?, ?, ?, ?)",
            (provider, title, price, status, address_label, created_at),
        )
        return {
            "id": order_id,
            "provider": provider,
            "title": title,
            "price": price,
            "status": status,
            "address_label": address_label,
            "created_at": created_at,
        }

    def list_orders(self, limit: int = 30) -> list[dict[str, Any]]:
        rows = self._execute(
            "SELECT * FROM orders ORDER BY id DESC LIMIT ?",
            (limit,),
            fetch="all",
        )
        return [dict(row) for row in rows]

    def update_order_status(self, order_id: int, status: str) -> None:
        self._execute(
            "UPDATE orders SET status = ? WHERE id = ?",
            (status, order_id),
        )

    # ---------- addresses ----------

    def create_address(
        self,
        label: str,
        detail: str,
        is_default: bool = False,
    ) -> dict[str, Any]:
        created_at = self._now()
        if is_default:
            self._execute("UPDATE addresses SET is_default = 0")
        address_id = self._execute(
            "INSERT INTO addresses (label, detail, is_default, created_at) "
            "VALUES (?, ?, ?, ?)",
            (label, detail, int(is_default), created_at),
        )
        return {
            "id": address_id,
            "label": label,
            "detail": detail,
            "is_default": is_default,
            "created_at": created_at,
        }

    def list_addresses(self) -> list[dict[str, Any]]:
        rows = self._execute(
            "SELECT * FROM addresses ORDER BY is_default DESC, id DESC",
            fetch="all",
        )
        return [dict(row) for row in rows]

    def default_address(self) -> dict[str, Any] | None:
        row = self._execute(
            "SELECT * FROM addresses WHERE is_default = 1 LIMIT 1",
            fetch="one",
        )
        if row:
            return dict(row)
        rows = self._execute(
            "SELECT * FROM addresses ORDER BY id DESC LIMIT 1",
            fetch="all",
        )
        return dict(rows[0]) if rows else None

    def set_default_address(self, address_id: int) -> None:
        self._execute("UPDATE addresses SET is_default = 0")
        self._execute(
            "UPDATE addresses SET is_default = 1 WHERE id = ?",
            (address_id,),
        )

    def delete_address(self, address_id: int) -> None:
        self._execute("DELETE FROM addresses WHERE id = ?", (address_id,))

    # ---------- usage ----------

    def record_usage(
        self,
        model: str,
        prompt_tokens: int,
        completion_tokens: int,
        total_tokens: int,
        cost_estimate: float = 0.0,
    ) -> None:
        self._execute(
            "INSERT INTO usage (model, prompt_tokens, completion_tokens, total_tokens, cost_estimate, created_at) "
            "VALUES (?, ?, ?, ?, ?, ?)",
            (model, prompt_tokens, completion_tokens, total_tokens, cost_estimate, self._now()),
        )

    def usage_summary(self) -> dict[str, Any]:
        row = self._execute(
            "SELECT COUNT(*) AS requests, "
            "COALESCE(SUM(prompt_tokens), 0) AS prompt_tokens, "
            "COALESCE(SUM(completion_tokens), 0) AS completion_tokens, "
            "COALESCE(SUM(total_tokens), 0) AS total_tokens, "
            "COALESCE(SUM(cost_estimate), 0) AS cost_estimate, "
            "MAX(created_at) AS last_used "
            "FROM usage",
            fetch="one",
        )
        return dict(row) if row else {
            "requests": 0,
            "prompt_tokens": 0,
            "completion_tokens": 0,
            "total_tokens": 0,
            "cost_estimate": 0.0,
            "last_used": None,
        }

    # ---------- moods ----------

    def add_mood(self, score: int, note: str | None = None) -> dict[str, Any]:
        created_at = self._now()
        mood_id = self._execute(
            "INSERT INTO moods (score, note, created_at) VALUES (?, ?, ?)",
            (score, note, created_at),
        )
        return {"id": mood_id, "score": score, "note": note, "created_at": created_at}

    def list_moods(self, limit: int = 30) -> list[dict[str, Any]]:
        rows = self._execute(
            "SELECT * FROM moods ORDER BY id DESC LIMIT ?",
            (limit,),
            fetch="all",
        )
        return [dict(row) for row in rows]

    # ---------- ideas ----------

    def add_idea(self, title: str, note: str | None = None, tags: str | None = None) -> dict[str, Any]:
        created_at = self._now()
        idea_id = self._execute(
            "INSERT INTO ideas (title, note, tags, created_at) VALUES (?, ?, ?, ?)",
            (title, note, tags, created_at),
        )
        return {
            "id": idea_id,
            "title": title,
            "note": note,
            "tags": tags,
            "created_at": created_at,
        }

    def list_ideas(self, limit: int = 30) -> list[dict[str, Any]]:
        rows = self._execute(
            "SELECT * FROM ideas ORDER BY id DESC LIMIT ?",
            (limit,),
            fetch="all",
        )
        return [dict(row) for row in rows]

    def delete_idea(self, idea_id: int) -> None:
        self._execute("DELETE FROM ideas WHERE id = ?", (idea_id,))

    # ---------- todos ----------

    def add_todo(self, title: str, due_at: str | None = None) -> dict[str, Any]:
        created_at = self._now()
        todo_id = self._execute(
            "INSERT INTO todos (title, done, due_at, created_at) VALUES (?, 0, ?, ?)",
            (title, due_at, created_at),
        )
        return {
            "id": todo_id,
            "title": title,
            "done": False,
            "due_at": due_at,
            "created_at": created_at,
        }

    def list_todos(self, limit: int = 30) -> list[dict[str, Any]]:
        rows = self._execute(
            "SELECT * FROM todos ORDER BY done ASC, due_at ASC LIMIT ?",
            (limit,),
            fetch="all",
        )
        return [dict(row) for row in rows]

    def toggle_todo(self, todo_id: int) -> None:
        self._execute(
            "UPDATE todos SET done = CASE WHEN done = 1 THEN 0 ELSE 1 END WHERE id = ?",
            (todo_id,),
        )

    def delete_todo(self, todo_id: int) -> None:
        self._execute("DELETE FROM todos WHERE id = ?", (todo_id,))
