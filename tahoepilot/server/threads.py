"""Chat history for the web pages: a thread index and a thread replay.

The checkpointer already keeps every thread's full state, but cannot cheaply
list "this user's threads on this page, newest first" and stores no title. The
``ui_threads`` table, in the same SQLite file and on the same connection, holds
one row per thread: owner, page (front agent), title and timestamps. The AG-UI
run endpoint writes it; the ``/threads`` endpoints in ``app.py`` read it.

``replay_events`` turns a thread's checkpoint into the AG-UI events a client
needs to show it again: state, messages, and the pending interrupt if the
thread is paused at a gate. The Next.js runner sends them in answer to
CopilotKit's ``connect``. See docs/CHAT_OPTIMIZATION.md "Chat history sidebar".
"""

from __future__ import annotations

import asyncio
import re
import time
import uuid
from dataclasses import asdict, dataclass
from typing import Any

import aiosqlite
from ag_ui.core import (
    BaseEvent,
    EventType,
    MessagesSnapshotEvent,
    RunFinishedEvent,
    RunStartedEvent,
    StateSnapshotEvent,
)
from ag_ui_langgraph.utils import (
    DEFAULT_SCHEMA_KEYS,
    filter_object_by_schema_keys,
    langchain_messages_to_agui,
    make_json_safe,
)

#: Longest title kept; longer first messages are cut with an ellipsis.
TITLE_MAX_CHARS = 80
#: Title when the first run carries no user text.
UNTITLED = "New chat"

_SCHEMA = """
CREATE TABLE IF NOT EXISTS ui_threads (
    thread_id  TEXT PRIMARY KEY,
    agent      TEXT NOT NULL,
    user_id    TEXT NOT NULL,
    title      TEXT NOT NULL,
    created_at REAL NOT NULL,
    updated_at REAL NOT NULL
);
CREATE INDEX IF NOT EXISTS ui_threads_by_owner
    ON ui_threads (user_id, agent, updated_at DESC);
"""


@dataclass(frozen=True)
class ThreadRecord:
    thread_id: str
    agent: str
    user_id: str
    title: str
    created_at: float
    updated_at: float

    def public(self) -> dict[str, Any]:
        """The fields the browser sees (no owner id)."""
        data = asdict(self)
        data.pop("user_id")
        data["id"] = data.pop("thread_id")
        return data


def title_from_text(text: str | None) -> str:
    """A one-line title: whitespace collapsed, cut to ``TITLE_MAX_CHARS``."""
    flat = re.sub(r"\s+", " ", text or "").strip()
    if not flat:
        return UNTITLED
    if len(flat) <= TITLE_MAX_CHARS:
        return flat
    return flat[: TITLE_MAX_CHARS - 1].rstrip() + "…"


def first_user_text(messages: list[Any]) -> str | None:
    """Text of the first user message in an AG-UI message list."""
    for message in messages or []:
        if getattr(message, "role", None) != "user":
            continue
        content = getattr(message, "content", None)
        if isinstance(content, str):
            return content
        if isinstance(content, list):  # multimodal: keep the text parts
            parts = [getattr(p, "text", None) or (p.get("text") if isinstance(p, dict) else None) for p in content]
            return " ".join(p for p in parts if p)
    return None


class ThreadIndex:
    """The ``ui_threads`` table on a shared ``aiosqlite`` connection."""

    def __init__(self, conn: aiosqlite.Connection) -> None:
        self._conn = conn
        self._ready = False
        self._lock = asyncio.Lock()

    async def setup(self) -> None:
        async with self._lock:
            if not self._ready:
                await self._conn.executescript(_SCHEMA)
                await self._conn.commit()
                self._ready = True

    async def get(self, thread_id: str) -> ThreadRecord | None:
        await self.setup()
        async with self._conn.execute(
            "SELECT thread_id, agent, user_id, title, created_at, updated_at "
            "FROM ui_threads WHERE thread_id = ?",
            (thread_id,),
        ) as cursor:
            row = await cursor.fetchone()
        return ThreadRecord(*row) if row else None

    async def touch(self, thread_id: str, *, agent: str, user_id: str, title: str) -> None:
        """Insert the thread on its first run; later runs only bump ``updated_at``."""
        await self.setup()
        now = time.time()
        await self._conn.execute(
            "INSERT INTO ui_threads (thread_id, agent, user_id, title, created_at, updated_at) "
            "VALUES (?, ?, ?, ?, ?, ?) "
            "ON CONFLICT(thread_id) DO UPDATE SET updated_at = excluded.updated_at",
            (thread_id, agent, user_id, title_from_text(title), now, now),
        )
        await self._conn.commit()

    async def list(self, *, user_id: str, agent: str, limit: int = 50) -> list[ThreadRecord]:
        await self.setup()
        async with self._conn.execute(
            "SELECT thread_id, agent, user_id, title, created_at, updated_at "
            "FROM ui_threads WHERE user_id = ? AND agent = ? "
            "ORDER BY updated_at DESC LIMIT ?",
            (user_id, agent, limit),
        ) as cursor:
            rows = await cursor.fetchall()
        return [ThreadRecord(*row) for row in rows]

    async def rename(self, thread_id: str, title: str) -> None:
        await self.setup()
        await self._conn.execute(
            "UPDATE ui_threads SET title = ? WHERE thread_id = ?",
            (title_from_text(title), thread_id),
        )
        await self._conn.commit()

    async def delete(self, thread_id: str) -> None:
        await self.setup()
        await self._conn.execute("DELETE FROM ui_threads WHERE thread_id = ?", (thread_id,))
        await self._conn.commit()


def _collect_interrupts(tasks: Any) -> list[Any]:
    interrupts: list[Any] = []
    for task in tasks or ():
        interrupts.extend(getattr(task, "interrupts", None) or ())
    return interrupts


async def replay_events(agent: Any, thread_id: str) -> list[BaseEvent]:
    """AG-UI events that rebuild a thread's chat view from its checkpoint.

    ``agent`` is the front agent's ``ag_ui_langgraph.LangGraphAgent`` with its
    real graph (the page's view wrapper). Mirrors a live run's tail: a state
    snapshot filtered to the output keys, a messages snapshot without the
    adapter's placeholder tool results, then RUN_FINISHED, with the interrupt
    outcome when the thread waits at a gate.
    """
    config = {"configurable": {"thread_id": thread_id}}
    snapshot = await agent.graph.aget_state(config)
    values = dict(snapshot.values or {})
    run_id = f"replay-{uuid.uuid4()}"

    output_keys = (agent.get_schema_keys(config) or {}).get("output")
    state = (
        filter_object_by_schema_keys(values, [*DEFAULT_SCHEMA_KEYS, *output_keys])
        if output_keys
        else values
    )
    state.pop("messages", None)
    messages = agent._filter_orphan_tool_messages(values.get("messages", []))

    events: list[BaseEvent] = [
        RunStartedEvent(type=EventType.RUN_STARTED, thread_id=thread_id, run_id=run_id),
        StateSnapshotEvent(type=EventType.STATE_SNAPSHOT, snapshot=make_json_safe(state)),
        MessagesSnapshotEvent(
            type=EventType.MESSAGES_SNAPSHOT, messages=langchain_messages_to_agui(messages)
        ),
    ]
    interrupts = _collect_interrupts(snapshot.tasks)
    if interrupts:
        events.extend(
            agent._emit_interrupt_finish(thread_id=thread_id, run_id=run_id, lg_interrupts=interrupts)
        )
    else:
        events.append(RunFinishedEvent(type=EventType.RUN_FINISHED, thread_id=thread_id, run_id=run_id))
    return events
