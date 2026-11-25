"""Chat history: the ``ui_threads`` index and the /threads endpoints."""

from __future__ import annotations

import pytest

pytest.importorskip("fastapi")
pytest.importorskip("ag_ui")

import aiosqlite  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402

from tahoepilot.server import app as agui_server  # noqa: E402
from tahoepilot.server.app import AguiRuntime, CheckpointStore  # noqa: E402
from tahoepilot.settings.server_config import AuthConfig  # noqa: E402
from tahoepilot.server.threads import (  # noqa: E402
    TITLE_MAX_CHARS,
    UNTITLED,
    ThreadIndex,
    first_user_text,
    title_from_text,
)
from tests.test_databot_graph import PHASE_PREPARE_SQL, _seed, compiled_graph  # noqa: E402,F401


def test_title_is_one_line_and_capped():
    assert title_from_text("  how many\n orders  yesterday? ") == "how many orders yesterday?"
    assert title_from_text("") == UNTITLED
    long = title_from_text("x" * 500)
    assert len(long) == TITLE_MAX_CHARS and long.endswith("…")


def test_first_user_text_skips_other_roles():
    from types import SimpleNamespace as M

    messages = [M(role="system", content="sys"), M(role="user", content="hi"), M(role="user", content="later")]
    assert first_user_text(messages) == "hi"
    assert first_user_text([]) is None


async def test_index_keeps_first_title_and_orders_newest_first(tmp_path):
    async with aiosqlite.connect(tmp_path / "c.sqlite") as conn:
        index = ThreadIndex(conn)
        await index.touch("t1", agent="lead", user_id="alice", title="first question")
        await index.touch("t2", agent="lead", user_id="alice", title="second question")
        await index.touch("t3", agent="databot", user_id="alice", title="other page")
        await index.touch("t4", agent="lead", user_id="bob", title="bob's")
        await index.touch("t1", agent="lead", user_id="alice", title="ignored on update")

        rows = await index.list(user_id="alice", agent="lead")
        assert [r.thread_id for r in rows] == ["t1", "t2"]
        assert rows[0].title == "first question"
        assert rows[0].updated_at >= rows[0].created_at
        assert "user_id" not in rows[0].public() and rows[0].public()["id"] == "t1"

        await index.rename("t2", "renamed")
        assert (await index.get("t2")).title == "renamed"
        await index.delete("t2")
        assert await index.get("t2") is None


@pytest.fixture
def server(tmp_path, monkeypatch, compiled_graph):  # noqa: F811
    """The app with databot on a paused test graph and a temp history DB."""
    graph, _ = compiled_graph
    store = CheckpointStore(str(tmp_path / "checkpoints.sqlite"))
    monkeypatch.setattr(agui_server, "CHECKPOINTS", store)
    monkeypatch.setattr(agui_server, "auth_config", lambda: AuthConfig(enabled=False))
    monkeypatch.setattr(agui_server, "USER_HEADER", "x-tahoepilot-user")

    async def build():
        return graph, None

    runtime = AguiRuntime(agui_server._make_agent("databot"), build=build)
    monkeypatch.setattr(agui_server.app.state, "runtimes", {"databot": runtime})
    return graph, store


def _as(user: str) -> dict:
    return {"x-tahoepilot-user": user}


async def test_thread_endpoints_list_replay_rename_delete(server):
    graph, store = server
    config = {"configurable": {"thread_id": "th-1"}, "recursion_limit": 50}
    await graph.ainvoke(
        _seed(PHASE_PREPARE_SQL, approved_cards=[{"name": "o"}], draft_sql="SELECT 1", sql_validated=True),
        config=config,
    )
    await (await store.threads()).touch("th-1", agent="databot", user_id="alice", title="orders by day")

    client = TestClient(agui_server.app)
    listed = client.get("/agui/databot/threads", headers=_as("alice")).json()["threads"]
    assert [(t["id"], t["title"]) for t in listed] == [("th-1", "orders by day")]
    assert client.get("/agui/databot/threads", headers=_as("bob")).json() == {"threads": []}

    resp = client.get("/agui/databot/threads/th-1/events", headers=_as("alice"))
    assert resp.status_code == 200, resp.text
    events = resp.json()["events"]
    assert [e["type"] for e in events] == [
        "RUN_STARTED", "STATE_SNAPSHOT", "MESSAGES_SNAPSHOT", "RUN_FINISHED",
    ]
    assert events[0]["threadId"] == "th-1"
    assert events[1]["snapshot"]["draft_sql"] == "SELECT 1"
    # Paused at the SQL gate: the finish carries the interrupt, so the gate shows again.
    assert events[-1]["outcome"]["type"] == "interrupt"
    assert events[-1]["outcome"]["interrupts"]

    # Someone else's thread, or the wrong page, looks like no thread at all.
    assert client.get("/agui/databot/threads/th-1/events", headers=_as("bob")).status_code == 404
    assert client.patch("/agui/databot/threads/th-1", json={"title": "x"}, headers=_as("bob")).status_code == 404
    assert client.delete("/agui/databot/threads/th-1", headers=_as("bob")).status_code == 404

    renamed = client.patch("/agui/databot/threads/th-1", json={"title": "  Daily orders "}, headers=_as("alice"))
    assert renamed.json()["thread"]["title"] == "Daily orders"

    assert client.delete("/agui/databot/threads/th-1", headers=_as("alice")).json() == {"ok": True}
    assert client.get("/agui/databot/threads", headers=_as("alice")).json() == {"threads": []}
    await store.close()


async def test_unknown_thread_replays_404(server):
    _, store = server
    client = TestClient(agui_server.app)
    assert client.get("/agui/databot/threads/nope/events", headers=_as("alice")).status_code == 404
    await store.close()


async def test_run_records_thread_and_refuses_another_users_thread(server, monkeypatch):
    _, store = server
    await (await store.threads()).touch("th-2", agent="databot", user_id="alice", title="mine")

    runtime = agui_server.app.state.runtimes["databot"]
    await runtime.ensure_built()
    input_data = agui_server.RunAgentInput(
        thread_id="th-new", run_id="r", state={}, tools=[], context=[], forwarded_props={},
        messages=[{"id": "u1", "role": "user", "content": "top tables?"}],
    )
    await agui_server._record_run("databot", runtime, input_data, "alice")
    assert (await (await store.threads()).get("th-new")).title == "top tables?"

    from fastapi import HTTPException

    stolen = input_data.model_copy(update={"thread_id": "th-2"})
    with pytest.raises(HTTPException) as info:
        await agui_server._record_run("databot", runtime, stolen, "bob")
    assert info.value.status_code == 404
    with pytest.raises(HTTPException):
        await agui_server._record_run("lead", runtime, stolen, "alice")  # other page
    await store.close()
