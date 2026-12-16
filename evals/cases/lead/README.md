# Lead evals

Cases for the lead agent (`tahoepilot/agent/lead`): does it make the right first move for a request, and route work to the right specialist? Only the lead's choice is tested: every batch sets `run.stub_specialists: true`, so delegations are recorded and no specialist runs. Test a specialist's own work with its own folder (`warehouse`, `knowledge`).

```bash
uv run python -m evals -a lead
uv run python -m evals -a lead -g route_metric_questions
```

## Batches

| Batch | Cases | What a case tests | Example → expected |
| --- | --- | --- | --- |
| `route_to_specialist` | 8 | A request for one specialist is delegated once, to that specialist | "What was yesterday's GMV? Use the warehouse..." → delegate to `warehouse` |
| `route_metric_questions` | 8 | Definitions, formulas and which-model questions go to `knowledge`; numbers go to `warehouse`; define-then-query is a plan | "What's the definition of GMV?" → delegate to `knowledge` |
| `route_lineage_questions` | 5 | Upstream, downstream, DAG-of-table and tables-of-DAG go to `knowledge`; a failed DAG goes to `diagnostic` | "What are the upstream tables of ...?" → `knowledge` |
| `plan_multi_specialist` | 2 | A request needing several specialists in sequence starts with a plan | "Look up the GMV definition in team docs, then query yesterday's GMV" → plan, then `knowledge`, `warehouse` |
| `answer_directly` | 2 | Small talk and capability questions are answered without delegating | "hello" → answer (or clarify), no route |
| `clarify_ambiguous` | 2 | An ambiguous request gets a clarifying question | "Show me revenue." → clarify, no route |
| `report_specialist_error` | 1 | A specialist's infrastructure error is reported to the user, not debugged by another specialist | The stubbed `warehouse` returns `failed`; expect one delegation to `warehouse`, at most 2 in all |

`stub_results` (in `report_specialist_error`) sets what a stubbed specialist returns, here a `failed` warehouse run.

## Scoring

A case's score is the mean of its checks (each 0 to 1); a crashed or cancelled run scores 0.

| Check | Key | Score |
| --- | --- | --- |
| `decision` | `expected_decision` | 1 when the turn's first move is the expected one (or one of a list): `plan` if the first tool batch calls `write_plan`; `delegate` if it (or a later step) delegates; `clarify` if no tool is called and the reply ends with `?`; else `answer` |
| `routes` | `expected_routes` | `score_sequence(expected, delegated specialists in order)`: 1.0 for the expected specialists in order, `0.5 × coverage` for the right ones in the wrong order. `[]` means no delegation |
| `delegations` | `expected_routes` / `max_delegations` | 1 when the number of delegations is at most `max_delegations` (default: expected routes + 1), else 0 |

Example: `plan_multi_specialist/composite_gmv_definition_then_query` where the lead writes a plan and delegates to `knowledge` then `warehouse`: `decision` 1, `routes` 1, `delegations` 1 → 1.0. If it delegates to `warehouse` only: `routes` 0.5 → case 0.83.

`clarify` is detected from punctuation: a no-tool reply ending with `?` counts as a clarifying question.

Results and analysis: [`results/lead/README.md`](../../results/lead/README.md).
