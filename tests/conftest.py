from __future__ import annotations

import os
from pathlib import Path

# Tests always read the repo's config/, whatever .env or the shell says.
os.environ["TAHOEPILOT_CONFIG_DIR"] = str(Path(__file__).resolve().parents[1] / "config")

import pytest  # noqa: E402

from tahoepilot.tools.data import hive, trino  # noqa: E402


@pytest.fixture(autouse=True)
def _reset_tool_thread_locals() -> None:
    """Clear per-thread HMS/Trino clients so mocks apply cleanly."""
    for module in (hive, trino):
        if hasattr(module._thread_local, "client"):
            del module._thread_local.client
        if hasattr(module._thread_local, "conn"):
            del module._thread_local.conn
        if hasattr(module._thread_local, "conns"):
            del module._thread_local.conns


@pytest.fixture(autouse=True)
def _login_off_by_default():
    """Run with the web login off unless a test turns it on.

    config/server.toml may enable ``[auth]``; endpoint tests that are not about
    login must not need a session token. A private MonkeyPatch keeps the
    tests' own ``monkeypatch`` fixture in its usual setup/teardown order.
    """
    import sys

    from tahoepilot.settings.server_config import AuthConfig

    off = AuthConfig(enabled=False)
    patcher = pytest.MonkeyPatch()
    for name in ("tahoepilot.server.auth", "tahoepilot.server.app"):
        module = sys.modules.get(name)
        if module is not None and hasattr(module, "auth_config"):
            patcher.setattr(module, "auth_config", lambda: off)
    yield
    patcher.undo()


@pytest.fixture
def tiny_metric_catalog(tmp_path, monkeypatch):
    """A second metric catalog, ``tiny``, next to the shipped one (``default``).

    It has one root, ``zz_tiny`` (member ``only``), with one Hive model on it
    (``fct_dau``), so a test can tell which catalog a lookup read.
    """
    import json

    from tahoepilot.settings import semantic_config
    from tahoepilot.tools.data import metrics

    shipped = semantic_config.get_semantic_paths()
    folder = tmp_path / "tiny"
    folder.mkdir()
    (folder / "final_root.csv").write_text(
        "root_id|root_zh|kind|definition|not_a|aliases\nzz_tiny|小|count|A tiny test root||\n"
    )
    (folder / "root_member.csv").write_text(
        "root_id|member_id|member_zh|definition|is_default|scope_filter|time_basis|attribution|aliases\n"
        "zz_tiny|only|只|The only member|Y||||\n"
    )
    metric = {"metric": "dau", "root_id": "zz_tiny", "member_id": "only", "related_ratio": 1.0,
              "agg": "count_distinct", "kind": "count", "confidence": "high",
              "metric_description": "tiny", "evidence": "tiny"}
    (folder / "root_member_assign.json").write_text(
        json.dumps({"models": [{"model": "fct_dau", "model_description": "", "metrics": [metric]}]})
    )
    paths = semantic_config.SemanticPaths(
        models_dir=shipped.models_dir,
        metric_root=shipped.metric_root,
        metric_member=shipped.metric_member,
        metric_assign=shipped.metric_assign,
        catalogs={**shipped.catalogs, "tiny": (semantic_config.CatalogFiles.in_folder(folder),)},
        default_catalog=shipped.default_catalog,
    )
    monkeypatch.setattr(metrics, "get_semantic_paths", lambda: paths)
    metrics.clear_catalog_cache()
    yield "tiny"
    metrics.clear_catalog_cache()
