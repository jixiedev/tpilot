"""Metric catalog lookups and the search_metric_catalog / find_models_metrics tools."""

from __future__ import annotations

import json
from types import SimpleNamespace

import pytest
from langchain_core.utils.function_calling import convert_to_openai_function

from tahoepilot.tools.data import metrics as M


def test_catalog_files_are_consistent() -> None:
    roots = M.load_roots()
    members = M.load_members()
    models, by_root_member = M.load_root_member_assign()
    assert roots and members and models
    assert set(members) <= set(roots)
    known_pairs = {(m.root_id, m.member_id) for ms in members.values() for m in ms}
    for root_id, member_id in by_root_member:
        if root_id == M.UNASSIGNED_ROOT:
            continue
        assert (root_id, member_id) in known_pairs, (root_id, member_id)
    for name in models:
        assert M.load_model(name) is not None, f"missing yml for {name}"


def test_lookup_sorted_by_ratio_and_not_mutated() -> None:
    first = M.lookup_models_metrics("gmv", "sum_excl_ltd")
    ratios = [a.related_ratio for _, a in first]
    assert ratios == sorted(ratios, reverse=True)
    assert M.lookup_models_metrics("no_such_root", "x") == []
    _, by_root_member = M.load_root_member_assign()
    assert ("no_such_root", "x") not in by_root_member
    assert M.lookup_models_metrics("gmv", "sum_excl_ltd") == first


def test_search_roots_matches_aliases_and_chinese() -> None:
    result = json.loads(M.search_metric_catalog.invoke({"pattern": "成交总额"}))
    assert "gmv" in [row["root_id"] for row in result["rows"]]


def test_search_members_of_root_default_first() -> None:
    result = json.loads(M.search_metric_catalog.invoke({"scope": "members", "root_id": "gmv"}))
    rows = result["rows"]
    assert rows and all(row["root_id"] == "gmv" for row in rows)
    assert rows[0]["is_default"] is True


def test_search_invalid_regex_falls_back_to_literal() -> None:
    result = json.loads(M.search_metric_catalog.invoke({"pattern": "gmv("}))
    assert result["match_count"] == 0


def test_search_rejects_bad_scope_and_unknown_root() -> None:
    with pytest.raises(ValueError):
        M.search_metric_catalog_impl("gmv", scope="tables")
    with pytest.raises(ValueError):
        M.search_metric_catalog_impl("", scope="members", root_id="no_such_root")


def test_find_cards_have_table_card_shape() -> None:
    cards, message = M.find_models_metrics_cards("gmv", "sum_excl_ltd")
    assert cards, message
    card = cards[0]
    for key in ("name", "physical_tables", "columns", "metrics", "cte", "agg_time_dimension"):
        assert key in card
    assert card["matched_chunk_type"] == "metric_catalog"
    assert card["matched_metrics"] and card["related_ratio"] == max(
        m["related_ratio"] for m in card["matched_metrics"]
    )
    assert len({c["name"] for c in cards}) == len(cards)


@pytest.mark.parametrize(
    ("root_id", "member_id", "hint"),
    [
        ("no_such_root", "x", "fetch_related_models"),
        (M.UNASSIGNED_ROOT, M.UNASSIGNED_ROOT, "fetch_related_models"),
        ("gmv", "no_such_member", "sum_excl_ltd"),
    ],
)
def test_find_unknown_pairs_explain_next_step(root_id: str, member_id: str, hint: str) -> None:
    cards, message = M.find_models_metrics_cards(root_id, member_id)
    assert cards == []
    assert hint in message


def test_find_tool_stages_cards_for_commit() -> None:
    runtime = SimpleNamespace(state={"staging_cards": [{"staging_id": "old_1", "name": "old"}]}, tool_call_id="c1")
    command = M.find_models_metrics.func("gmv", "sum_excl_ltd", limit=3, runtime=runtime)
    staging = command.update["staging_cards"]
    assert staging[0]["staging_id"] == "old_1"
    assert len(staging) == 4 and all(c.get("staging_id") for c in staging)
    summary = json.loads(command.update["messages"][0].content)
    assert [ref["staging_id"] for ref in summary["staged"]] == [c["staging_id"] for c in staging[1:]]
    assert "preference" in summary["message"]


def test_tool_schemas_are_provider_safe() -> None:
    for t in (M.search_metric_catalog, M.find_models_metrics):
        props = convert_to_openai_function(t)["parameters"]["properties"]
        for spec in props.values():
            assert "enum" not in spec and "anyOf" not in spec and "const" not in spec


def test_catalog_holds_hive_and_tableau_models() -> None:
    models, _ = M.load_root_member_assign()
    databases = {M.load_model(name).db for name in models}
    assert "semantic_bi" in databases and {"core_data", "wish"} <= databases
    assert "dau_attribution" in models and "audit__93b98736_b3a7_c8" in models
    assert len(M.load_roots()) > 75  # Hive roots plus the ones the Tableau models added
    assert M.catalog_names() == ["default"] and M.active_catalog() == "default"


def test_use_catalog_rejects_unknown_names() -> None:
    with pytest.raises(ValueError, match="unknown metric catalog"):
        with M.use_catalog("no_such_catalog"):
            pass
    with pytest.raises(ValueError):
        M.metric_catalog_tools("no_such_catalog")


def test_tableau_card_is_semantic_bi_with_source_tables() -> None:
    models, _ = M.load_root_member_assign()
    take_rate = next(a for a in models["audit__93b98736_b3a7_c8"][1] if a.metric == "take_rate")
    cards, message = M.find_models_metrics_cards(take_rate.root_id, take_rate.member_id, limit=20)
    card = next((c for c in cards if c["name"] == "audit__93b98736_b3a7_c8"), None)
    assert card is not None, message
    assert card["physical_tables"] == ["semantic_bi.audit__93b98736_b3a7_c8"]
    assert "analytics.daily_rev_tahoe" in card["source_tables"]


def test_hive_card_has_no_source_tables() -> None:
    cards, _ = M.find_models_metrics_cards("gmv", "sum_excl_ltd", limit=20)
    hive = next(c for c in cards if c["name"] == "fact_trans_detail")
    assert hive["physical_tables"] == ["wish.fact_trans_detail"] and hive["source_tables"] == []


def test_pinned_tools_read_their_catalog(tiny_metric_catalog: str) -> None:
    pinned = {t.name: t for t in M.metric_catalog_tools(tiny_metric_catalog)}
    assert set(pinned) == M.CATALOG_TOOL_NAMES
    assert json.loads(pinned["search_metric_catalog"].invoke({"pattern": "zz_tiny"}))["match_count"] == 1
    assert json.loads(M.search_metric_catalog.invoke({"pattern": "zz_tiny"}))["match_count"] == 0
    assert "zz_tiny" in pinned["search_metric_catalog"].description
    described = json.loads(pinned["describe_metric_models"].invoke({"root_id": "zz_tiny", "member_id": "only"}))
    assert [m["name"] for m in described["models"]] == ["fct_dau"]
    assert pinned["find_models_metrics"].args.keys() == M.find_models_metrics.args.keys()
    assert M.active_catalog() == "default"  # the pinned call does not leak its catalog


def test_pin_metric_catalog_replaces_only_catalog_tools(tiny_metric_catalog: str) -> None:
    other = M.TOOLS[0].model_copy(update={"name": "other_tool"})
    tools = M.pin_metric_catalog([*M.TOOLS, other], tiny_metric_catalog)
    assert [t.name for t in tools] == [*(t.name for t in M.TOOLS), "other_tool"]
    assert tools[-1] is other and all(t is not o for t, o in zip(tools, M.TOOLS))


def test_catalog_folders_merge_in_order(tmp_path, monkeypatch) -> None:
    from tahoepilot.settings.semantic_config import CatalogFiles, SemanticPaths

    base, extra = tmp_path / "base", tmp_path / "extra"
    for folder in (base, extra):
        folder.mkdir()
    header_root = "root_id|root_zh|kind|definition|not_a|aliases\n"
    header_member = "root_id|member_id|member_zh|definition|is_default|scope_filter|time_basis|attribution|aliases\n"
    (base / "final_root.csv").write_text(header_root + "a|A|count|old||\n")
    (base / "root_member.csv").write_text(header_member + "a|x|X|old|Y||||\n")
    (base / "root_member_assign.json").write_text(json.dumps({"models": []}))
    (extra / "final_root.csv").write_text(header_root + "a|A|count|new||\nb|B|count|b root||\n")
    (extra / "root_member.csv").write_text(header_member + "a|x|X|new|Y||||\nb|y|Y|b member|Y||||\n")
    metric = {"metric": "m", "root_id": "b", "member_id": "y", "related_ratio": 0.9, "agg": "sum",
              "kind": "count", "confidence": "high", "metric_description": "", "evidence": ""}
    (extra / "root_member_assign.json").write_text(
        json.dumps({"models": [{"model": "t", "model_description": "", "metrics": [metric]}]})
    )
    paths = SemanticPaths(
        models_dir=tmp_path, metric_root=base / "final_root.csv", metric_member=base / "root_member.csv",
        metric_assign=base / "root_member_assign.json",
        catalogs={"base": (CatalogFiles.in_folder(base),),
                  "both": (CatalogFiles.in_folder(base), CatalogFiles.in_folder(extra))},
        default_catalog="base",
    )
    monkeypatch.setattr(M, "get_semantic_paths", lambda: paths)
    M.clear_catalog_cache()
    try:
        assert M.load_roots()["a"].definition == "old" and "b" not in M.load_roots()
        with M.use_catalog("both"):
            assert M.load_roots()["a"].definition == "new" and "b" in M.load_roots()
            assert [m.definition for m in M.load_members()["a"]] == ["new"]
            assert [a.model for a in M.load_root_member_assign()[1][("b", "y")]] == ["t"]
    finally:
        M.clear_catalog_cache()
