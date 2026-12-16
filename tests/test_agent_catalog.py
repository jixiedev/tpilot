"""Tests for ``AgentCatalog``."""

from __future__ import annotations

from unittest.mock import AsyncMock, MagicMock

import pytest

from tahoepilot.agent.agent import BaseAgent
from tahoepilot.agent.catalog import AgentCatalog, AgentCatalogSettings
from tahoepilot.memory.profile_store import FileProfileStore


@pytest.mark.asyncio
async def test_catalog_create_invokes_registry_factory(tmp_path) -> None:
    store = FileProfileStore(tmp_path)
    built = MagicMock(spec=BaseAgent)
    built.graph = None
    built.build_graph = MagicMock()

    factory = AsyncMock(return_value=built)
    original = AgentCatalog._factories["knowledge"]
    AgentCatalog._factories["knowledge"] = factory
    try:
        catalog = AgentCatalog(
            AgentCatalogSettings.for_agent("knowledge", profile_store=store, max_tool_calls=5)
        )
        agent = await catalog.create("knowledge")
    finally:
        AgentCatalog._factories["knowledge"] = original

    assert agent is built
    factory.assert_awaited_once()
    call_kwargs = factory.await_args.kwargs
    assert call_kwargs["profile_store"] is store
    assert call_kwargs["agent_config"].run_context["max_tool_calls"] == 5
    assert "run_context" not in call_kwargs
    assert "tools" in call_kwargs
    built.build_graph.assert_called_once()


@pytest.mark.asyncio
async def test_catalog_get_or_create_caches(tmp_path) -> None:
    store = FileProfileStore(tmp_path)
    built = MagicMock(spec=BaseAgent)
    built.graph = None
    built.build_graph = MagicMock()

    factory = AsyncMock(return_value=built)
    original = AgentCatalog._factories["lead"]
    AgentCatalog._factories["lead"] = factory
    try:
        catalog = AgentCatalog(
            AgentCatalogSettings.for_agent("lead", profile_store=store)
        )
        first = await catalog.get_or_create("lead")
        second = await catalog.get_or_create("lead")
    finally:
        AgentCatalog._factories["lead"] = original

    assert first is second
    assert factory.await_count == 1


@pytest.mark.asyncio
async def test_catalog_create_pins_the_metric_catalog(tmp_path, tiny_metric_catalog) -> None:
    """run_context metric_catalog swaps the catalog tools for ones pinned to that catalog."""
    built = MagicMock(spec=BaseAgent)
    built.graph = None
    built.build_graph = MagicMock()
    factory = AsyncMock(return_value=built)
    original = AgentCatalog._factories["warehouse"]
    AgentCatalog._factories["warehouse"] = factory
    try:
        catalog = AgentCatalog(
            AgentCatalogSettings.for_agent("warehouse", profile_store=FileProfileStore(tmp_path))
        )
        await catalog.create("warehouse")
        flat = AgentCatalog.flatten_tools
        buckets = factory.await_args.kwargs["tools"]
        default_tools = {t.name: t for t in flat(buckets, *buckets)}
        await catalog.create("warehouse", run_context={"metric_catalog": tiny_metric_catalog})
        buckets = factory.await_args.kwargs["tools"]
        pinned_tools = {t.name: t for t in flat(buckets, *buckets)}
    finally:
        AgentCatalog._factories["warehouse"] = original

    assert set(pinned_tools) == set(default_tools)
    search = "search_metric_catalog"
    assert "zz_tiny" not in default_tools[search].description  # the shipped catalog's roots
    assert "zz_tiny" in pinned_tools[search].description  # the tiny catalog's roots
    assert pinned_tools["trino_desc_table"] is default_tools["trino_desc_table"]
