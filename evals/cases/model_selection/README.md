# Model selection evals

Cases for the eval-only `model_selection` agent (`tahoepilot/agent/specialists/model_selection`): given a data question, which dbt model answers it? The agent only chooses a model and ends with a JSON choice (`model`, `alternatives`, `root_id`, `member_id`, `reason`). It measures how well a retrieval setup leads an LLM to the right model.

```bash
uv run python -m evals -a model_selection --variants rag hybrid --out evals/results/model_selection/<date>_<label>.json
```

## Variants

Every batch defines three variants; each case runs once per variant, with only that arm's tools and workflow prompt:

| Variant | Tools | Retrieval |
| --- | --- | --- |
| `rag` | `fetch_related_models` | vector search over the Qdrant dbt index |
| `catalog` | `search_metric_catalog`, `find_models_metrics` | metric root → member → assigned models; `null` when the catalog has nothing |
| `hybrid` | all three | catalog first, `fetch_related_models` as fallback |

`rag` and `hybrid` need Qdrant and the embedding models; `catalog` only reads `config/metrics/`.

## Batches

| Batch | Cases (`kind`) | What a case asks | Example → expected |
| --- | --- | --- | --- |
| `metric` | 41 | A metric question | "What was Wish's total GMV last month?" → any of `fct_transaction_variations`, `master_commerce_transactions`, `fact_trans_detail` |
| `lookalike` | 14 | A question where a similar-sounding model is wrong | "DAU yesterday, excluding bots" → `fct_dau` (not `fct_dau_w_bots`) |
| `entity` | 7 | A question about columns or entities, not a metric | "Which table records which third-party apps a merchant authorized?" → `wish__merchant_authorization` |
| `out_of_corpus` | 7 | No model answers it | "Facebook ad spend per country" → `null` |

Every batch sets `max_tool_calls: 4`.

## Scoring

A case's score per variant is the mean of its checks (each 0 to 1); a crashed or cancelled run scores 0.

| Check | Key | Score |
| --- | --- | --- |
| `selection` | `expected_models` | 1 when the reply's `model` (`db.` prefix and case ignored) is one of the expected models; `[]` expects `"model": null` |
| `recall` | `expected_models` | 1 when an expected model was among the candidates the tools staged; left out when `expected_models` is `[]` |
| `economy` | `max_tool_calls` | 1 within 4 tool calls, else `1 - over / 4` |

Example: `metric/gmv_last_month` on `catalog`, where the catalog staged `fact_trans_detail` and the agent chose it in 2 calls: `selection` 1, `recall` 1, `economy` 1 → 1.0. Choosing a staged but wrong model: `selection` 0 → 0.67.

With several variants the CLI prints a case × variant matrix of chosen models (`*` = accepted) and a per-variant table of each check's mean. Stored replies can be re-scored against the current cases without new LLM calls:

```bash
uv run python -m evals.selection_report --rescore evals/results/model_selection/69_*.json
```

Results and analysis: [`results/model_selection/README.md`](../../results/model_selection/README.md).
