# Metric catalog

One catalog for the Hive models and the Tableau models: an ontology of metric roots and members, and the placement of every model metric on it. `tahoepilot/tools/data/metrics.py` reads it (paths in `config/semantic.toml`); `search_metric_catalog`, `find_models_metrics` and `describe_metric_models` are its tools.

| File | Rows | Content |
| --- | --- | --- |
| `final_root.csv` | 176 | Roots (pipe-delimited): `root_id\|root_zh\|kind\|definition\|not_a\|aliases`. 75 come from the Hive models; 101 were added from the Tableau models |
| `root_member.csv` | 1,143 | Members of each root: `root_id\|member_id\|member_zh\|definition\|is_default\|scope_filter\|time_basis\|attribution\|aliases` |
| `root_member_assign.json` | 119 models | `{"models": [...]}`: 39 Hive models then 80 Tableau models. Each has `model`, `kind` (`hive` or `tableau`), `database`, `path`, `model_description`, `hive_table` (Hive) or `tableau` (project, workbook, `physical_tables`), and its metrics with `root_id`, `member_id`, `related_ratio`, `agg`, `kind`, `confidence`, `metric_description`, `evidence` |

Do not edit these files by hand. They are docorder's `model_assign` output (`examples/data-governance/model_assign/runs/.staging`), imported with:

```bash
uv run python scripts/import_semantic_layer.py \
    --assign-dir ~/sbox/docorder/examples/data-governance/model_assign/runs/.staging \
    --models-dir ~/wbox/data-governance/semantic_layer/models
```

The script also copies the catalog's models into `semantic_models/`: Hive models to `hive_models/<db>/`, Tableau models to `bi-models/semantic_bi/` (that folder is rewritten to hold exactly the catalog's Tableau models).

How the catalog was built (docorder `examples/data-governance`):

1. `hive_ontology`: roots, members and metric placements from 39 Hive models.
2. `tableau_ontology`: 80 Tableau models placed on it; the roots and members they needed were added (`TABLEAU_ONTOLOGY_MIN_WORKBOOKS=1`).
3. `model_assign`: every metric of the 39 Hive and 80 Tableau models placed again on the final ontology. `related_ratio` ranks the models that share a member: 1.0 for the exact recipe at the member's grain over the full history (mostly the Hive base facts), 0.9 pre-aggregated or extract-windowed, 0.8 an extra restriction or fixed time window, 0.7 an approximation.

Latest import: 674 Hive and 1,405 Tableau metric placements; 1,125 of the 1,143 members have a model (441 a Hive model, 684 only Tableau models).

A Tableau model is a Tableau datasource written as SQL over Hive tables. Its card names it `semantic_bi.<model>` and lists `source_tables`, the Hive tables its SQL reads. `semantic_bi` is not a schema on Trino, so SQL for a Tableau model is written on those Hive tables, inlining the model's logic.
