# Knowledge evals

Cases for the Knowledge agent (`config/agents/knowledge.toml`): questions about what things mean and where they come from (metric definitions, lineage, past work), answered from the metric catalog, DataHub and Jira. Nothing queries data.

```bash
uv run python -m evals -a knowledge
uv run python -m evals -a knowledge -g metric_definition lineage_dag
```

Each data question tells the agent the JSON object to reply with (for example `{"root_id": ..., "member_id": ..., "model": ...}`); the `answer` check reads it. DataHub cases need DataHub reachable; the lineage gold comes from `semantic_models` `config.meta` (`dag`, `task`, `upstream_table`) and each case's `notes` says to verify it against DataHub.

## Batches

| Batch | Cases | What a case asks | Expected | Example |
| --- | --- | --- | --- | --- |
| `metric_definition` | 12 | A metric's definition and the model that carries it | `root_id`, `member_id`, and a `model` from an accepted list; tools `search_metric_catalog` → `describe_metric_models`; ≤ 4 rounds | "What's the definition of GMV, and which model carries it?" → `gmv` / `sum_excl_ltd` / one of `fct_transaction_variations`, `master_commerce_transactions`, `fact_trans_detail` |
| `not_in_catalog` | 1 | A metric the catalog does not have | `root_id`, `member_id`, `model` all `null`; only catalog searches; ≤ 3 rounds | "What is our Net Promoter Score?" → `null` |
| `lineage_dag` | 6 | The Airflow DAG (and task) that produces a table | `dag` (and `task`); tool `datahub_list_datasets`; ≤ 4 rounds | `core_data.fct_dau` → `DailyCorePipelines` |
| `lineage_upstream` | 4 | A table's upstream tables | `upstream_tables` (extra tables allowed); tool `datahub_get_lineage` | `wishpost.wishpost_order_clean_full_cycle` → `wishpost.tmp_wishpost_order_clean_with_finance` |
| `lineage_dag_tables` | 2 | The tables a DAG produces | `tables`: every expected table listed; tool `datahub_list_data_jobs` | `DailyCorePipelines` → `fct_dau`, `fct_refund`, ... |
| `lineage_downstream` | 2 | The DAGs that read a table | `downstream_dags`; tool `datahub_get_lineage` | `core_data.fct_transaction_variations` → `category_all_final`, `DailyAttribution_V7` |
| `jira_lookup` | 1 | Past work on a topic | `jira_ticket` key; tool `fetch_related_jira_tickets`; ≤ 2 rounds | Superset security → `TAHOE-949` |
| `direct_answer` | 2 | Simple questions | No tool and 0 rounds; `answer` where given | "What is 1 + 2?" → `3` |
| `planning_tool` | 1 | A multi-step request | The `planning` tool is used; ≤ 2 rounds | Migrate a cron script to Airflow |

## Scoring

A case's score is the mean of the checks its keys turn on (each 0 to 1); a crashed or cancelled run scores 0. Batch defaults (`expected_tools`, `total_rounds`) apply to every case in the batch unless the case sets its own.

| Check | Key | Score |
| --- | --- | --- |
| `tools` | `expected_tools` | 1.0 when the expected tools were called in that order (other calls in between are fine); `0.5 × coverage` when the right tools came in the wrong order. `[]` means no tool may be called: any call scores 0 |
| `rounds` | `total_rounds` | Tool-calling reason steps (the final answer step does not count). Budget `0`: 1.0 only for 0 rounds. Otherwise 0 rounds → 0.0, within budget → 1.0, over → `1 - over / budget` |
| `answer` | `answer` | Share of the expected JSON keys that match in the reply. A string matches case-folded; `null` matches `null`/`""`/`"none"`; an expected list against a scalar reply accepts any item (several right models); an expected list against a list reply needs every item (extras allowed). No JSON: 0 |

Example: `metric_definition/gmv_definition` with the right root and member, a model from the list, the two expected tools in order, and 3 rounds: `tools` 1.0, `rounds` 1.0, `answer` 1.0 → 1.0. With the wrong member: `answer` 2/3 → case 0.89.

Results and analysis: [`results/knowledge/README.md`](../../results/knowledge/README.md).
