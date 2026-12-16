"""Build the ``warehouse/golden_query`` eval batch from docorder's golden_query output.

Input: ``golden_query_eval.json`` (docorder
``examples/data-governance/golden_query/runs/.staging``). Each case is a business question
about one member of the metric ontology, with ``expected_models``: every model metric that
answers it, Hive (``<hive db>.<table>.<metric>``) or Tableau (``semantic_bi.<model>.<metric>``),
the target first; ``expected_tables``: the Hive tables the reference SQL reads; and
``expected_sql``: reference SQL on those Hive tables.

Output: ``evals/cases/warehouse/golden_query.json``. The question text is kept; its closing
reply instruction is replaced with Warehouse's JSON reply. Scores: the selected metric is any
of ``expected_models``; the proposed SQL reads ``expected_tables`` and compiles on Trino
(EXPLAIN only); no gate tool; a 12-call budget. ``--with-sql-result`` also turns on
``sql_result`` (off by default). When a case accepts several models,
``expected_sql_tables`` lists one table set per model (``any_of``) and the closest one is scored. ``kind`` is ``<coverage>:<target kind>``
(``hive_only:hive``, ``tableau_only:tableau``, ``both:hive``, ``both:tableau``).

Usage::

    uv run python scripts/build_golden_batch.py \\
        ~/sbox/docorder/examples/data-governance/golden_query/runs/.staging/golden_query_eval.json
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "evals" / "cases" / "warehouse" / "golden_query.json"
CATALOG = ROOT / "config" / "metrics" / "root_member_assign.json"
REPLY_MARKER = " Reply with only"

TAIL = (
    "Answer from the metric catalog and table schemas only: do not request SQL approval and do "
    "not run any SQL. A model is a Hive model (answer with its Hive table: "
    "<database>.<table>.<metric>) or a Tableau model (answer semantic_bi.<model>.<metric>). "
    "semantic_bi is not a schema on Trino: for a Tableau model, write the SQL on the Hive tables "
    "it reads (its source_tables), inlining its logic. "
    "Reply with a single JSON object only, with no markdown fences and no other text: "
    '{"models_selected": ["<database>.<table>.<metric>"], '
    '"proposed_sql": ["<one read-only Trino SQL query on Hive tables that answers the question>"]}. '
    'If you cannot determine them, leave the lists empty: {"models_selected": [], "proposed_sql": []}.'
)
DEFAULTS = {
    "allowed_tools": [
        "compact_context",
        "datahub_get_lineage",
        "datahub_get_lineage_paths_between",
        "datahub_get_table_docs",
        "find_models_metrics",
        "read_offloaded_file",
        "search_metric_catalog",
        "trino_desc_table",
        "trino_explain",
        "trino_list_schemas",
        "trino_list_tables",
    ],
    "forbidden_tools": ["request_sql_approval", "run_sql"],
    "max_tool_calls": 12,
    "expect_sql_compiles": True,
}


def _question(case: dict) -> str:
    cut = case["query"].find(REPLY_MARKER)
    if cut < 0:
        raise SystemExit(f"{case['name']}: no reply instruction ({REPLY_MARKER.strip()!r}) to replace")
    return case["query"][:cut].rstrip()


def _tableau_tables() -> dict[str, list[str]]:
    """``semantic_bi.<model>`` -> the Hive tables the Tableau model reads, from the catalog."""
    models = json.loads(CATALOG.read_text(encoding="utf-8"))["models"]
    return {
        f"{m['database']}.{m['model']}": [t.lower() for t in (m.get("tableau") or {}).get("physical_tables") or []]
        for m in models
        if m["kind"] == "tableau"
    }


def _table_sets(case: dict, tableau: dict[str, list[str]]) -> dict | list:
    """The Hive tables each accepted answer's SQL would read: the reference SQL's tables for
    the target, the Hive table for another Hive answer, the source tables for another
    Tableau answer. One set is a plain list; several are ``{"any_of": [...]}``."""
    sets = [case["expected_tables"]]
    for answer in case["expected_models"][1:]:
        table = answer.rsplit(".", 1)[0]
        tables = tableau.get(table) if table.startswith("semantic_bi.") else [table]
        if tables and tables not in sets:
            sets.append(tables)
    return sets[0] if len(sets) == 1 else {"any_of": sets}


def build(source: Path, *, with_sql_result: bool = False) -> int:
    payload = json.loads(source.read_text(encoding="utf-8"))
    tableau = _tableau_tables()
    cases = []
    for case in payload["cases"]:
        expected = case["expected_models"]
        cases.append(
            {
                "name": case["name"],
                "kind": f"{case['coverage']}:{case['target_kind']}",
                "query": f"{_question(case)} {TAIL}",
                "answer": {"models_selected": {"any_of": [[answer] for answer in expected]}},
                "expected_sql_tables": _table_sets(case, tableau),
                "reference_sql": case["expected_sql"],
                "notes": (
                    f"Member {case['root_id']}/{case['member_id']}. Accepted: {', '.join(expected)}. "
                    "From docorder examples/data-governance/golden_query."
                ),
            }
        )
    batch = {
        "description": (
            "Golden queries from the metric ontology: a business question about one member, answered "
            "by any model whose metric computes it (Hive or Tableau). Warehouse answers directly, without "
            "the SQL review gate, as {\"models_selected\": [...], \"proposed_sql\": [...]}. Scores that the "
            "selected metric is one of the accepted models, that the proposed SQL reads the Hive tables of an "
            "accepted model and compiles on Trino (EXPLAIN only), that no gate tool was used, and a 12-call budget."
        ),
        "models": payload.get("models") or ["MiniMax-M3"],
        "run": {"gate_reply": "stop"},
        # sql_result runs both SQLs on Trino and compares the numbers; off unless asked for.
        "defaults": {**DEFAULTS, **({"expect_sql_result": True} if with_sql_result else {})},
        "cases": cases,
    }
    OUT.write_text(json.dumps(batch, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    return len(cases)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.split("\n", 1)[0])
    parser.add_argument("source", type=Path, help="docorder golden_query_eval.json")
    parser.add_argument(
        "--with-sql-result",
        action="store_true",
        help="also score sql_result: run the reply's SQL and reference_sql on Trino and compare (off by default)",
    )
    args = parser.parse_args()
    count = build(args.source.expanduser(), with_sql_result=args.with_sql_result)
    print(f"{count} cases -> {OUT.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
