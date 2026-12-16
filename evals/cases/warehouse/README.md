# Warehouse evals

Cases for the Warehouse agent (`config/agents/warehouse.toml`): given a data question, does it find the model and metric that answer it, and write SQL for it? Every batch here is a *golden query* batch.

```bash
uv run python -m evals -a warehouse                     # all three batches
uv run python -m evals -a warehouse -g golden_query      # one batch
```

## How a case runs

Each question ends with the same instruction: answer from the metric catalog and table schemas only, do not request SQL approval, do not run SQL, and reply with one JSON object:

```json
{"models_selected": ["<database>.<table>[.<metric>]"], "proposed_sql": ["<one read-only Trino query>"]}
```

The agent works with the catalog tools (`search_metric_catalog`, `find_models_metrics`), table schemas (`trino_desc_table`, `trino_list_*`), DataHub docs and lineage, and `trino_explain`. The gate tools `request_sql_approval` and `run_sql` are forbidden, and `run.gate_reply: "stop"` ends the turn if the gate is reached anyway. Nothing is executed on Trino except EXPLAIN.

All batches run on the one metric catalog in `config/metrics/` (39 Hive models, 80 Tableau models).

## Batches

| Batch | Cases | What a case asks | Correct answer |
| --- | --- | --- | --- |
| `find_table` | 52 | Which table answers a data question, described by its grain, filters and purpose; 22 also name a look-alike table to avoid | One Hive table, `<db>.<table>` |
| `find_metric` | 19 | Which metric (on which table) answers the question | One Hive metric, `<db>.<table>.<metric>` |
| `golden_query` | 149 | A business question about one member (one measurement recipe) of the metric ontology | Any model whose metric computes it: a Hive model (`<db>.<table>.<metric>`) or a Tableau model (`semantic_bi.<model>.<metric>`) |

- `find_table` and `find_metric` were ported from the `ci-add-golden-query-benchmark` branch (Hive golden queries); the last full run (2026-11-20) averaged 0.981. See [`results/warehouse/README.md`](../../results/warehouse/README.md).
- `golden_query` comes from docorder's `examples/data-governance/golden_query` job and is built with `scripts/build_golden_batch.py`. `kind` is `<coverage>:<target kind>`: `hive_only:hive` (49), `tableau_only:tableau` (50), `both:hive` (25), `both:tableau` (25). `coverage` says which kinds of model compute the member; the target is the model the question was written around. The job's README explains how the cases were written and checked.

## Scoring

A case's score is the mean of the checks it turns on (each 0 to 1). A crashed or cancelled run scores 0. The batch's `Average score` is the mean over cases (and over LLMs when a case runs on several).

| Check | Key in the case | `find_table` / `find_metric` | `golden_query` | Score |
| --- | --- | --- | --- | --- |
| `answer` | `answer.models_selected` | ✓ | ✓ | 1 when `models_selected` holds the expected value. `golden_query` uses `{"any_of": [[a], [b], ...]}`: any one accepted model is enough. No JSON in the reply: 0 |
| `tables` | `expected_tables` | ✓ | – | `score_sequence` over the model Warehouse settled on (its reviewed-SQL tables, else the models it staged), by model name: 1 when the expected one is there |
| `sql_tables` | `expected_sql_tables` | ✓ | ✓ | Share of the expected tables that `proposed_sql` reads after `FROM` / `JOIN` (catalog prefix ignored). `golden_query` gives one table set per accepted model (`any_of`) and scores the closest set. No SQL: 0 |
| `sql_compiles` | `expect_sql_compiles: true` | ✓ | ✓ | Share of the `proposed_sql` statements Trino can plan (`EXPLAIN`). No SQL: 0 |
| `tool_policy` | `allowed_tools` / `forbidden_tools` | ✓ | ✓ | 1 when every tool call is allowed and none is a gate tool, else 0 |
| `economy` | `max_tool_calls: 12` | ✓ | ✓ | 1 at 12 tool calls or fewer, else `1 - over/12` (15 calls: 0.75; 24 or more: 0) |

So a `find_*` case averages six checks and a `golden_query` case five.

`reference_sql` (reference SQL on Hive tables) and `notes` are stored with each case but not scored.

What the checks do not cover: `sql_tables` and `sql_compiles` look at table names and plannability, not at filters, joins or aggregation. A reply can name the right model, read the right table, compile, and still compute the wrong number. Running the agent's SQL and `reference_sql` on a fixed window and comparing the results would test that; it is not implemented.

## Example

`golden_query/find_home_tab_a2c_attributed_gmv_by_day` (`tableau_only:tableau`):

- Question: "What is the daily GMV on the Home page, broken out by Home tab, where each purchase is credited to the shopper's most recent add-to-cart of the same item within the previous 30 days and counted on the transaction day?"
- Accepted: `semantic_bi.homepage_by_tab__e8de6018_190d_2b.gmv`. Expected SQL tables: `consumer.daily_user_page_module_activity` (the Tableau model's source table; `semantic_bi` is not on Trino).
- One run: the right model, SQL on the right table that used `ILIKE` (not Trino syntax), 17 tool calls.

| answer | sql_tables | sql_compiles | tool_policy | economy | Score |
| --- | --- | --- | --- | --- | --- |
| 1.0 | 1.0 | 0.0 | 1.0 | 0.58 | 0.72 |

All checks weigh the same, so read `answer` on its own as well as the average: a wrong model with clean, fast SQL still scores 0.8.
