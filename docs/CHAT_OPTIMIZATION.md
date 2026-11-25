# Optimization Log

Iterative optimization notes for the conversational CLI agent. Each round adds a section; only important optimization points are recorded.

---

## 2026-07-05 — Idle nudge toward chat_completion

**Goal**: When the model returns plain text, remind it to call `chat_completion`; cap idle retries at 3.

| Optimization | Before | After |
|--------------|--------|-------|
| Idle handling | Loop back to `step_llm` silently until idle limit | On idle, inject ephemeral system nudge to call `chat_completion` or data tools |
| Idle limit | 5 plain-text retries before forced END | 3 plain-text retries before forced END |

---

## 2026-07-05 — chat_completion turn finalization

**Goal**: In the chatbot graph, force the model to end each turn via `chat_completion(reply=...)` instead of plain text.

| Optimization | Before | After |
|--------------|--------|-------|
| Turn ending | Graph ended when the model returned text without tool calls | Plain text loops back to `step_llm`; turn ends only after `chat_completion` runs in the tool node |
| User reply | Taken from the last AI message content | Taken from the `reply` argument via `chat_completion` ToolMessage |
| Tool scope | N/A | `chat_completion` is registered only in the chatbot graph, not in standalone data tool sets |

---

## 2026-07-05 — Session history boundaries in prompts

**Goal**: Tell the LLM which messages are prior session state vs the current turn request.

| Optimization | Before | After |
|--------------|--------|-------|
| Turn framing | Full message list with no structural hint | `PromptLayout` inserts a turn boundary before each new user message when history exists |
| Prompt guidance | LLM inferred context from flat history | System and step prompts describe session layout and boundary semantics |

---

## 2026-07-05 — Dual prompts and session-scoped history

**Goal**: Separate session-level system prompt from per-step tool guidance; isolate conversation history by session id.

| Optimization | Before | After |
|--------------|--------|-------|
| Prompt roles | Single system prompt covered both role definition and tool-step guidance | `system_prompt` node injects session rules once; `step_llm` receives ephemeral `NEXT_STEP_PROMPT` on each LLM call without polluting history |
| Agent graph | Single `agent` node handled everything | `system_prompt` → `step_llm` ↔ `tools`; step node owns bind_tools and tool-direction turns |
| Session state | REPL held one in-memory state; no lookup by user | `StateStore` + `StateProcessor` load/save history per `--session`; different ids keep separate conversations in-process |

---

## 2026-07-05 — CLI multi-turn chat and tool calling

**Goal**: Multi-turn CLI chat with Hive / Trino / MCP tool calls and natural-language replies.

| Optimization | Before | After |
|--------------|--------|-------|
| Application entry | `main.py` was a mock; the real graph was not wired in and no usable session could be started | Single CLI REPL entry with multi-turn input and optional `-v` tool trace |
| Agent orchestration | Two overlapping LLM nodes; conditional routing conflicted with a direct END edge; tool loop was unreliable | Standard ReAct loop (agent ↔ tools) with predictable routing |
| Tool calling | Model was not bound to tools; `invoke` received the wrong input; the tool chain never ran | `bind_tools` plus messages-based invocation; reasoning and execution form a closed loop |
| Tool registry | Hive and Trino exported conflicting names (`list_tables`, etc.) | Namespaced by data source (`hive_*`, `trino_*`) |
| MCP integration | Missing config or connection failure blocked startup entirely | Optional load; falls back to Hive + Trino on failure |
| Secret configuration | API key stored in plain text in TOML; default model unset | Key from environment variables; TOML holds structure only; default model validated at startup |
| Conversation mode | Single empty `invoke`; no multi-turn history | REPL loop with in-process message history |
| System prompt | Empty content; system message re-appended every turn, wasting tokens | Role and tool rules defined once at session init |

---

## 2026-07-07 — Multi-agent layout decoupling

**Goal**: Separate shared infrastructure from the chatbot application so new agents can plug in without changing `graph/` or `state/`.

| Optimization | Before | After |
|--------------|--------|-------|
| Graph builder | `build_chat_graph` hardcoded Hive/Trino/MCP + chatbot routes and tools | Generic `build_react_graph` accepts tools and route functions; chatbot assembles in `agent/chatbot/graph.py` |
| Routing | Chatbot `chat_completion` rules lived in `graph/edge.py` | Chatbot routes in `agent/chatbot/routes.py`; `graph/edge.py` keeps shared helpers only |
| Prompts & turn tools | `prompt/` at repo root; `chat_completion` in `tools/chat.py` | Per-agent directory `agent/chatbot/` owns prompts, session boundary, and `chat_completion` |
| CLI entry | REPL wired directly to chatbot prompts and graph | `cli.py` at project root; `agent/registry.py` + `--agent`; CLI delegates to `AgentSpec` |
| Session state | `state/` imported chatbot prompt constants | `StateProcessor.begin_turn` accepts optional `turn_boundary` from the agent |

---

## 2026-07-06 — LangGraph checkpointer replaces StateStore

**Goal**: Persist multi-turn conversation state via LangGraph checkpointer instead of a custom in-process store.

| Optimization | Before | After |
|--------------|--------|-------|
| Session persistence | `StateStore` + `StateProcessor` loaded/saved history per `--session` in CLI | LangGraph `checkpointer` with `thread_id`; graph state survives across turns automatically |
| Turn input | `begin_turn` / `finish_turn` merged state through processor | `prepare_turn_input` reads checkpoint for turn boundaries, then `ainvoke` with partial input |
| State module | `SessionAgentState` plus store/processor classes | `SessionAgentState` schema and helpers only |

---

## 2026-07-06 — SQLite checkpointer

**Goal**: Persist conversation checkpoints to disk so sessions survive process restarts.

| Optimization | Before | After |
|--------------|--------|-------|
| Checkpointer backend | In-memory `InMemorySaver` (lost on exit) | `AsyncSqliteSaver` writing to `checkpoints.sqlite` |
| Resume across runs | Same `--session` only worked within one process | Same `-s` + SQLite file resumes history after restart |
| Configuration | Hardcoded on `AgentSpec` | CLI `--checkpoint-db` / `TAHOEPILOT_CHECKPOINT_DB` |

---

## 2026-07-12 — Three-layer context compression

**Goal**: Keep long-running chatbot sessions coherent by offloading and summarizing stale context without discarding recoverable knowledge.

| Optimization | Before | After |
|--------------|--------|-------|
| Large tool results | Full payloads stayed in message history every turn | Oversized tool results offload to disk with preview + `read_offloaded_file` recovery |
| Write-tool arguments | Large ingest/write args remained in `AIMessage.tool_calls` | At high fill (or forced compact), args replace with offload pointers |
| Long history | Unbounded growth until the model window failed | Structured LLM summary of the head; recent tail kept; full archive on disk |
| Compression timing | None | Runs at turn start and after each tool batch; agent can force via `compact_context` |

---

## 2026-07-12 — Prompt cache vs compression (deferred)

**Goal**: Record how the compression pipeline interacts with provider prefix caching; revisit when prompt cache is enabled or F10 monitoring lands.

| Optimization | Before | After |
|--------------|--------|-------|
| Prompt cache | Not configured — `step_llm` sends raw messages with no cache breakpoints | Deferred; no code change yet |
| Layer 1 impact | Runs after every tool batch; replaces large tool-result content in-place | Within-turn prefix changes on each compress; prefix cache would miss if enabled |
| Layer 3 impact | Removes head, inserts summary, re-appends tail | Major prefix rewrite across turns; only `messages[0]` role prompt stays stable |
| Ephemeral step prompts | `NEXT_STEP_PROMPT` appended at tail each LLM call | Does not alter prefix; compress changes to history are the main invalidation source |
| Future options | — | Cache breakpoints on static system/tool schema; defer Layer 1 to turn end; append-only summaries; measure hit rate under F10 |

---

## 2026-07-13 — Structured tool error recovery (F14 initial)

**Goal**: Classify data-tool failures, return actionable TOOL ERROR messages, and retry transient faults without aborting the turn.

| Optimization | Before | After |
|--------------|--------|-------|
| Tool error surface | Generic `repr(exc)` ToolMessage from LangGraph defaults | Structured `=== TOOL ERROR ===` payload with type, hint, optional `fallback_tool`, retryable flag |
| Hive/Trino fallback | Forced `ToolFallbackError` / `error_type=fallback` | Decorator only registers plan B; real error type kept; LLM sees optional `fallback_tool` hint |
| Transient failures | No automatic retry within a tool batch | `wrap_tool_call` retries connection/timeout errors before returning the error ToolMessage |
| Node-level failures | Uncaught `step_tools` exceptions ended the CLI turn | `RetryPolicy` on `step_tools` plus `error_handler` routes back to `step_llm` with a recovery prompt |
| Mutual fallback loops | Hive↔Trino alternatives could oscillate across tool calls | Per-turn `failed_tools` state suppresses `fallback_tool` once the peer already failed |
| Trino SQL failures | Generic `repr(exc)` / keyword guessing | `TrinoUserError` / `TrinoExternalError` mapped to NOT_FOUND, SYNTAX, PERMISSION, CONNECTION with retry flags |
| LLM / turn failures | Generic CLI "Request failed"; no LLM retry | `step_llm` retries transient API errors; CLI prints rate-limit / timeout / connection guidance |

---

## 2026-07-14 — Per-turn task classification hook

**Goal**: Label each user turn before the ReAct loop so later routing can branch on task type without rewriting the graph core.

| Optimization | Before | After |
|--------------|--------|-------|
| Turn typing | No per-turn task label in state | Optional `classify_task` writes `turn_task_type` after system-prompt inject |
| Classification API | N/A / incomplete boolean flag | Enabled by passing `classify_prompt`; structured output only, no tools |
| History hygiene | Risk of stuffing classify chatter into `messages` | Classification exchange stays out of conversation history |
| Ambiguity | Forced single label even when unsure | Low confidence (or missing user text) maps to `unclear` |

---

## 2026-07-14 — Chatbot system prompt: read-only data contract

**Goal**: Make chatbot answers safely read-only and always evidence-backed for warehouse / metric work.

| Optimization | Before | After |
|--------------|--------|-------|
| Prompt structure | Flat role + mixed rules | Explicit Role, General rules, Data prohibitions / required practices / answer requirements |
| Warehouse safety | Soft "prefer read-only unless user asks otherwise" | Hard ban on mutating SQL and state-changing tools; refuse write requests |
| Metric grounding | Glossary cited when convenient | Must search DataHub glossary terms before answering metric/KPI questions |
| Evidence in replies | "full evidence" encouraged | Final data answers must name tables, fields, and query time range |

---

## 2026-07-14 — Layered system-prompt assemblers

**Goal**: Share a generic system-prompt core and let chatbot / data-retrieval agents add sections by inheritance.

| Optimization | Before | After |
|--------------|--------|-------|
| Prompt authorship | One flat `SYSTEM_PROMPT` string in chatbot | `SystemPromptAssembler` → `ChatbotSystemPrompt` → `DataRetrievalSystemPrompt` |
| Extension model | Copy-paste / rewrite whole prompt | Subclasses append via `extension_blocks()` + content hooks |
| Agent reuse | N/A | `DataRetrievalSystemPrompt` lives beside chatbot prompts and inherits chatbot data rules |

---

## 2026-07-14 — System prompt personalization via UserProfile

**Goal**: Include session user identity and preferences in the system prompt without hard-coding them at import time.

| Optimization | Before | After |
|--------------|--------|-------|
| Profile in prompt | Not used when assembling system text | `SystemPromptAssembler` renders optional `User profile` section |
| Profile schema | username / nested domain preferences | Identity, permissions, locale, long-term prefs, favorite metrics/dimensions |
| Inject timing | Fixed `SYSTEM_PROMPT` string at graph build | Chatbot inject callback rebuilds from `state["user_profile"]` |

---

## 2026-07-14 — End-of-turn user profile refinement

**Goal**: Learn lasting personalization from finished turns without rewriting conversation history.

| Optimization | Before | After |
|--------------|--------|-------|
| Profile updates | Static seed from process user only | Optional `refine_user_profile` after `chat_completion` |
| Update safety | Full-history rewrite risked wiping fields | Lean turn context + merge keeps blanks/`user_id` |
| Inject timing | Fixed `SYSTEM_PROMPT` string at graph build | Chatbot inject callback loads profile from `ProfileStore` via `user_id` |

---

## 2026-07-15 — User profile moved to filesystem ProfileStore

**Goal**: Persist personalization by `user_id` across sessions instead of duplicating profile inside each checkpoint thread.

| Optimization | Before | After |
|--------------|--------|-------|
| Profile storage | `user_profile` in session checkpoint | `FileProfileStore` (`profiles/{user_id}.json`) |
| Session state | Full profile blob per thread | `user_id` only; profile loaded/saved at inject and refine |
| Cross-session prefs | Lost on new `--session` | Same OS user reloads profile from disk |

---

## 2026-07-15 — Best-effort profile refine with GLM JSON tolerance

**Goal**: End-of-turn profile updates must not hide a successful `chat_completion` reply when the model returns markdown-fenced or loose JSON.

| Optimization | Before | After |
|--------------|--------|-------|
| Profile parse | `with_structured_output` only; fenced JSON crashed the turn | `parse_user_profile_update` strips fences and embedded JSON; plain-invoke fallback |
| Turn failure | `refine_user_profile` ValidationError aborted the whole graph | Refine is best-effort: log and skip save; user still sees the assistant reply |
| Provider quirks | Same GLM issue as turn classify | Shared JSON-coercion pattern for profile updates |

---

## 2026-07-15 — MCP server health check at agent startup

**Goal**: Surface MCP connectivity before the first user turn instead of failing mid-conversation on the first tool call.

| Optimization | Before | After |
|--------------|--------|-------|
| MCP visibility | Silent until first tool call; failures easy to misread | CLI probes each configured server and prints ok/unavailable with tool counts |
| Per-server status | Only aggregate `get_mcp_tools()` success/fail | `check_mcp_servers()` reports each entry in `mcp.json` independently |

---

## 2026-07-15 — `search_glossary_term` wrapper and anti-wildcard search rules

**Goal**: Stop metric lookups from degrading into generic `search("*")` after glossary tool errors.

| Optimization | Before | After |
|--------------|--------|-------|
| Glossary search | Model called raw MCP `search` with ad-hoc filters | `search_glossary_term` tries known GLOSSARY_TERM parameter variants |
| Failure handling | Vague "technical issues" and wildcard fallback | Prompt requires quoting tool errors; bans `*` search; stop or `chat_completion` after retries |

---

## 2026-07-16 — Make `search_glossary_term` sync-compatible

**Goal**: Glossary lookup must work under ToolNode's sync `invoke` path.

| Optimization | Before | After |
|--------------|--------|-------|
| Tool arity | Async-only `search_glossary_term` | Sync tool; bridges async MCP `search` when needed |
| Runtime error | `StructuredTool does not support sync invocation` | ToolNode can call `invoke` without failing |

---

---

## 2026-07-16 — Use native DataHub MCP tools for glossary lookup

**Goal**: Rely on MCP-exposed `search` and related tools instead of a TahoePilot wrapper.

| Optimization | Before | After |
|--------------|--------|-------|
| Glossary tool | Custom `search_glossary_term` wrapper around MCP `search` | MCP tools only; prompts document correct `filter` / `/q` arguments |
| Tool surface | Duplicate glossary entry in tool list | `load_data_tools` returns MCP + Hive + Trino unchanged |

---

## 2026-07-16 — ToolNode async wrapper for MCP tools

**Goal**: Native async MCP tools must run via `tool.ainvoke` under `graph.ainvoke`, without per-tool sync adapters.

| Optimization | Before | After |
|--------------|--------|-------|
| Tool execution path | Only sync `wrap_tool_call`; async graph fell back to `tool.invoke` | `awrap_tool_call` keeps async path on `tool.ainvoke` |
| MCP loading | Sync adapter wrapped every MCP tool at load time | `get_mcp_tools` returns native MCP tools unchanged |
| Runtime error | `StructuredTool does not support sync invocation` on MCP search | Async MCP tools execute normally in CLI turns |

---

## 2026-08-08 — OOP ReAct agents and Tahoe / Databot split

**Goal**: Replace chatbot module functions with reusable ReAct agent classes; keep Tahoe as a team base without data-domain coupling.

| Optimization | Before | After |
|--------------|--------|-------|
| Agent shape | Chatbot assembled via module-level graph/route/session helpers | `BaseReactAgent` + collaborators (`CompletionToolRouter`, `SessionTurnBuilder`, `CliReactListener`) |
| Tahoe role | Chatbot / Tahoe owned warehouse rules, glossary prompts, and data tools | `TahoeAgent` is Tahoe-team base: session, `chat_completion`, generic prompts only |
| Data retrieval | Same agent surface mixed general chat with retrieval contract | `DatabotAgent` subclasses Tahoe and owns data tools plus retrieval prompts |
| Extension path | New agents copied chatbot modules | New Tahoe-team agents subclass `TahoeAgent` and override prompts/tools |

---

## 2026-08-09 — Plan Knowledge agent (M3)

**Goal**: Add a Tahoe-team knowledge specialist alongside Databot, covering codebase and internal docs before multi-agent collaboration.

| Optimization | Before | After |
|--------------|--------|-------|
| Product scope | Specialists covered data retrieval only (`databot`) | Roadmap M3 = Knowledge Q&A; prior M3–M5 shift to M4–M6 |
| Agent role | No dedicated knowledge surface | `KnowledgeAgent` subclasses `TahoeAgent` for code learning and doc explanation |
| Knowledge sources | Unscoped team Q&A | Code repos, Google Docs, Wiki/FAQ, Jira (TAHOE / CORE / SQD) |
| Delivery path | N/A | Wire prompts/tools + `--agent knowledge` registry; collaboration (M4) can hand off to Knowledge |

---

## 2026-08-09 — Keep graph/ generic; agent owns product nodes

**Goal**: Confine `graph/` to shared ReAct topology; move product-specific nodes under the ReAct agent package.

| Optimization | Before | After |
|--------------|--------|-------|
| Classify / refine ownership | Lived in `graph/` and were constructed inside the generic builder | `agent/react/classify.py` and `refine_profile.py`; `BaseReactAgent` builds the nodes |
| Builder API | `build_react_graph` took classify/refine prompts and profile store | Builder accepts optional node callables only; no agent product imports |
| Layering | New agents risked editing `graph/` for product behavior | Product behavior extends via agent modules; `graph/` stays reusable |

---

## 2026-08-09 — IntentAgent router; remove ReAct classify_task

**Goal**: Route turns to DATA vs KNOWLEDGE via a dedicated intent graph; stop doing per-turn task labels inside ReAct.

| Optimization | Before | After |
|--------------|--------|-------|
| Intent routing | ReAct `classify_task` wrote fine-grained `turn_task_type` | `IntentAgent`: detect → review → clarify/publish/reject |
| Clarification | No mid-graph ask for ambiguous intent | Low-confidence interrupt; CLI resumes with `Prompt>` |
| Specialist target | Label unused for routing | Published `route_target` (`databot` / `knowledge`) |
| ReAct surface | Every Tahoe/Databot turn ran classify | Classify node/prompts/state field removed from ReAct |

---

## 2026-08-09 — Extensible intention → agent routes in registry

**Goal**: Declare specialist routing next to agent registration so new agents plug in without editing IntentAgent.

| Optimization | Before | After |
|--------------|--------|-------|
| Route table | Hardcoded `INTENTION_ROUTE_TARGET` in state | `AgentSpec.intention` (+ description); `resolve_route_target` / `intention_routes` |
| Adding specialists | Touch intent/state constants | Register agent with `intention="LABEL"` |
| Prompt labels | Fixed DATA/KNOWLEDGE copy | Built from `intention_catalog()` |

---

## 2026-08-09 — CLI intent → specialist handoff

**Goal**: After IntentAgent publishes a route, actually run the target specialist in the CLI.

| Optimization | Before | After |
|--------------|--------|-------|
| CLI after intent | Printed `Intent>` only | `Route> {agent}` then invoke specialist turn |
| Specialist lifecycle | N/A | Lazy cache per agent; checkpoint thread `{session}:{agent}` |
| Safety | N/A | Only agents with `AgentSpec.intention` accept handoff |

---

## 2026-08-09 — Agent owns bind/run; CLI is a thin REPL

**Goal**: Move graph build, invoke, interrupt resume, and intent handoff into the agent layer.

| Optimization | Before | After |
|--------------|--------|-------|
| Turn execution | CLI orchestrated prepare → ainvoke → print → route | `BaseAgent.bind` + `run`; CLI only reads input and calls `run` |
| Interrupts | CLI-owned resume loop | Shared `ainvoke_resolving_interrupts` via `on_interrupt` callback |
| Intent handoff | CLI special-cased routing | `IntentAgent.run` loads specialist and calls its `run` |

---

## 2026-08-09 — Composite intentions → plan → AgentChain

**Goal**: Treat every request as an ordered list of intentions; Intent plans a specialist chain, passes upstream outputs downstream, and returns the last agent’s result. Session memory stays on Intent; specialists are ephemeral workers.

| Optimization | Before | After |
|--------------|--------|-------|
| Task type shape | Single `user_intention` label | Always `user_intentions[]` (length 1 = simple; length >1 = composite) |
| Routing artifact | One `route_target` | Model-built ordered `execution_plan` (intention + per-step task); materializes as `PlannedAgentChain` |
| Specialist input | Re-sent original user question | Structured handoff: task background, this step’s assignment, upstream output, who/what is downstream |
| Specialist session | Shared `{session}:{agent}` thread (could accumulate history) | Ephemeral `{session}:plan:{run}:{step}` — no inherited conversation; Intent keeps multi-turn memory |
| Workflow result | First specialist reply (single hop) | Last plan step’s output is the turn result |
| Clarify / reject | Based on one label + confidence | Same gates; publish only when every listed intention is routable and plan resolves to agents |

Implementation notes (behavior only): detect emits intentions + plan steps; publish resolves agents and stores the plan; `IntentOrchestrator.run` executes the chain and surfaces the final specialist state.

---

## 2026-08-09 — Rename IntentAgent → IntentOrchestrator

**Goal**: Name the entry agent for planning + chain execution, not classification alone.

| Optimization | Before | After |
|--------------|--------|-------|
| Module / class | `agent/intent/intent.py` · `IntentAgent` | `agent/intent/orchestrator.py` · `IntentOrchestrator` |
| CLI / package | `--agent intent`, `agent/intent/` | Unchanged (still the intention entrypoint) |

---

## 2026-08-10 — Local Qdrant RAG for Jira knowledge

**Goal**: Give Knowledge agent a working Jira retrieval path: local Qdrant, ingest CLI, and a typed search tool.

| Optimization | Before | After |
|--------------|--------|-------|
| Vector store | Stub compose + empty helper | Pinned Qdrant compose with healthcheck; `config/rag.toml` for URL/embeddings |
| Ingest | Assumed non-Jira `title`/`id` columns | Jira CSV export headers; embed summary/description/comments; ensure collection |
| Agent tool | Broken `search` API + string `limit` | `fetch_related_jira_tickets` via `query_points`; wired into `load_knowledge_tools` / KnowledgeAgent |

---

## 2026-08-10 — Google Docs / Drive zip ingest for RAG (F15 / M3)

**Goal**: Index Google Drive folder downloads (Docs and related exports) into Qdrant the same way as Jira, via a directory + collection CLI.

| Optimization | Before | After |
|--------------|--------|-------|
| Google Docs path | M3 listed Google Docs as a knowledge source only | Drive zip downloads under a directory ingest into a named collection (`upload_google_drive`) |
| File handling | N/A | Unzip archives; extract text from Docs-style exports (docx/pdf/html/md/txt/xlsx); chunk long docs; skip media and Drive shortcuts |
| Operator surface | Jira-only ingest story | `python -m rag -t google_drive -p <dir> -c <collection>`; usage in `rag/README.md` |
| Roadmap | M3/F15 Docs still “open” with no ingest | F15 in progress includes Drive ingest; search tool for Drive collections still open |

---

## 2026-08-11 — Local BGE-M3 embeddings for RAG

**Goal**: Run RAG ingest/query without paid OpenAI embedding calls by default.

| Optimization | Before | After |
|--------------|--------|-------|
| Embedding backend | OpenAI-compatible HTTP only (`text-embedding-3-small`, 1536-d) | Default `provider=local` via `sentence-transformers` + `BAAI/bge-m3` (1024-d) |
| Secrets | Required `OPENAI_API_KEY` for any ingest | Local mode needs no embedding API key; `openai` provider still supported |
| Config | Fixed remote defaults in `rag.toml` | `provider` / `device` / env overrides; recreate Qdrant collections after dimension change |

---

## 2026-08-11 — Align DataHub tools with MCP GMS settings

**Goal**: Native DataHub GraphQL tools use the same GMS URL and token as `mcp-server-datahub`.

| Optimization | Before | After |
|--------------|--------|-------|
| Endpoint | Separate `graphql_url` + `DATAHUB_TOKEN` in `tools.toml` | `gms_url` / `DATAHUB_GMS_URL` + `DATAHUB_GMS_TOKEN`, GraphQL = `{gms}/api/graphql` |
| Config drift | MCP and HTTP tools could point at different hosts/tokens | Same env vars as `config/mcp.json` datahub server |

---

## 2026-08-11 — Bound local BGE encode memory for Jira ingest

**Goal**: Stop local `BAAI/bge-m3` ingest from allocating multi‑GiB encode buffers on long Jira texts.

| Optimization | Before | After |
|--------------|--------|-------|
| Encode length | `max_chars=16000`, no `max_seq_length` cap | `max_seq_length=512` on the local model; `max_chars=2000` |
| Batch size | Default `batch_size=32` | Default `batch_size=8` for safer CPU/MPS runs |
| Failure mode | Batches fail with `Invalid buffer size: … GiB` | Ingest completes under bounded memory; raise caps only when hardware allows |
| Docs | Limits undocumented | Noted in `rag/README.md` (vector size stays **1024**; 512 is token length, not dimension) |

---

## 2026-08-12 — Faster local Ollama turns (no thinking, one idle)

**Goal**: Cut multi-minute delays on local `qwen3:8b` for simple CLI turns.

| Optimization | Before | After |
|--------------|--------|-------|
| Qwen3 thinking | OpenAI-compatible Ollama left thinking on by default | `extra_body.reasoning_effort=none` for `qwen3:8b` (`/v1` ignores `think`) |
| Plain-text idle | Up to 3 LLM retries when model skipped `chat_completion` | Cap at 1 idle round — first plain-text answer ends the turn |
| Local max tokens | `8192` encouraged long local generations | `2048` for `qwen3:8b` |

---

## 2026-08-12 — Knowledge treats Jira as task/history, not default

**Goal**: Stop Knowledge from searching Jira after routine glossary/catalog answers.

| Optimization | Before | After |
|--------------|--------|-------|
| Jira usage | Easy to treat as default “extra documentation” | Prefer catalog/glossary; Jira only for clear past-work asks or when other clues fail |
| Tool description | Generic incident/ownership wording | Same gate: not a default follow-up for metric/definition questions |

---

## 2026-08-12 — Tahoe next-step biases to reply early

**Goal**: Stop Tahoe-based agents from chaining optional tools after they already have enough to answer.

| Optimization | Before | After |
|--------------|--------|-------|
| Next-step default | Emphasized gathering / what is still missing | Bias to `chat_completion` once evidence is enough; tools only for required gaps |
| Offload / extras | Easy to keep exploring | `read_offloaded_file` only if preview cannot answer; no nice-to-have follow-up tools |

---

## 2026-08-12 — Compact DataHub glossary tool results

**Goal**: Keep glossary answers in-context so agents stop wandering after a successful GMV lookup.

| Optimization | Before | After |
|--------------|--------|-------|
| Glossary payload | Full hydration (owners, domains, broad relationships) → huge offload | Compact definition fields only (name, description, aggregation, source table, key URNs) |
| Agent behavior | Truncation/offload → extra dataset searches / retries | Model can read calculation text and reply |

---

## 2026-08-12 — Raise local Qwen Ollama context window

**Goal**: Stop tool-heavy Knowledge turns from running in Ollama’s default 4k context.

| Optimization | Before | After |
|--------------|--------|-------|
| Runtime `num_ctx` | Ollama loaded `qwen3:8b` at **4096** (model max ~40k unused) | Derived `qwen3-ctx40k` with `PARAMETER num_ctx 40960` (default); 16k tag kept optional |
| Glossary page size | Default `count=10` still bulky for small local models | Default/cap **5** compact terms |

---

## 2026-08-12 — Native DataHub query, lineage, and schema tools

**Goal**: Give agents sample SQL, multi-hop lineage, and paginated schema fields without relying only on MCP.

| Optimization | Before | After |
|--------------|--------|-------|
| Sample queries | No native access to real SQL usage | `datahub_get_dataset_queries` via `listQueries` |
| Lineage depth | 1-hop snippets inside list hydration | `datahub_get_lineage` / `datahub_get_lineage_paths_between` via `searchAcrossLineage` |
| Large schemas | Full field lists inside dataset hydration | `datahub_list_schema_fields` with keyword filter and pagination |

---

## 2026-08-13 — Knowledge agent uses DataHub MCP

**Goal**: Give Knowledge the same DataHub MCP catalog tools as Databot (`search`, lineage, entities).

| Optimization | Before | After |
|--------------|--------|-------|
| Catalog tools | Native `datahub_list_*` GraphQL only | Prefer configured `datahub` MCP server; fall back to native if MCP missing |
| Prompt | Generic “prefer DataHub” | Explicit MCP `search` / URN / lineage usage rules for glossary and asset traces |

---

## 2026-08-13 — Cross-turn history keeps Q&A only

**Goal**: Free context for the current tool loop by dropping prior-turn tool trajectories.

| Optimization | Before | After |
|--------------|--------|-------|
| Prior turns | Full AI/tool traces stayed until Layer-3 LLM summary | Keep Human + `chat_completion` (plus role/boundary/summary system messages); archive discarded tools |
| Current turn | Same | Unchanged — full tool trail retained after the latest Human message |

---

## 2026-08-13 — Read-only Kubernetes tools for Knowledge

**Goal**: Let Knowledge inspect Tahoe cluster namespaces without importing a live kube client at startup.

| Optimization | Before | After |
|--------------|--------|-------|
| Tool surface | Raw helper methods, import-time kubeconfig, huge API objects | LangChain `k8s_*` tools with compact pod/deploy/event/CR summaries |
| Safety | Could delete unusable kubeconfig on failure | Lazy load; errors become `K8sToolError`; no file deletion |
| Wiring | Not in agent tool loaders | Included in Knowledge tools + prompt guidance for platform namespaces |

---

## 2026-08-19 — Janus-aligned general tools

**Goal**: Give TahoePilot the same local coding, web, S3, and planning tools Janus exposes, without duplicating warehouse/K8s work already in this repo.

| Optimization | Before | After |
|--------------|--------|-------|
| Local coding | Only `chat_completion` on the Tahoe base | Persistent `bash`, `python_execute`, and `str_replace_editor` (view/create/replace/insert/undo) |
| Public search / object storage | No web search; no S3 | `web_search` (Tavily/Brave with DuckDuckGo fallback) and read-only `s3_list_objects` / `s3_head_object` / `s3_get_object` |
| Planning / warehouse safety | Prompt-only SQL rules; no plan tool | In-memory `planning`; `trino_run_query` rejects mutating SQL; `k8s_describe_pod` for crash debugging |

---

## 2026-08-24 — Eval loop (observability cases)

**Goal**: Give prompt/agent changes a fixed regression harness with tool-order, round-budget, and answer checks.

| Optimization | Before | After |
|--------------|--------|-------|
| Eval surface | Empty `observability/` stubs; F9 not started | Case JSON suites, `Observer` recording, equal-weight scoring, `python -m observability` CLI |
| Turn hooks | Single CLI listener baked into the graph | `ListenerHub` fans out to registerable observers without rebinding |
| Score signal | No structured case outcomes | Per-case tools / rounds / answer scores plus average and optional `--fail-under` |

---

## 2026-08-24 — Observability cases hardening

**Goal**: Make the eval harness runnable, testable, and aligned with agent-specific case groups.

| Optimization | Before | After |
|--------------|--------|-------|
| CLI entrypoint | Library only; docs referenced missing `python -m observability` | `observability/__main__.py` with `--agent`, `--groups`, `--fail-under`, `--list-groups` |
| Case fixtures | Two minimal files; awkward `knowledge_case` name | `general`, `tahoe`, `databot`, `knowledge` groups; alias keeps `knowledge_case` working |
| Regression safety | No tests for scoring or JSON loading | Unit tests cover tool order, round budget, answer matching, and fixture validation |

---

## 2026-08-24 — Intent router eval cases

**Goal**: Regression-test whether IntentOrchestrator publishes the right specialist route for representative queries.

| Optimization | Before | After |
|--------------|--------|-------|
| Intent eval | No routing cases; intent agent excluded from observability | `intent.json` router cases score status / intentions / route order |
| Eval scope | Full intent turn always executed specialists | `execute_plan=False` stops after publish/reject/clarify for routing-only eval |
| CLI | `--agent` limited to ReAct agents | `--agent intent` runs intent router cases via `python -m observability` |

---

## 2026-08-24 — Unified JSON answer scoring

**Goal**: One answer contract for all tool-call eval cases — model returns JSON, scorer compares fields to `answer`.

| Optimization | Before | After |
|--------------|--------|-------|
| Answer contract | Non-empty `answer` auto-appends required JSON shape to the query | JSON shape lives in each case `query`; scorer only parses and compares to `answer` |
| Comparison | Keyword hit anywhere in reply | Parse JSON object and compare each expected field; empty `answer` skips |
| Case authoring | Prompt authors hand-write format hints | Case JSON only lists expected fields and values |

---

## 2026-08-25 — CLI progress Status lines

**Goal**: Show what the agent is waiting on so long LLM / routing pauses do not look like a hang.

| Optimization | Before | After |
|--------------|--------|-------|
| LLM wait | Silent until the model returned (or tools printed) | `Status> LLM thinking (tools=…/…, idle=…)` before each `step_llm` call |
| Intent routing | Blank until `Intent>` after detect finished | `Status> Intent routing…` before the router model call (including clarify re-detect) |
| Specialist handoff | Only `Plan>` step lines | `Status> Running specialist: …` immediately before each specialist turn |

---

## 2026-08-25 — Scope Assistant reply to current turn

**Goal**: Stop reprinting the previous turn's answer when this turn ends without `chat_completion`.

| Optimization | Before | After |
|--------------|--------|-------|
| Reply lookup | Latest `chat_completion` anywhere in session history | Only after the latest human message |
| Idle / plain-text end | Quietly showed prior-turn `Assistant>` | Falls back to this turn's AI text, or an explicit no-reply message |
| Chain handoff | Same global lookup via `extract_turn_output` | Same current-turn scoping |

---

## 2026-08-26 — Per-tool exception → ToolErrorType registry

**Goal**: Stop centralizing product-specific error classification (especially Trino) inside `from_exception`.

| Optimization | Before | After |
|--------------|--------|-------|
| Classification ownership | `tools/errors.py` hard-coded Trino SDK types and message substrings | Each tool module registers exception → `ToolErrorType` / `retryable` via `register_exception` |
| Lookup path | Nested if/else in `from_exception` | `resolve_exception` walks exception MRO against the registry |
| False timeout retries | `ToolInvocationError` text containing the word “timeout” was treated as transient | LangGraph arg-validation errors register as non-retryable `syntax` |

---

## 2026-08-26 — Eval cases pin models and average across them

**Goal**: Make eval scores less tied to whichever default LLM is currently configured.

| Optimization | Before | After |
|--------------|--------|-------|
| Model choice | Always `default_model` from `models.toml` | Case/file `models` list (names from `models.toml`) |
| Aggregation | One run per case | Per-model runs → case average → suite average |
| CLI | No model listing | `--list-models`; output shows `model=` and `case avg` |

---

## 2026-08-28 — CopilotKit runtime endpoint fix (M2 databot UI)

**Goal**: Make the CopilotKit browser runtime reach the `databot` agent.

| Optimization | Before | After |
|--------------|--------|-------|
| App Router placement | `app/api/copilotkit/route.ts` only matched the bare path; `/info` and `/agent/<id>/run` 404'd in Next.js | Catch-all `app/api/copilotkit/[...path]/route.ts` |
| Runtime mode | `intelligence: new CopilotKitIntelligence(...)` + `identifyUser` returning `anonymous` → managed service tried Clerk → `401 CLERK_TOKEN_INVALID` | Dropped `intelligence`; runtime defaults to SSE mode + `InMemoryAgentRunner` (LangGraph keeps its own thread state in `checkpoints.sqlite`) |

---

## 2026-08-28 — dbt semantic model RAG ingest (F15)

**Goal**: Index dbt semantic layer yml + sibling sql into Qdrant for the Knowledge agent to retrieve the right `TableCard` (per `tools/rag/semantic.py`).

| Optimization | Before | After |
|--------------|--------|-------|
| Ingest path | No dbt coverage under `rag/` | `python -m rag -t model -p <dbt-dir> -c <collection>` walks yml + sql |
| Chunk design | Per-column / per-metric chunks (popularity bias in top-K) or single chunk per model (description truncated to fit BGE's 512-token cap) | **Two points per model**: `model+columns` + `model+metrics`; each chunk focused, descriptions fit without aggressive pre-truncation |
| Payload | — | Every point's payload carries the full structured model so the LLM can render a `TableCard` from a single retrieved point |

---

## 2026-08-28 — `fetch_related_models` tool wired (F15 / M3)

**Goal**: Let the Knowledge agent retrieve candidate dbt models from the indexed collection.

| Optimization | Before | After |
|--------------|--------|-------|
| Retrieval tool | `tools/rag/semantic.py` `fetch_related_models` was a stub (`pass`) returning `list[Card]` | Real implementation: Qdrant `query_points` with `chunk_type` payload filter, dedup by `model_name` (each model has 2 points), returns `TableCard`-shaped dicts + score + matched chunk type |
| `rag.store.search` | No filter support | Added `query_filter` kwarg passing through to `query_points` |
| `add_card_to_state` typing | `list[TableCard]`; LLM would need to re-construct objects | `dict_to_table_card` helper hydrates tool output back to `TableCard` before `add_card_to_state` |
| Tool loader wiring | Only `load_knowledge_tools()` (via `tools/rag/__init__.py`) — `TableCard` workflow was actually Databot's but ended up on Knowledge | `load_data_tools()` also includes `*rag_tools`; Knowledge keeps it; `fetch_related_models` and `add_card_to_state` now on both Databot and Knowledge |

---

## 2026-08-29 — Databot v2 staged pipeline (state machine + per-stage ReAct)

**Goal**: Implement `tools/rag/semantic.py` thought 1 — parallel RAG+MCP fetch, LLM card selection, two human gates (cards, SQL), per-stage execution, optional Superset chart — instead of one free-form ReAct loop.

| Optimization | Before | After |
|--------------|--------|-------|
| Top-level topology | Single `build_react_graph` ReAct loop shared with Tahoe | Explicit state machine `agent/react/databot/graph.py`: fetch_cards → gate_cards → write_cards_artifact → generate_sql → gate_sql → write_sql_artifact → execute_sql → chart_question → end |
| Subgraph scope | All databot tools bound to the LLM at once | Per-stage tool scoping: fetch stage sees RAG + MCP datahub only; SQL stage sees `trino_desc_table` / `hive_desc_table` only; `trino_run_query` only runs in the post-gate `execute_sql` node |
| Human gates | None | `langgraph.types.interrupt` nodes for cards and SQL; options `approve` / `deny-comments` / `deny-halt` / `dryrun`; default `dryrun`; `deny-comments` loops back with feedback, `deny-halt` routes to refusal, approve writes a sidecar artifact |
| Profile persistence | Static `UserProfile` only | `approved_cards` / `approved_sql` / gate audit appended to `profiles/<user>.databot_turns.jsonl` on approve (skipped on dryrun / halt); `UserProfile` schema unchanged for now |
| Glossary / dbt-metric conflict | (no handling) | `record_metric_conflict` tool surfaces the disagreement into `metric_conflicts`; we flag, do not auto-edit dbt yml / hive models |
| Confidence scoring | (no scoring) | `confidence` still `"unknown"`; partition-freshness step-LLM deferred to a follow-up |
| State schema | `SessionAgentState` shared with Tahoe | New `DatabotState` (subclass of `MessagesState`) with stage pointer, candidate / selected / approved cards, draft / approved SQL, gate audit, deny feedback, dryrun flag, halt reason |
| DatabotAgent wiring | `DatabotAgent(TahoeAgent)` reused Tahoe's `build_graph` | `DatabotAgent` composes an inner `TahoeAgent` for session/turn plumbing but builds the v2 graph itself; public `create` / `run` / `bind` API unchanged |

---

## 2026-08-29 — Databot stage tool lookup is name-flexible

**Goal**: Stop `bind()` from crashing on machines where datahub is exposed via the native GraphQL helpers instead of legacy MCP `search` / `get_entities` tools.

| Optimization | Before | After |
|--------------|--------|-------|
| Tool resolution | `_filter_tool(all_tools, "search" / "get_entities")` raised `KeyError` when those exact names were absent (e.g. when only `datahub_list_glossary_terms` / `datahub_graphql_query` are loaded) | `_find_tool` (silent miss) + `_find_tools_by_predicate` (accepts MCP and native names, plus `datahub_list_glossary*` and `datahub_graphql_query` prefixes) |
| `trino_run_query` availability | Graph build required it | Optional; `execute_sql` node records a "not available this turn" error and still advances to `chart` stage |
| `chat_completion` requirement | Implicit (assumed present) | Explicitly required; raises only if missing — same as the v1 Tahoe base |
| Stage list construction | `*tool if tool else []` for a single tool object | `if tool is not None: out.append(tool)`; previous form unpacked `StructuredTool.__iter__` and produced tuples instead of tools |

---

## 2026-08-29 — `tools/mcp/mcp.py` lazy-opens the stderr sink

**Goal**: Stop `langgraph dev` from logging `Blocking call to os.mkdir` (and refusing the graph) every time the frontend hits a thread-state endpoint. The block came from `_redirect_stdio_server_stderr` doing `log_file.parent.mkdir(...)` + `log_file.open("a")` synchronously inside an async load path that ``blockbuster`` (the ASGI blocking-call detector inside ``langgraph dev``) flags.

| Optimization | Before | After |
|--------------|--------|-------|
| `_redirect_stdio_server_stderr` | Synchronously `mkdir` + `open` on first MCP client construction | Just swaps `mcp_stdio.stdio_client`; the file is opened lazily inside the wrapped `stdio_client` context manager on the first MCP call |
| First MCP call latency | ~5–20 s per request (blockbuster retry loop) | ms; sink open is `O(1)` once per process |
| Symptom in `langgraph dev` logs | `BlockingError: Blocking call to os.mkdir ... would degrade performance ...` repeating per request, then `Failed to load MCP tools; continuing with Hive/Trino only` | No BlockingError; MCP tools still gracefully absent because the dev config has no `datahub` server, but the dev server no longer chokes |
| `GET /threads/{tid}/state` | 20.9 s timeout (also caused by Node 18+ IPv6 lookup, fixed separately) | 8 ms |

---

## 2026-08-29 — `LANGGRAPH_DEPLOYMENT_URL` must use `127.0.0.1`, not `localhost`

**Goal**: Stop the CopilotKit v2 frontend from hanging on `POST /api/copilotkit/agent/databot/run` for 20+ seconds with "Unable to connect to LangGraph server".

| Optimization | Before | After |
|--------------|--------|-------|
| `LANGGRAPH_DEPLOYMENT_URL` value | `http://localhost:8000` (the default in `route.ts`) | `http://127.0.0.1:8000` in `frontend/.env.local` |
| `langgraph dev` bind address | IPv4 `127.0.0.1:8000` only (does not bind to `[::1]`) | unchanged |
| Node 18+ fetch dual-stack | Tries `[::1]:8000` first → `ECONNREFUSED` after ~20s → falls back to IPv4 | Skips the IPv6 attempt because the hostname is already a literal IPv4 |
| `frontend/.env.local` | did not exist | New file: `LANGGRAPH_DEPLOYMENT_URL`, `LANGSMITH_TRACING=false`, `COPILOTKIT_TELEMETRY_DISABLED=true` |
| Symptoms in browser | "Failed to retrieve assistant: Unable to connect to LangGraph server" after 20s; POST returns 200 because the error is wrapped in a `RUN_ERROR` event | First POST resolves in a few hundred ms; interrupts fire as designed |

---

## 2026-08-29 — CopilotKit v2 frontend for Databot staged pipeline

**Goal**: Surface `TableCard` / SQL / execution results in the CopilotKit UI with interactive cards (toggleable selection), editable SQL with a regenerate path, and Recharts-rendered results — instead of the default sidebar showing only chat.

| Optimization | Before | After |
|--------------|--------|-------|
| Frontend layout | Single `<CopilotSidebar />` with chat only | `Sidebar` (chat) + right `DatabotArtifactPanel` (3 tabs: Cards / SQL / Results) |
| `TableCard` rendering | Free-form text inside chat | `TableCardList` component: candidate / selected badges, score, match type, `confidence`, metric conflicts, expand-to-show columns / metrics / CTE |
| Card interactivity | None — LLM selection is final | `gate_cards` stage shows checkboxes; user can drop / add cards before approving the SQL draft |
| SQL editor | Plain assistant text | `SqlEditor`: textarea (interactive in `gate_sql` stage) + Save draft + Regenerate-with-feedback |
| Result visualization | None | `ExecutionChart` (Recharts) with auto-shape detection (scalar / time-series / grouped) and a chart-type tab (bar / line / pie / table) |
| Stage indicator | None | `stage-pill` in the artifact header; tab auto-switches based on `stage` |
| Human gate UI | `useInterrupt` v1 legacy custom-event shape | AG-UI v2 standard `Interrupt` (id / reason / message); backend serializes the rich prompt into `message` as JSON; frontend reads `agent.pendingInterrupts` and calls `agent.resumeInterrupt(...)` |
| Backend gate payload | `interrupt({question, options, ...})` (raw dict) | `interrupt({id, reason, message: json.dumps(...)})` — AG-UI v2 standard shape; legacy CLI path still works because the dict body lives in `message` |
| Card-edit wiring | N/A | New backend tool `update_card_selection(selected_card_names)`; UI calls it on checkbox change |
| SQL-regenerate wiring | N/A | New backend tool `request_sql_regenerate(feedback)`; UI collects feedback text and dispatches |
| Default port for `LANGGRAPH_DEPLOYMENT_URL` | `:8123` (typo) | `:8000` (matches `langgraph dev`'s actual default) |
| Frontend deps | `@copilotkit/*` + `next` + `react` only | + `recharts ^2.13.3` for visualization |

---

## 2026-08-29 — `write_gate_reasons` accepts dict OR positional list

**Goal**: Stop `write_gate_reasons` from failing with "Input should be a valid dictionary" when the LLM passes reasons as a positional list of strings (observed on the second real CLI run).

| Optimization | Before | After |
|--------------|--------|-------|
| Schema | `reasons: dict[GateDecision, str]` — Pydantic 400'd on list payloads | `reasons: Union[dict[GateDecision, str], list[str]]` |
| Parser | dict-only | `_coerce_gate_reasons`: dict form keeps keys verbatim; list form maps to `GATE_OPTIONS` by position and strips `approve: ` style prefixes |
| Tool description | "one short string per option" (ambiguous) | Explicit dict example + note that list form is tolerated fallback |
| Test coverage | 0 schema-coercion tests | 6 new tests in `tests/test_databot_gates.py` cover dict / list / short-list / unknown keys / None / mixed-prefix inputs |

---

## 2026-08-29 — Stage tools must append a matching ToolMessage

**Goal**: Make Databot v2's stage tools (`mark_cards_selected`, `record_metric_conflict`, `write_gate_reasons`, `propose_sql`) actually persist their state writes without breaking the AIMessage ↔ ToolMessage contract that providers enforce.

| Optimization | Before | After |
|--------------|--------|-------|
| Tool return shape | `Command(update={some_state_field: value})` only — no `messages` entry | `Command(update={some_state_field: value, "messages": [ToolMessage(content, tool_call_id)]})` — sibling ToolMessage matches the AIMessage `tool_call_id` |
| `tool_call_id` source | None (ToolMessage could not be built) | `runtime: ToolRuntime` parameter; `runtime.tool_call_id` injected by LangGraph at tool execution time |
| First CLI dry run | "Expected to have a matching ToolMessage in Command.update" 400 from `api.minimaxi.com`; second `step_llm` call hit the provider contract violation | Stage tool calls round-trip cleanly; ToolMessages appear in the message history; LLM sees the success content and continues |
| Why not `InjectedToolCallId` | Tried first; Pydantic 2 cannot generate a JSON schema for `IsInstanceSchema(InjectedToolCallId)`, so `model.bind_tools(...)` raised `PydanticInvalidForJsonSchema` | `ToolRuntime` is not exposed in the args schema (LangGraph injects it under the hood), so JSON schema generation works |

---

## 2026-08-30 — `models.models` is lazy; missing API keys no longer kill `langgraph dev`

**Goal**: Stop `langgraph dev` from hanging silently when any single registered chat model has a missing API key. The previous behaviour eagerly instantiated every model in `config/models.toml` at import time, so a single missing `MiniMax_API_KEY` (the `default_model_name`) raised `ValueError` before the dev server could `bind()` a socket.

| Optimization | Before | After |
|--------------|--------|-------|
| `default_model` | Eager `BaseChatModel` instance, built at module import | `None`; `get_default_model()` builds it on first call |
| `_load_registry` | Loop over `config["model"]` and call `get_model(...)` for each (which calls `_resolve_api_key`) | Loop over `config["model"]` and stash `ModelConfig` objects only — no model is constructed at import time |
| Missing key behaviour | Whole registry import fails; `langgraph dev` exits; `default_model_name` never resolves | `get_default_model()` tries the configured default, then walks every other registered model until one constructs; surfaces the aggregate error only if **every** model is unusable |
| Callers | `ui.py`, `cli.py`, `observability/__main__.py` import `default_model` directly | Same callers now import `get_default_model()` / `_model_configs` / `get_model_by_name` |
| Symptom in dev | Background `langgraph dev` process `S+` for >1 min, no `LISTEN` on `:8000`, browser shows `Failed to retrieve assistant: fetch failed` | `langgraph dev` boots in ~1s and binds `:8000` even if some API keys are missing; users with a valid key for any model can run the app |

---

## 2026-08-31 — SQL gate redraft and chat_completion stall exit

**Goal**: Stop the SQL-stage ReAct loop when the user rejects GMV for revenue (or any gate redraft) and the model keeps calling `chat_completion` without updating SQL.

| Optimization | Before | After |
|--------------|--------|-------|
| SQL gate `deny-comments` | Only set `deny_feedback`; stale `draft_sql` + `sql_reasons` made the subgraph think it was done | Clear SQL contract fields so `generate_sql` must redraft with gate feedback in the system prompt |
| Cards gate `deny-comments` | Only set `deny_feedback` | Clear `cards_reasons` so fetch must re-fill the gate reason map |
| Subgraph exit on stall | `chat_completion` did not end state-based subgraphs; model could loop with inner monologue | Force subgraph END after two consecutive `chat_completion` tools without the stage contract |
| Incomplete subgraph exit | Outer graph could spin `write_cards_artifact` ↔ `generate_sql` forever | Route to the human gate when the stage contract is still empty after the subgraph ends |

---

## 2026-08-31 — Post-done follow-up always restarts pipeline, history for context

**Goal**: After `done`, every new user message reruns fetch → gates → sql → execute, while the LLM uses chat history to interpret corrections and follow-ups.

| Optimization | Before | After |
|--------------|--------|-------|
| `done` + follow-up chat | Sometimes short-circuited to SQL-only on correction-shaped text | Always reset turn fields to `fetch`; preserve `messages` for context |
| Fetch / SQL prompts | No guidance on multi-turn threads | Instruct models to read prior messages for intent but still run stage tools |

---

## 2026-08-31 — MiniMax tool-call chain repair before LLM invoke

**Goal**: Stop HTTP 400 / error 2013 (`tool call result does not follow tool call`) when Databot replays checkpoint history to MiniMax after parallel or interrupted tool batches.

| Optimization | Before | After |
|--------------|--------|-------|
| History sent to the model | Raw checkpoint messages, including assistant planning text + partial parallel tool results | Sanitize before every `step_llm`: strip assistant content on tool-call turns, synthesize missing `ToolMessage`s in call order |
| Fetch-stage prompt | Encouraged parallel RAG + glossary tool calls in one step | One tool call per model step (provider-safe) |

---

## 2026-08-31 — `fetch_related_models` provider-safe tool schema

**Goal**: Stop `fetch_related_models` from failing with `Cannot instantiate typing.Union` on strict OpenAI-compatible providers (GLM, MiniMax).

| Optimization | Before | After |
|--------------|--------|-------|
| `Command` import | `langchain_protocol.Command` (a `typing.Union` alias — `Command(...)` raised at runtime) | `langgraph.types.Command` (real LangGraph command object) |
| Return type | `Command \| list[dict]` union confused Pydantic schema generation | Always returns `Command` with staged refs in the tool message |
| `layer` / `chunk_type` args | `Literal` types → JSON Schema `const` / `enum` | Plain `str` with in-body validation |
| Tool schema build | `create_schema_from_function` could fail on the union return | Schema builds cleanly; no `const`/`enum` traps in the bound tool spec |

---

## 2026-08-31 — Databot chat: hide inspector/thinking; gate action hints

**Goal**: Cleaner CopilotKit chat (no dev Inspector link or ReAct planning prose) and clear user instructions when a human gate opens.

| Optimization | Before | After |
|--------------|--------|-------|
| Chat assistant rows | Empty tool-only turns showed “View in Inspector (local only)”; LLM planning text appeared between tool calls | Custom assistant renderer hides narration and disables the inspector toolbar |
| Reasoning rows | Model “thinking” blocks could appear in the sidebar | Reasoning message slot suppressed in the Databot message view |
| Gate instructions | Gate UI only in the right column; checkbox vs Approve distinction unclear | Chat banner + gate panel “how to” steps; Cards/SQL tabs explain refine vs workflow buttons |
| Gate interrupt copy | Generic “approve or halt?” question | Interrupt payload lists numbered steps (Cards tab → gate panel decision) |

---

## 2026-09-01 — Databot right panel: cards, gate, and tool cards

**Goal**: Clearer artifact panel during fetch/gate stages and fix false-empty semantic search in chat.

| Optimization | Before | After |
|--------------|--------|-------|
| Artifact lists | Separate “Staged” / “Committed candidates” sections confused users | Single card list: `committed_cards` when present, else `staging_cards` |
| Card / gate chrome | Plain list rows | Accent bars, relevance score bars, chip grids; compact gate tiles with colored decision buttons |
| Semantic search tool card | Parsed tool JSON as a bare array → “No matching models” while hits existed | `parseFetchRelatedModelsResult` reads `staged` / `staging_total`; shows “Found N models…” |
| Gate payload | Full column/metric blobs in interrupt JSON | Slim `review_cards` summary; full schema stays in Cards tab |
| Cards vs gate actions | Unclear why checkboxes and Approve both exist | Hint copy: checkboxes refine selection; gate buttons advance the workflow |

---

## 2026-09-01 — Databot chat sidebar: user messages, gates, and New chat

**Goal**: Chat shows user-facing prose (not inner monologue) alongside tool cards; gates and session reset behave predictably.

| Optimization | Before | After |
|--------------|--------|-------|
| Assistant + tool turns | Planning text or empty body; or all prose hidden when tools present | Show short user-facing status when present; hide third-person / tool-name monologue; `chat_completion` renders as an assistant reply bubble |
| Reasoning / Inspector | Thinking rows and “View in Inspector (local only)” on tool-only turns | Reasoning slot suppressed; custom assistant message disables inspector toolbar |
| Gate chat notice | Banner never appeared (`pendingInterrupts` unused; banner outside scroll) | Detect `gate_cards` / `gate_sql` from agent state + subscribe; banner at end of message list |
| SQL gate feedback | Regenerate in SQL tab duplicated gate “Request changes” | Hide Regenerate while `gate_sql` is open; gate panel owns LLM rewrite feedback |
| New chat | Empty `execution_result: {}` read as failure; `stage` stuck on Results | Reset `stage` to `fetch`, clear result; Results tab shows “No execution result yet.” |
| Chat style prompt | “Emit ONLY tool calls” → no user-visible status | Allow one short user-facing line per turn; forbid “The user wants me to…” and tool return values in prose |

---

## 2026-09-02 — Databot cards gate, turn completion, and graph cleanup

**Goal**: Simplify the cards gate path, end turns with a user-visible summary, and drop unused graph stages.

| Optimization | Before | After |
|--------------|--------|-------|
| Turn completion | `end_with_summary` only set `stage=done` with no reply | LLM synthesizes models, SQL, results, and conflicts into a final assistant message |
| Fetch-stage commit tool | `add_card_to_state` (ambiguous vs `staging_cards`) | `commit_cards` (staging → `committed_cards`) |
| Cards gate prep | LLM called `mark_cards_selected` / `write_gate_reasons` inside fetch subgraph; two prep nodes with JSON-only reasons | Single outer `prepare_cards_for_gate`; `model.invoke` on full `state.messages` plus an ephemeral instruction |
| Cards state naming | `candidate_cards` / `selected_cards` | `committed_cards` (LLM commit) / `review_cards` (human gate) |
| Post-execute flow | `execute_sql` → `chart_question` → `end_with_summary` | `execute_sql` → `end_with_summary`; `execute` stage sets `done` |

---

## 2026-09-02 — Databot prompts and routing constants

**Goal**: Keep stage-specific prompt text and graph wiring maintainable as Databot v2 grows.

| Optimization | Before | After |
|--------------|--------|-------|
| Prompt layout | One 450+ line `prompt.py` mixed system, idle, fetch, SQL, gate-prep, and turn-summary text | `prompts/` package with `system.py`, `idle.py`, `fetch.py`, `sql.py`, `gate_prep.py`, `turn_summary.py`; `prompt.py` re-exports for compatibility |
| Node / stage names | Bare strings repeated across routing dicts and `add_node` calls | `agent/react/databot/_constants.py` with `NODE_*`, `STAGE_*`, and shared route maps |

---

## 2026-09-02 — Agent-scoped tool registry (`bind_tool_to_agent`)

**Goal**: Declare which agent (and subgraph identifier) owns each tool; agents resolve tools from the registry instead of ad-hoc loaders.

| Optimization | Before | After |
|--------------|--------|-------|
| Tool ownership | `tools/loader.py` assembled per-agent lists by hand | `@bind_tool_to_agent("agent,identifier")` registers tools on `AgentSpec.register_tools` at import |
| Agent startup | Databot/Knowledge called `load_data_tools` / `load_knowledge_tools` | `register_dynamic_tool_bindings()` for MCP, then `get_agent_tools` / `get_all_registered_tools` |
| Databot stages | `graph._build_stage_tool_lists` filtered a flat tool bag by name | Fetch / SQL / execute stages read identifiers `fetch`, `sql`, `execute` directly |
| Knowledge catalog | Loader chose MCP DataHub or native GraphQL inline | Native tools bind to `knowledge,catalog`; MCP replaces that bucket when the DataHub MCP server is up |
| Agent tool scopes | `get_all_registered_tools` / manual merges | `tool_scopes.py` + `RegistryScopedTools.tools_for_scope`; not on `BaseAgent` / `BaseReactAgent` |

---

## 2026-09-03 — Lean installs and unified local runtime paths

**Goal**: Slim the default install and consolidate machine-local state (checkpoints, profiles, logs, offload) under one configurable tree.

| Optimization | Before | After |
|--------------|--------|-------|
| Default `pip install` | Pulled torch, Qdrant client, K8s client, CopilotKit stack, and ingest parsers | Core CLI + Hive/Trino/MCP only; opt-in `tahoepilot[web]`, `[k8s]`, `[rag]` |
| Local Qdrant binary | Unclear whether `docker/qdrant/bin/` ships with the package | Documented as dev-only; PyPI wheel excludes it; Docker Compose is the supported path |
| Local data layout | `checkpoints.sqlite`, `profiles/`, `logs/`, `offload_store/` at repo root | Single `.local/` tree; paths in `config/local.toml` `[paths]` with `TAHOEPILOT_*` / `AGUI_CHECKPOINT_DB` env overrides |
| Path resolution | Scattered per entry point; CLI used repo-root `profiles/` while some agents used `agent/profiles/` | `settings/local_config.py` builds one `LocalPaths` snapshot for CLI, AG-UI, agents, and compression |

---

## 2026-09-03 — Intent router: single handoff; composite → Plan

**Goal**: Stop Intent from duplicating Plan's multi-step orchestration; keep Intent as a fast classifier and router.

| Optimization | Before | After |
|--------------|--------|-------|
| Intent role | Classify, build per-step plan, run `PlannedAgentChain` | Classify, publish one `route_target`, hand off with the original user question |
| Composite requests | Ordered specialist chain inside Intent | Route to `plan`; Plan owns decomposition and delegation |
| State / prompt | `execution_plan`, `plan_draft`, per-step tasks | `route_target` only; prompt asks for intention labels, not step instructions |
| Agent chain | `PlannedAgentChain` in Intent path | Removed; `StatusRoutedAgentChain` / `StaticAgentChain` remain for other callers |

---

## 2026-09-04 — Knowledge follow-up delegation and UI reply

**Goal**: Make knowledge follow-ups delegate reliably under `langgraph dev` and show only the final `chat_completion` answer in the Web UI.

| Optimization | Before | After |
|--------------|--------|-------|
| `invoke_knowledge` under async tools | Nested Knowledge agent ran in the same event loop and hit blockbuster blocking errors | Specialist runs in a worker thread with its own event loop |
| Knowledge subgraph exit | `chat_completion` ended the subgraph without mirroring reply to an AIMessage | Same `inject_completion_as_ai` wiring as top-level ReAct agents |
| Web UI chat bubble | ReAct planning prose leaked when the message also had tool calls | Internal narration is hidden whenever heuristics match, even with tool calls |
| Follow-up prompt | Required `invoke_knowledge` before answering from thread evidence | Prefer thread/cards evidence; call `chat_completion` directly when sufficient |

## 2026-09-04 — Cards gate vs artifact panel on follow-up

**Goal**: Keep the Cards tab, gate panel, and chat tool trace showing the same model set during follow-up requery and cards-gate review.

| Optimization | Before | After |
|--------------|--------|-------|
| Cards tab data source | Only `committed_cards`; could lag behind `review_cards` in AG-UI snapshots | At `gate_cards`, merge `committed_cards` + `review_cards` |
| Selected rows missing from pool | `review_cards` entries absent from `committed_cards` were invisible in the grid | Orphan selected cards render as extra tiles |
| Gate redraft | `deny-comments` kept old committed/review cards while fetch re-ran | Clear staging, committed, and review card lists on cards-gate redraft |
| Chat `commit_cards` card | Showed requested count from tool args even when fewer landed in state | Show committed model names from tool result; warn on request/commit mismatch |

## 2026-09-04 — Cards gate copy without LLM thinking

**Goal**: Replace meaningless gate “reasons” (parsed LLM monologue) with deterministic selection summaries humans can act on.

| Optimization | Before | After |
|--------------|--------|-------|
| `prepare_cards_for_gate` | Extra LLM call; line-split thinking leaked into per-option “LLM:” hover text | Build reasons from `selection_notes` / metrics / dims on committed cards |
| Gate subtitle | Long workflow boilerplate repeated under the title | Short line: model count + names |
| Approve button hover | “LLM: …” planning text | Static button hints only; card summary shown once in **Selection summary** |

## 2026-09-04 — Card gate per-option persuasion reasons

**Goal**: Each cards/SQL gate button shows why the reviewer should pick that option for this turn, separate from the factual model selection summary.

| Optimization | Before | After |
|--------------|--------|-------|
| `cards_reasons` / option `reason` | Deterministic card metadata in `approve`; static hints on every button | LLM writes one persuasive sentence per gate option |
| Selection summary | Mixed into `approve` reason | `cards_selection_summary` and interrupt `selection_summary` show model/metric facts only |
| Tool/prompt contract | `write_gate_reasons` as a generic reason map | Docstring + `PREPARE_CARDS_FOR_GATE_PROMPT` define per-option persuasion for the reviewer |

## 2026-09-04 — Stop SQL redraft monologue in chat

**Goal**: Gate feedback re-runs must not dump long DATE/SQL reasoning into the chat sidebar.

| Optimization | Before | After |
|--------------|--------|-------|
| Fetch / SQL subgraphs | `persist_plain_text=True`; tool-call turns still saved full assistant prose | `persist_plain_text=False`; strip message body when persisting tool-call turns |
| `step_reason` checkpoint | Any `AIMessage` with `tool_calls` kept planning text for the UI | Drop internal/long prose before append; tool trace carries the turn |
| Chat sidebar (fallback) | Long text beside tool calls still rendered | Hide narration and >200-char bodies when tool calls are present |

## 2026-09-04 — Gate option copy and closing summary

**Goal**: Gate buttons show why to pick each option, and a finished query always gets a chat summary.

| Optimization | Before | After |
|--------------|--------|-------|
| Cards gate reasons | Thinking / `Context:` lines were split into the four buttons | Isolated JSON-only prompt; reject think dumps; fall back to defaults |
| Closing chat line | Summary LLM `<think>` was treated as the answer (then hidden) or skipped | Strip think; if unusable, write a deterministic result summary |

## 2026-09-04 — Closing summary uses chat_completion

**Goal**: After SQL execution, the chat sidebar shows the same user-facing reply channel as the rest of Databot.

| Optimization | Before | After |
|--------------|--------|-------|
| Turn close | `end_with_summary` wrote a bare `AIMessage`; thinking models put the text in reasoning, which the sidebar hides | Emit `chat_completion(reply=…)` so CopilotKit renders `DatabotAssistantReply` |
| Follow-up detector | Skipped all `tool` messages, so a completed `chat_completion` still counted as unanswered | A `chat_completion` tool result counts as the reply to that human turn |

## 2026-09-04 — End the turn on empty tool calls

**Goal**: Remove the `chat_completion` tool; a user-visible reply is assistant text with no tool calls.

| Optimization | Before | After |
|--------------|--------|-------|
| Turn end | ReAct loops ended only after a `chat_completion` tool ran | Latest assistant message with no tool calls ends the loop |
| User-visible reply | Taken from the completion-tool `reply` argument | Taken from assistant message text (CLI, memory fold, Web markdown) |
| Staged subgraphs | Completion stall plus state keys | Unchanged state-contract exit; idle then end if keys stay empty |

## 2026-09-04 — Turn summary frames the original question

**Goal**: After SQL/cards gate redrafts, the closing summary should answer the user's data question, not the gate feedback thread.

| Optimization | Before | After |
|--------------|--------|-------|
| Question resolution | Turn summary used the latest human message, which after gate redrafts was synthetic feedback like "现在是2026.09.03" | Skip gate redraft messages and frame the summary on the original user question |
| Revision context | Gate comments were indistinguishable from the question | Gate revision comments are attached as secondary context; the prompt says to mention material changes briefly only |

## 2026-09-04 — Commit-cards failures on follow-up requery

**Goal**: When a follow-up requery resets pipeline state, card commit should not silently reuse stale staging ids from chat history.

| Optimization | Before | After |
|--------------|--------|-------|
| Fetch prompt | Follow-up note mentioned reset state but not stale ``staging_id`` | Explicitly re-fetch all models (fact + new dims) and never reuse ids from prior turns |
| Commit UI | "Only X of Y committed" with no reason | Surfaces backend issues such as ``unknown staging_id`` under the commit card |

## 2026-09-04 — Follow-up requery can re-commit prior models

**Goal**: Extending a prior answer (e.g. add a country breakdown) must still be able to commit the previous fact table.

| Optimization | Before | After |
|--------------|--------|-------|
| Requery staging | Pipeline wipe dropped approved cards; LLM reused dead ``staging_id``s | Requery keeps ``approved_cards`` for commit lookup; ``staging_cards`` stays this-turn fetch only |
| Commit lookup | Unknown id failed even when the same model was still approved | Resolves last approved ids / model names; this-turn staging wins if re-fetched |

## 2026-09-04 — Fix chat vs artifact layout squeeze

**Goal**: Stop the fixed Copilot sidebar and the artifact column from fighting for the same horizontal space.

| Optimization | Before | After |
|--------------|--------|-------|
| Chat shell | ``CopilotSidebar`` (fixed overlay on the right) inside a 2-column grid | Embedded ``CopilotChat`` in a dedicated left column (~34vw) |
| Working state | Artifact panel consumed most of the width; chat was a thin strip on the edge | Artifact + gate use the remaining flex space; gate dock sits above Cards/SQL/Results |

## 2026-09-04 — Databot UI visual refresh

**Goal**: Replace the default-template look with a current product UI so chat and working state feel like one workspace.

| Optimization | Before | After |
|--------------|--------|-------|
| Visual system | Arial, flat white panes, hard gray borders, native checkbox | Plus Jakarta type, lake-blue tokens, rounded panes, switch + pill actions |
| Workspace chrome | Header and columns sat on a blank page with 1990s form controls | Soft canvas, glass topbar, card columns, Copilot input restyled to match |

## 2026-09-07 — RAG document graph and shared ingest

**Goal**: One document → paragraph → chunk model for Jira, Drive, and dbt ingest, with a single embed/upsert path.

| Optimization | Before | After |
|--------------|--------|-------|
| Ingest shape | Each source built ad-hoc dicts and copied the embed/upsert loop | Shared `Document` / `Paragraph` / `Chunk` graph plus `upsert_documents` |
| Markdown / PDF sections | A file was one blob before character chunking | Heading-aware paragraphs, then the same length splitter |
| Neighbor navigation | Chunk seq lived only in unused dataclasses | Payload carries `prev_chunk_seq` / `next_chunk_seq` for later expansion |

## 2026-09-08 — RAG source packages

**Goal**: Keep the shared ingest graph with the rest of RAG, and name modules after what they do.

| Optimization | Before | After |
|--------------|--------|-------|
| Package layout | Shared graph lived in `nrag/`; Jira was split across wrappers; Drive and dbt sat as extra ingest modules | Shared graph lives in `rag/`; each source has its own package |
| Module names | `data`, `split`, `pipeline`, `pdf`, `store`, `google_drive`, `model` | `document`, `chunking`, `ingest`, `markdown`, `qdrant`, `drive`, `dbt` |

## 2026-09-08 — Hybrid search and rerank

**Goal**: Make BGE-M3 dense+sparse retrieval actually run, then rerank fused hits.

| Optimization | Before | After |
|--------------|--------|-------|
| Sparse embeddings | `SentenceTransformer.encode` called with FlagEmbedding kwargs; ingest reused the wrong batch vectors | Local path uses `BGEM3FlagModel`; each chunk upserts its own dense vector plus a sorted sparse vector |
| Retrieval | Dense `.tolist()` / raw lexical dict, filter only after RRF, rerank object used as a point | Qdrant hybrid prefetch (filter on each branch) → RRF → cached BGE reranker; OpenAI embeddings stay dense-only |

## 2026-09-08 — dbt hybrid retrieve

**Goal**: Let dbt model search use the same dense+sparse path as Jira, and keep old collections from 400ing.

| Optimization | Before | After |
|--------------|--------|-------|
| dbt collection | Unnamed dense `dbt_models`; hybrid `using="dense"` failed; rerank only saw `description` | All search is dense+sparse RRF on hybrid collections; non-hybrid collections error and must be re-ingested with `--recreate-collection` |

## 2026-09-08 — Ingest plan and checkpoint resume

**Goal**: Split ingest into a file-level task list plus a resumable checkpoint, so a long job can stop and continue without re-scanning the source tree.

| Optimization | Before | After |
|--------------|--------|-------|
| Ingest CLI | One command scanned the source and upserted everything in a single run | `plan` writes a task list and empty checkpoint; `run` reads them and upserts |
| Interrupt recovery | A failed job had to start over (Jira could only skip leading CSV rows) | If `--checkpoint` is set, `run` resumes from that file; a missing checkpoint starts from the beginning; progress is saved after each file batch |

## 2026-09-08 — Drive unzip-first, dbt pack, local hybrid only

**Goal**: Match ingest to how sources are prepared, and keep every dbt description in the index.

| Optimization | Before | After |
|--------------|--------|-------|
| Drive zips | plan/run ingested zip archives plus extracted files | Zip files are skipped; ingest the unzipped tree |
| dbt text | Two points per model; embed/payload truncated at a char cap | Columns and metrics packed into as many chunks as needed; no truncation |
| Embeddings | Local BGE or OpenAI dense-only (empty sparse) | Local BGE-M3 only; empty dense or sparse is an error |

## 2026-09-08 — Ingest failures, Jira ids, embedding-sized chunks

**Goal**: Failed batches must not look complete, Jira ids must be stable, and Drive/Jira chunks must fit the encoder window.

| Optimization | Before | After |
|--------------|--------|-------|
| Batch failure | Embed/upsert errors were printed and the file was checkpointed | Remaining batches still run, then ingest raises so `run` does not mark the file complete |
| Jira point id | Missing Issue id used `hash(issue_key)` (process-unstable) | `stable_point_id(issue_key)`; integer Issue id still used for single-chunk tickets |
| Chunk window | Drive split at 4000 chars then embed-truncated to 2000; Jira was one truncated blob | Drive and Jira length-split to `[embedding].max_chars`; Jira comments are their own paragraph |

## 2026-09-21 — BGE-M3 sparse on macOS

**Goal**: Jira ingest must not fail mid-run with empty sparse vectors on Apple Silicon.

| Optimization | Before | After |
|--------------|--------|-------|
| Embed device | FlagEmbedding auto-used `mps:0`; batched encode often returned empty lexical weights | Unset device defaults to `mps` on macOS; `mps:N` → `mps`; empty sparse re-encodes on CPU, then tokenizer lexical fallback if still empty |

## 2026-10-08 — Fetch stage can end with no RAG cards

**Goal**: A failed or empty model search must not trap the fetch stage.

| Optimization | Before | After |
|--------------|--------|-------|
| Fetch exit | Stage ended only when `committed_cards` was non-empty, so a broken `fetch_related_models` left nothing to commit | `commit_cards` sets `cards_committed`, including `selections=[]`, and that ends the stage with no models |

## 2026-10-08 — Search tools use hybrid aug collections

**Goal**: Point retrieval at the named dense+sparse indexes instead of the old dense-only collections.

| Optimization | Before | After |
|--------------|--------|-------|
| dbt search | `fetch_related_models` read dense-only `dbt_models` and failed the hybrid check | Reads `aug_dbt_models` (289 schemas, hybrid) |
| Jira search | Profiles targeted `jira_tahoe` / `jira_core` / `jira_data_engineer` / `jira_data_science` / `jira_sqd` | Reads `aug_jira_tahoe`, `aug_jira_core`, `aug_jira_de`, `aug_jira_ds`, `aug_jira_sqd` |

## 2026-10-08 — Rerank loads from a local snapshot

**Goal**: Search must rerank with the configured cross-encoder when huggingface.co resets the connection.

| Optimization | Before | After |
|--------------|--------|-------|
| Rerank load | Each search HEAD-requested `BAAI/bge-reranker-v2-m3` from huggingface.co and stalled on connection reset | Weights download once, via the mirror when the default host resets, then every search loads that snapshot and reranks |

## 2026-10-19 — BGE models download before search

**Goal**: Search loads the two local BAAI models from disk instead of fetching them on the first tool call.

| Optimization | Before | After |
|--------------|--------|-------|
| Model download | First `fetch_related_models` downloaded `BAAI/bge-m3` and `BAAI/bge-reranker-v2-m3`; the embedder snapshot failed on `imgs/.DS_Store` | `python -m rag download` fetches both into `~/.cache/tahoepilot/models`, skipping that file; search only loads those directories |

## 2026-11-01 — Turn invoke takes SessionUserRequest

**Goal**: One accepted user request is the input to graph invoke and interrupt resume.

| Optimization | Before | After |
|--------------|--------|-------|
| Turn invoke | `ainvoke` took a raw state dict plus a separate thread config | `ainvoke_resolving_interrupts` takes `SessionUserRequest`; first invoke uses `state`, thread id comes from `session_id` |
| Agent run | `run` prepared a partial state, then invoked | `run` awaits `accept_user_request` and passes that request through |
| ReAct turn prep | `BaseReactAgent` built input via `SessionTurnBuilder` | Constructs `PromptProcessor` and reuses `accept_user_request` |
| ReAct inheritance | React reimplemented turn accept, output, and duplicated store/listener | Shared lifecycle stays on `BaseAgent`; React only adds tools, router, and graph build |
| Session state | `SessionAgentState` carried ReAct counters (`tool_call_count`, idle, failed tools) | Base session state is identity + messages; `ReactAgentState` adds loop bookkeeping |
| Compression switch | `enable_compression` could turn the compressor off | Flag removed; ReAct always builds the compressor |
| Compression config | Resolved inside `BaseReactAgent.build_graph` | Stored on `BaseAgent` at init / `bind`; ReAct reads `self.compression_config` |
| Compressor | Built in ReAct `build_graph` from config + model | `BaseAgent` owns the compressor; init takes config, rebuilds when model or config is set |
| ReAct system inject | `build_react_graph` started with `inject_system_prompt` | Loop starts at compress / `step_reason`; system prompt is expected in the initial messages |

## 2026-11-01 — System prompt layout from config

**Goal**: Assemble each agent's system prompt from an ordered config layout instead of hardcoded Python sections.

| Optimization | Before | After |
|--------------|--------|-------|
| System prompt text | Role, rules, and extras lived in assembler subclasses | Each agent has a TOML spec: ordered `layout` plus named sections |
| Extension blocks | Python `extension_blocks()` appended after general rules | Extra sections are ordinary layout entries in the same file |
| Assembler init | Instantiating a subclass built the prompt in code | `SystemPromptAssembler.from_config(name)` loads that agent's spec |
| Shared vs specialist | Inheritance copied and overrode methods | Child specs `extends` a parent and replace or append sections |

## 2026-11-01 — One config file per agent

**Goal**: Keep each agent's settings in a single file, with the system-prompt assembler as one table in that file.

| Optimization | Before | After |
|--------------|--------|-------|
| Agent settings | Description, intention, and MCP lists lived in the Python registry; prompts were separate TOML files | `config/agents/<name>.toml` holds identity, MCP, and `[system_prompt]` |
| Assembler | The prompt file *was* the agent prompt config | `[system_prompt]` is one item: `layout`, `extends`, and named sections |

## 2026-11-01 — Typed run context from agent TOML

**Goal**: Centralize per-agent loop limits and ReAct prompt snippets in config instead of scattered constructor kwargs.

| Optimization | Before | After |
|--------------|--------|-------|
| Run limits | `max_tool_calls` passed ad hoc into agents and `AgentCatalogSettings` | ReAct limits live only on `ReactRunContext`; TOML `[run_context]` merges from `tahoe` (not `BaseAgent`) |
| ReAct prompts | Dataclass or inline kwargs at each call site | Same `ReactRunContext` dict for loop limits and step prompts; subgraphs override via `react_run_context_with` |
| Factory defaults | Catalog stored loose int fields | `AgentCatalogSettings.for_agent(name, **overrides)` loads TOML then applies CLI/eval overrides |

## 2026-11-01 — Unified request finalization

**Goal**: One turn-teardown path for checkpoint snapshot policy, profile refine, and agent sidecars.

| Optimization | Before | After |
|--------------|--------|-------|
| Profile refine | Optional ``refine_user_profile`` node inside ``build_react_graph`` | ``BaseReactAgent.request_teardown`` + ``run_refine_user_profile`` after ``run`` |
| Checkpoint shaping | ``TurnMessagePolicy.convert_to_snapshot`` stub | ``finalize_request`` merges policy patch via ``graph.aupdate_state`` |
| Databot JSONL | Removed standalone graph nodes | ``DatabotAgent.request_teardown`` calls ``persist_databot_turn_artifact`` |
| In-graph option | N/A | ``make_finalize_request_node`` when a graph must finalize before ``END`` |

## 2026-11-01 — Databot package consolidation

**Goal**: Fewer modules and OOP-centered graph, routing, gates, nodes, and subgraphs.

| Optimization | Before | After |
|--------------|--------|-------|
| Package layout | ~30 modules plus split ``prompts/*`` | Core types: ``graph``, ``nodes``, ``routing``, ``gates``, ``subgraphs``, ``scopes``, ``state``, ``stage_tools``, ``ui_actions``, ``card_staging``; thin re-export shims only where tests still import old paths |
| Graph assembly | Free functions and deleted segment wrappers | ``DatabotGraphBuilder.compile()`` wires nodes and ``DatabotRouter`` |
| Pipeline nodes | Separate ``execute``, ``stage_prep``, ``turn_summary``, ``follow_up_intention`` files | ``DatabotNodes`` factory class with entry, gates prep, execute, summary, classify |
| Human gates | ``gate_defaults`` plus procedural makers | ``HumanGateNodes`` plus defaults merged into ``gates.py`` |
| Prompts | Eight files under ``prompts/`` | Single ``prompts/__init__.py`` (stage strings + ``DatabotSystemPrompt``) |

## 2026-11-01 — Databot retrieval-only (no follow-up / knowledge)

**Goal**: Databot only runs the warehouse retrieval pipeline; knowledge Q&A stays on other agents.

| Optimization | Before | After |
|--------------|--------|-------|
| Follow-up classify | Extra LLM node split knowledge vs requery | Removed; a new message after ``done`` resets pipeline and starts ``fetch`` |
| Knowledge subgraph | ``invoke_knowledge`` delegated to KnowledgeAgent | Databot graph has no specialist runner or knowledge nodes |
| Agent wiring | ``DatabotAgent`` held an ``AgentCatalog`` only to spawn Knowledge | Catalog / ``SpecialistRunner`` dropped from Databot |

## 2026-11-01 — Retrieval history cards

**Goal**: Reuse this user's previously approved table cards before fetching new models.

| Optimization | Before | After |
|--------------|--------|-------|
| Turn artifact | JSONL dump of cards, SQL, and execution preview | Immutable ``DataRetrievalRecord`` (question, cards, SQL) appended per approved turn |
| New turn context | Only last-turn ``approved_cards`` in checkpoint | ``history_cards`` unpacked from that user's records into Databot state |
| Fetch order | Always ``fetch_related_models`` first | Check ``history_cards`` first; fetch only when history cannot cover the question |

## 2026-11-01 — In-process session and profile memory

**Goal**: Hydrate a session from the checkpointer and profile files only the first time it appears in the process.

| Optimization | Before | After |
|--------------|--------|-------|
| Turn start | Every turn called ``aget_state`` and read the user profile JSON | First sighting hydrates; later turns use ``SessionRuntime`` |
| User profile | ``FileProfileStore.load`` hit disk on every accept and refine | Profile stays in process memory; saves still write through to disk |
| Retrieval history | Databot re-read the JSONL sidecar on every new turn | Records and ``history_cards`` stay in memory after the first load |

## 2026-11-03 — Base agent vs ReAct listener hub

**Goal**: Keep ``BaseAgent`` on generic ``AgentListener`` only; wrap ReAct listeners in ``ListenerHub`` at the ReAct layer.

| Optimization | Before | After |
|--------------|--------|-------|
| Listener init | ``BaseAgent`` coerced ``ReactAgentListener`` into ``ListenerHub`` | ``BaseAgent`` stores ``agent_listener`` as given |
| ReAct / eval hooks | ``register_secondary`` on ``BaseAgent`` | ``ReactListenerAgentMixin`` + ``react_listener_hub`` on ReAct agents (and Plan/Databot) |

## 2026-11-03 — BaseAgent takes SessionRuntime

**Goal**: Construct agents with in-process session/profile runtime directly instead of wrapping ``ProfileStore`` inside ``BaseAgent``.

| Optimization | Before | After |
|--------------|--------|-------|
| ``BaseAgent`` init | ``profile_store`` coerced to ``SessionRuntime`` in the base class | Required ``session_runtime: SessionRuntime`` |
| Factory / ``create`` | Passed disk store into agent constructors | ``ensure_session_runtime(profile_store)`` at registry and CLI boundaries |
| Agent profile access | ``profile_store`` property on ``BaseAgent`` | ``session_runtime`` only |

## 2026-11-03 — TurnMessagePolicy rename

**Goal**: Name the checkpoint message restore/snapshot hook after its behavior, not system prompt assembly.

| Optimization | Before | After |
|--------------|--------|-------|
| Policy type | ``PromptStrategy`` / ``DefaultPromptStrategy`` | ``TurnMessagePolicy`` / ``DefaultTurnMessagePolicy`` |
| ``BaseAgent`` init | ``prompt_strategy=`` | ``turn_message_policy=`` |

## 2026-11-03 — SessionRecord without embedded profile

**Goal**: Keep one in-process copy of each ``UserProfile`` in ``SessionRuntime._profiles``, not again on every ``SessionRecord``.

| Optimization | Before | After |
|--------------|--------|-------|
| Session cache | ``SessionRecord`` held ``profile`` plus ``_profiles[user_id]`` | ``SessionRecord`` is ``session_id``, ``user_id``, ``values`` only |
| Turn accept | Used ``record.profile`` | ``runtime.load(record.user_id)`` from the user cache |
| Agent profile access | ``profile_store`` property aliased ``SessionRuntime`` as ``ProfileStore`` | Use ``session_runtime`` only (``load`` / ``save`` / ``root`` / ``disk``) |

## 2026-11-03 — BaseAgent graph lifecycle

**Goal**: Graph is compiled in ``build_graph`` only; no optional constructor injection or ``compile_graph_if_ready`` helper.

| Optimization | Before | After |
|--------------|--------|-------|
| ``BaseAgent.__init__`` | Optional ``graph=`` pre-built | ``_graph`` starts ``None``; tests assign ``agent._graph`` when needed |
| Agent ``create`` | ``await compile_graph_if_ready()`` | ``await build_graph()`` when ``model`` and ``checkpointer`` are set |
| Catalog | Also calls ``build_graph`` when graph missing | Unchanged |

## 2026-11-03 — ``inject_history_state`` hook name

**Goal**: Name the accept-turn state hook for merging prior / sidecar state into the invoke payload.

| Optimization | Before | After |
|--------------|--------|-------|
| ``BaseAgent`` hook | ``fresh_turn_fields`` | ``inject_history_state`` |
| Plan/Databot defaults helper | ``fresh_turn_state_defaults`` | ``inject_history_state_defaults`` |

## 2026-11-03 — Turn commit naming (``inject`` / ``commit`` pair)

**Goal**: Replace ``finalize_request`` / ``request_teardown`` with names that match ``inject_history_state`` and separate patch assembly from subclass hooks.

| Optimization | Before | After |
|--------------|--------|-------|
| End-of-turn patch | ``finalize_request`` | ``turn_commit_patch`` (policy + extras) |
| Subclass hook | ``request_teardown`` | ``commit_turn_extras`` |
| Persist patch | ``apply_finalize_request`` | ``commit_turn`` |
| In-graph node | ``make_finalize_request_node`` | ``make_turn_commit_node`` (``agent/turn_commit.py``) |

## 2026-11-03 — Drop ``agent.session_state``

**Goal**: Session checkpoint state lives on ``SessionRuntime`` and the LangGraph checkpointer, not on the reusable agent instance.

| Optimization | Before | After |
|--------------|--------|-------|
| After ``run`` / ``accept`` | Copied state onto ``self.session_state`` | Callers use ``AgentTurnResult.state`` / ``SessionUserRequest.state`` only |

## 2026-11-03 — Turn commit on ``TurnMessagePolicy``

**Goal**: Turn-end side effects and checkpoint patches belong on the injected ``TurnMessagePolicy``, not ``BaseAgent`` overrides.

| Optimization | Before | After |
|--------------|--------|-------|
| ReAct profile refine | ``BaseReactAgent.commit_turn_patch`` | ``ReactTurnMessagePolicy.commit_turn_state`` |
| Databot history sidecar | ``DatabotAgent.commit_turn_patch`` | ``DatabotTurnMessagePolicy.commit_turn_state`` |
| ``BaseAgent`` | Subclass ``commit_turn_patch`` hook | ``commit_turn`` → ``TurnMessagePolicy.commit_turn_state`` (full state) |

## 2026-11-03 — ``commit_turn_state`` returns merged checkpoint

**Goal**: Policy returns the full post-commit checkpoint dict; ``commit_turn`` persists it as-is.

| Optimization | Before | After |
|--------------|--------|-------|
| Policy return | Incremental patch merged in ``BaseAgent`` | ``commit_turn_state`` returns ``dict(state)`` plus updates |
| API name | ``commit_turn_patch`` | ``commit_turn_state`` |

## 2026-11-03 — ``history_state`` at turn accept

**Goal**: Name the accept-turn hook ``history_state(prior)`` — fields derived from prior checkpoint / sidecars.

| Optimization | Before | After |
|--------------|--------|-------|
| ``BaseAgent`` hook | ``from_history_state`` | ``history_state`` |

## 2026-11-03 — Turn input builder and policy-owned history

**Goal**: One type assembles full invoke input (messages + session fields + history-derived state); agents no longer override accept-turn hooks.

| Optimization | Before | After |
|--------------|--------|-------|
| Turn accept assembly | ``PromptProcessor`` for messages; ``BaseAgent.history_state`` for other fields | ``SessionTurnProcessor.new_turn_state_with_messages`` delegates non-message fields via ``history_fields`` |
| Plan/Databot history | Overrides on ``PlanAgent`` / ``DatabotAgent`` | ``PlanTurnMessagePolicy`` / ``DatabotTurnMessagePolicy`` |
| ReAct per-turn counters | Implicit via agent hook | ``ReactTurnMessagePolicy.history_state`` → ``ReactAgentState.fresh_turn_defaults()`` |
| Agent surface | ``_prompt_processor`` | ``session_turn_processor`` (``SessionTurnProcessor``) |

## 2026-11-03 — Full assistant messages in step_reason checkpoint

**Goal**: Stop filtering what ``step_reason`` appends to checkpoint history.

| Optimization | Before | After |
|--------------|--------|-------|
| Checkpoint append | ``_response_for_checkpoint`` / ``persist_plain_text`` could drop plain text or strip tool-turn prose | Always append the model ``AIMessage`` as returned |
| Builder | ``persist_plain_text`` on ``build_react_graph`` | Removed |

## 2026-11-03 — Single ReAct tool budget key

**Goal**: One limit field for tool rounds per turn.

| Optimization | Before | After |
|--------------|--------|-------|
| Run context | ``max_tool_calls`` plus optional ``max_tool_steps`` (router) | ``max_tool_calls`` only for prompt, routing, and ``tool_call_count`` |

## 2026-11-03 — Unified agent listener

**Goal**: One ``AgentListener`` type for turn output and ReAct graph hooks; no separate react listener or mixin.

| Optimization | Before | After |
|--------------|--------|-------|
| Listener types | ``AgentListener`` vs ``ReactAgentListener`` + ``ReactListenerAgentMixin`` | Single ``AgentListener``; ``BaseAgent`` always holds ``ListenerHub`` |
| Graph / agents | ``react_listener`` / ``agent_listener`` split | ``listener`` on ``BaseAgent``; ``register_secondary`` on ``BaseAgent`` |

## 2026-11-03 — Typed run context per agent kind

**Goal**: Match run configuration types and TOML shape to each agent architecture (ReAct, staged, handoff, nested ReAct).

| Optimization | Before | After |
|--------------|--------|-------|
| Run context | Single ``ReactRunContext`` on every agent | ``HandoffRunContext`` (intent), ``StageRunContext`` / plan (Plan), ``DatabotRunContext`` with nested ``react.*``, ``ReactRunContext`` for pure ReAct specialists |
| TOML | All ``extends = tahoe`` | ``stage`` parent for Plan/Databot; intent handoff-only; ``[run_context.react.fetch|sql]`` on databot |
| Catalog → specialist | Catalog dict replaced agent config | ``react_context_for_agent`` merges handoff/plan overrides into specialist ReAct settings |

## 2026-11-03 — Databot four pipeline phases

**Goal**: Collapse fine-grained checkpoint `stage` values into four product phases while keeping gate/fetch nodes in the graph.

| Optimization | Before | After |
|--------------|--------|-------|
| Checkpoint `stage` | Micro-stages (`fetch`, `gate_cards`, `sql`, `gate_sql`, `execute`, `done`) | Four phases: `prepare_cards`, `prepare_sql`, `execute_sql`, `summary` |
| Routing | Stage string doubled as node name in places | `DatabotPhase` + `node_for_state()` pick graph nodes (fetch, gates, generate) inside each phase |
| Frontend | Tab/gate UX keyed on micro-stages | Tabs follow phase; gate banner and SQL regenerate use pending interrupts + phase guards |

## 2026-11-03 — Databot module collapse

**Goal**: Cut the databot package down to the modules that still own behavior.

| Optimization | Before | After |
|--------------|--------|-------|
| Package shape | Phase, routing, layers, and a stack of re-export shims as separate modules | One `pipeline` module for phase names and routing; graph wiring lives in `graph`; shims removed |
| Stage prompts | Long fetch/SQL system prompts and a parallel `DatabotPhase.next()` machine that the graph never called | Live step prompts and gate/summary prompts only; phase changes are written by the gate nodes |
| Turn policy | Own module plus a profile-persistence wrapper | Policy sits on `DatabotAgent`; retrieval history stays in `DataRetrievalStore` |

## 2026-11-03 — Databot behavior on types

**Goal**: Keep databot behavior on the type that owns it, with module functions only where a framework requires them.

| Optimization | Before | After |
|--------------|--------|-------|
| Routing and gates | Free functions for phase routing, gate prompts, and reason parsing | `DatabotRoute` and `HumanGates` |
| UI patches and staging | Free functions shared by the server, tools, and gates | `DatabotUi` and `CardStaging` |
| Tool registration | Helper functions beside `@tool` wrappers | Wrappers stay at module scope for registry binding; command text and replies live on `StageCommands` / `HumanGates` |

## 2026-11-04 — Databot outer state vs layer ReAct

**Goal**: Keep the staged pipeline checkpoint lean; run fetch/SQL ReAct in isolated subgraphs and merge only pipeline fields plus session messages back to the outer graph.

| Optimization | Before | After |
|--------------|--------|-------|
| Checkpoint schema | Outer `DatabotState` carried ReAct counters (`tool_call_count`, etc.) with pipeline fields | Outer state is session + pipeline snapshots only; ReAct bookkeeping lives on inner `DatabotReactState` |
| Fetch / SQL loop | ReAct compiled as shared-state subgraph on the same checkpoint thread | Layer node invokes inner ReAct once (`checkpointer=None`); explicit input/output merge onto outer state |
| Stage guidance | Mixed attempts to extend generic ReAct builder | Fetch/SQL opening copy from agent TOML, injected on layer entry into session `messages` |
| Turn reset | Unused `fresh_pipeline` helper for partial pipeline clears | Turn accept uses policy `history_state` / baseline only; dead reset path removed |
| Package layout | Separate `pipeline`, `topology`, `graph`, `react_state`, `react_layer` modules | `graph.py` for routing, layer compile, and outer builder; all checkpoint/ReAct schemas and merge helpers on `state.py`; phase strings on `state.py` to avoid import cycles |

## 2026-11-04 — AgentConfig from file path

**Goal**: Give each agent one `AgentConfig` loaded from its TOML path, instead of a shared catalog of load methods.

| Optimization | Before | After |
|--------------|--------|-------|
| Config object | `AgentCatalog` cached files and `AgentConfig.load(name)` resolved `extends` | `AgentConfig(path)` is the only constructor; `extends` is resolved while reading that file |
| Agent wiring | Identity, prompt spec, and run context were loaded again inside each factory | Registry and `create()` pass the same `AgentConfig` into the agent |

## 2026-11-04 — System prompt from AgentConfig

**Goal**: Build the system prompt only from an `AgentConfig`, with sections as title plus text.

| Optimization | Before | After |
|--------------|--------|-------|
| Assembler input | `from_config(name)` and a `PromptSpec` with styles, bullets, includes, and runtime sources | `SystemPromptAssembler(config)`; each section is `title` + `text` |
| Section rendering | Assembler formatted bullets, numbered lists, mixed blocks, and `append_sources` | File text is used as written; Plan appends specialist cards after `build()` |

## 2026-11-04 — Agent file loader module name

**Goal**: Name the TOML loader after agent settings, not prompts.

| Optimization | Before | After |
|--------------|--------|-------|
| Module | `config/prompt_config.py` held identity, MCP, run context, and system prompt | `settings/agent_config.py` loads `config/agents/<name>.toml` |

## 2026-11-04 — Agent creation and tools live on AgentCatalog

**Goal**: Create every agent through one catalog, and inject tools at construction instead of looking them up from a spec object.

| Optimization | Before | After |
|--------------|--------|-------|
| Agent identity | `AgentSpec` held factory, config, intention, and mutable tool buckets | `AgentCatalog` registers factories and `AgentConfig`; `AgentSpec` is gone |
| Tool registration | `@bind_tool_to_agent` wrote onto `AgentSpec.register_tools` | Decorators call `AgentCatalog.register_tool`; MCP uses `register_mcp_tools` |
| Construction | Callers and tests called `XxxAgent.create()`, which loaded tools itself | `catalog.create(name)` loads tools and passes identifier buckets into the factory |

## 2026-11-04 — AgentConfig subclasses own run context

**Goal**: Stop passing a typed run context beside `AgentConfig`; each agent kind is a config subclass.

| Optimization | Before | After |
|--------------|--------|-------|
| Construction | Databot (and others) took `run_context=` and `agent_config=` | One `DatabotAgentConfig` / `ReactAgentConfig` / `PlanAgentConfig` / `IntentAgentConfig` |
| Run context | Loaders rebuilt a TypedDict from the generic config | The subclass resolves and types `run_context`; agents read `agent_config.run_context` |

## 2026-11-04 — Agent package behavior lives on classes

**Goal**: Stop scattering agent behavior as module-level functions; each operation belongs to the type that owns the data.

| Optimization | Before | After |
|--------------|--------|-------|
| Run context | `agent.run_context` loaders and dict accessors sat beside `AgentConfig` | Subclasses resolve context; `AgentConfig.as_int` / `DatabotAgentConfig.gates_from` read it |
| Routing and tools | `agent.registry` and `scoped_tools` wrapped the catalog | `AgentCatalog` owns intention routes and identifier buckets |
| Turn / chain / intent | Free functions parsed replies, interrupts, and intention payloads | Methods on `AgentTurnResult`, `ChainRunResult`, `IntentionResponse`, and `IntentOrchestrator` |

## 2026-11-06 — Agent tool sets live in agent config

**Goal**: Tools should not know which agents use them; an agent's tool set should be readable in one place.

| Optimization | Before | After |
|--------------|--------|-------|
| Tool ownership | `@bind_tool_to_agent("agent,scope")` stacks in ~15 tool modules; a pending queue covered import cycles | Tools only `@register_tool` (by name, or `key=` when names collide); `[tools]` in `config/agents/<agent>.toml` lists them per scope |
| Shared sets | Same trino / s3 / k8s / datahub lists repeated per decorator | `config/tool_groups.toml` groups, referenced as `"@trino"` etc. |
| Typos | A misspelled `"agent,scope"` string bound nothing, silently | `tests/test_agent_tool_scopes.py` fails on any unregistered configured name; runtime logs a warning (optional extras) |
| Name collision | Plan's stage `planning` and the generic `planning` both bound by decorator | Stage tool is registry key `plan.planning`; model-facing name unchanged |

`register_tool_binding` remains for runtime binding (tests, dynamic wiring). Static-only helper classes (`HumanGates`, `CardStaging`, `DatabotUi`, `DatabotRoute`, `PlanGraph`) became module functions; classes that own data keep their methods.

## 2026-11-06 — Module names match their contents

| Before | After | Why |
|--------|-------|-----|
| `observability/` (`observe.py`, `case.py`) | `evals/` (`listeners.py`, `tool_case.py`) | Holds eval suites, scoring and eval listeners; CLI is now `python -m evals` |
| `state/state.py` + `graph/edge.py` | `graph/state.py` | LangGraph state schemas and the readers ReAct routing uses |
| `agent/config.py` | `agent/run_context.py` | Run-context TypedDicts; distinct from `settings/agent_config.py` |
| `agent/prompt.py` (turn classes) | `agent/turn_messages.py` | `TurnMessagePolicy` / `SessionTurnProcessor` build and commit turn messages; `agent/prompt.py` keeps `SystemPromptAssembler` |
| `models/models.py` | `models/llm.py` | LLM config and factory |
| `rag/models.py` | `rag/local_models.py` | Downloads local BGE weights |
| `tools/common.py` | `tools/registry.py` | Tool registry and lookups |
| `tools/mcp/mcp.py` | `tools/mcp/client.py` | MCP config and client |
| `tools/rag/semantic.py` | `tools/rag/dbt_models.py` | dbt semantic-model search and table cards |
| `ui.py` | `langgraph_graphs.py` | Graph entry points for `langgraph.json` |

## 2026-11-06 — Safety and correctness sweep

**Goal**: Fix the defects found while documenting every subsystem, each with a regression test.

| Optimization | Before | After |
|--------------|--------|-------|
| CLI turns | Every non-intent agent failed with `TypeError` (`print_output` dropped from `run`) | `run(print_output=...)` restored; plan delegation and evals work again |
| Read-only SQL | `EXPLAIN ANALYZE INSERT/DELETE …` passed the guard and executed | The statement inside `EXPLAIN` must be read-only too |
| Databot gates | A typo or blank reply counted as dry-run and could run the query; a finished SQL redraft looped to the recursion limit | Unrecognized or empty replies re-ask; the SQL layer routes on draft completeness |
| Databot turns | Dry-run text promised no execution; halted turns saved history; stage instructions only on turn 1; web threads never reset | Dry-run text matches behavior; halts save nothing; instructions per turn; a new web question starts a fresh pipeline |
| Intent and plan | Turn 2 reused turn 1's question; clarification ran out per session; plan budgets leaked across stages and turns and ignored config; delegated Databot could not ask the user | Per-turn intent reset; per-stage plan budgets from config; plan passes its interrupt handler to specialists |
| Tool budgets | `Command`-returning tools never counted; budget exhaustion could end a turn with no reply | Every tool batch counts; the last step at budget answers in text |
| Tool errors | Several tools returned errors as text; a retryable Trino error was never retried; recovery prompts piled up in history | Failures raise classified errors; one retry rule for wrapper and node; guidance rides in the tool result |
| Context memory | `enabled = false` ignored; one-line results re-offloaded forever; fold archives unreachable; offload store never pruned; agents shared one store | Flag honored; previews capped; archive path in state; `offload_max_age_days` retention; reads resolve every store |
| Event loop | Profile refinement ran a model call on the event loop | Turn commit runs in a worker thread |
| RAG ingest | Failed files exited 0; `--recreate-collection` failed on a stale checkpoint; re-ingest left stale or duplicate points | Exit 1 with a summary; recreate starts fresh; points replaced per stable document key |
| Evals and dev script | No-tool cases capped at 0.67; `dev.sh stop` killed matching processes machine-wide and `status` called 404 alive | No-tool cases can score 1.0; `dev.sh` stops only its own process groups and reports 404 as not mounted |

## 2026-11-06 — One package per specialist

**Goal**: Every specialist lives in its own package, like Databot and Plan.

| Optimization | Before | After |
|--------------|--------|-------|
| Layout | `agent/specialists/<name>.py` beside empty leftover `<name>/` directories | `agent/specialists/<name>/<name>_agent.py`, re-exported from the package `__init__` |

## 2026-11-06 — Plan is routed like a specialist

**Goal:** Make intent the single entry point that hands each request to exactly one agent, with Plan as one of the choices.

| Optimization | Before | After |
|--------------|--------|-------|
| How Plan is chosen | Implicit: any request classified with two or more labels went to Plan | Plan declares the `PLAN` label and the classifier picks it, like any specialist, when a request needs several specialists |
| Classifier output | One or more labels, in execution order | Exactly one label; several labels are still accepted and go to Plan |
| Routable specialists | Only Databot (`DATA`) and Knowledge (`KNOWLEDGE`) | Every agent except intent: also `DIAGNOSTIC`, `ANALYSIS`, `SWE` |
| DATA vs ANALYSIS | Databot described as "retrieval or analysis" | Databot answers concrete data questions; exploration with Python and charts goes to data_analysis |

## 2026-11-07 — Docs site tech diagrams

**Goal**: Publish the existing READMEs as a GitHub Pages site, and replace ASCII architecture fences with Tahoe-green HUD drawings.

| Optimization | Before | After |
|--------------|--------|-------|
| Docs on the web | Markdown only, read on GitHub | MkDocs Material site assembled from the same files |
| Architecture drawings | Box-drawing characters in every README | Git stays ASCII; the site injects painted SVG (grid, HUD corners, kind icons, gated nodes) |
| Diagram sizing | Material's `figure { width: fit-content }` made the box narrower than the SVG, so every diagram was cropped at the right edge | `figure.tp-diagram` pinned to `width: 100%` and `.md-grid` widened to 72rem, so the 1120-unit canvases scale into the column |

## 2026-11-08 — Docs site reader pages

**Goal**: Make the published site readable by data-team users. No module names, no source snippets, no code-shaped identifiers; links stay on the site instead of pointing at files.

| Optimization | Before | After |
|--------------|--------|-------|
| Page content | Assembled from the repository READMEs, so every page carried `.py` names, config keys and code blocks | 14 hand-written reader pages under `docs_site/pages/`; the repository keeps its developer view |
| Site assembly | `gen-files` plugin emitted pages at build time (`assembler.py`, `gen_pages.py`) | Plain MkDocs over a static docs directory; the plugin and both modules are gone |
| Diagram labels | Painted the code-facing labels (`cli.py`, `agent/`, `.local/`, `AgentCatalog`) | `docs_site/diagrams.py` rewrites labels to reader words and refuses to paint a diagram that names a source file; SVGs are committed as static assets |
| Links | Doc links to source files were rewritten to GitHub blob URLs | Every link points at another page of the site |
| Enforcement | Review by hand | `tests/test_docs_site.py` builds the site and fails on module names, snippets, code-shaped identifiers, GitHub file links and unreadable diagram labels; the Pages workflow runs it before the build |

## 2026-11-16 — One lead agent replaces intent routing and the Plan pipeline

**Goal:** Make the front agent behave like mainstream agents: one lead agent owns the conversation, answers or asks when it can, plans only when a request needs several steps, and calls specialists as subagents with a written brief. Databot's human gates must keep working in the CLI and the web UI.

### Why (design discussion)

The discussion started from "is a user-request rewrite useful for Databot?" and traced the problem to how requests reach specialists:

- **Two front doors, two behaviors.** Intent handed the raw question to `{session}:route:{agent}` and got nothing back; Plan wrote a task, sent it to `{session}:{agent}`, and collected `step_results`. The same specialist had two separate histories in one session.
- **Lost context.** Intent kept `user_question` as the first wording, so clarification answers never reached the specialist ("show revenue" → "EU, Q3" arrived as "show revenue"). Intent never saw specialist answers, so follow-ups ("same, but by country") could not be resolved.
- **Rigid Plan.** Every Plan turn ran create → execute → adjust → summary with a mandatory `create_plan`: at least four LLM calls for a one-step request.
- **Gates only in the CLI.** Plan passed a blocking `on_interrupt` callback through a contextvar, which AG-UI cannot use.

Mainstream agents (Claude Code, Codex, Anthropic's research agent, OpenAI "agents as tools", LangGraph supervisor) settle on one lead agent that keeps the full conversation, calls specialists as tools with a written brief, and gets a condensed result back. Planning is a capability of that lead (a todo list it keeps), not a separate mandatory stage. Full-history handoff (swarm style) was rejected: it fills specialists' context with other agents' tool noise and spreads raw data rows.

Decisions taken with the user:

1. **Merge intent and Plan into one lead agent** (`lead`), including the web UI.
2. **When the lead plans:** answer directly only from the conversation or work record; ask one clarifying question when ambiguity would change the result; delegate once (no plan) when one specialist covers the request; write a plan when two or more specialists are needed or one step's output feeds the next.
3. **Plans update after every result,** not after a round. Step status is set by code (`delegate(step=N)`); rewriting the remaining steps is the LLM's job, nudged after each result.
4. **No plan at the start is fine.** The lead may add one mid-turn; the work record keeps the turn coherent either way. After two delegations without a plan, the step prompt suggests one (a nudge, not a rule).
5. **No "update before create" errors.** One `write_plan(steps)` tool replaces the whole list each time (like Claude Code's todo list), so there is no create/update split; bad input returns a message the LLM can fix.
6. **Write back results, not process.** Specialists return a short summary plus structured artifacts; their tool calls stay in their own run. No shared message list, no vector memory between agents.

### What changed

| Area | Before | After |
|------|--------|-------|
| Front agent | `intent` (classifier) → one specialist, or → `plan` | `lead`: one conversational ReAct loop (`agent/lead/`) |
| Specialist call | Raw question (intent) or written task (Plan), text scraped from the last AI message | `delegate(agent, task, context, step)` → `SubagentTask` brief → `SubagentResult` (`status`, `summary`, `artifacts`, `ui_state`) — `agent/subagent.py` |
| Where a specialist runs | Its own thread (`:route:` or `:{agent}`), separate run | Nested inside the lead's `delegate` tool call, under the lead's thread (`step_action:<task id>` namespace); fresh state per delegation |
| Human gates | Blocking contextvar callback; CLI only for delegated runs | Native LangGraph interrupt: the specialist's `interrupt(...)` pauses the lead's run; `Command(resume=...)` on the lead's thread resumes the gate without re-running earlier nodes |
| Plan | Mandatory `create_plan` + `planning(command=...)`; in-process store; fixed create/execute/adjust/summary stages | Optional `write_plan` (full replace) in checkpointed state; `delegate` marks steps; turn end marks leftover steps `skipped` |
| Context between specialists | None (intent) / `step_results` per turn (Plan) | `work_record` in the lead state, kept across turns (last 20 rows, artifacts on the newest 5); shown in the lead's per-step prompt; the lead copies what a task needs into `context` |
| Question rewrite | None | The lead writes a standalone `task`; the specialist sees both the user's words and the task (databot's gate brief and retrieval history get a self-contained question) |
| Profile refinement | Ran on delegated turns using the orchestrator's wording | Skipped for delegated runs (`commit_subagent_state`); domain records (databot retrieval history) still saved |
| Web UI | Frontend wired to the `databot` graph | AG-UI serves `lead`; databot fields arrive under `active_subagent` (overlaid live while paused at a gate); UI edits patch the paused layer inside the lead's thread |
| Evals | Intent label/route cases | Lead routing cases (`evals/cases/routing.json`): decision (answer/clarify/delegate/plan), specialists in order, delegation count; specialists are stubbed |
| Removed | — | `agent/intent/`, `agent/plan/`, `agent/chain.py`, `SpecialistSession`, `intention`/`intention_description` (now `delegate_when`), `intent.toml`, `plan.toml` |

### Guardrails

- **No facts from the lead itself.** It has no data tools (only `delegate`, `write_plan`, `@memory`), and its rules forbid stating numbers or definitions no specialist returned.
- **Brief rules.** `task` must be standalone (resolve "that", relative dates, clarification answers) and must not add metrics or filters the user did not ask for.
- **Budgets.** `max_tool_calls = 12` tool batches and `max_delegations = 6` specialist runs per turn (`config/agents/lead.toml`).
- **One delegation per step.** Specialists share the tool step's checkpoint namespace, so a second `delegate` call in the same AI message is rejected with a message to call it next.
- **Halted ≠ failed.** `halted` (the user stopped a gate) is never retried; `failed` may be retried once.
- **Plan bookkeeping by code.** Status comes from `delegate`, not from the LLM remembering to mark steps; an unmatched delegation is appended as an extra finished step.
- **Pending-step nudge before the answer.** While steps are pending, the step prompt says not to answer until they are done or explicitly dropped; leftovers are marked `skipped` at turn end. (An after-the-fact retry was rejected: the first reply would already be in history and show twice.)

### Technical notes found on the way

- **LangGraph swallowed interrupts in tools.** With `wrap_tool_call`/`awrap_tool_call` set, ToolNode (langgraph 1.2) converts every `Exception` raised through the wrapper into an error ToolMessage — `GraphInterrupt` included. The retrying wrappers now re-raise it inside `BubbleUpCarrier` (a `BaseException`), and `StepActionNode` unwraps it.
- **Node type hints filter state.** A `state: ReactAgentState` annotation on `step_reason` made LangGraph pass only that schema's keys, hiding the lead's `plan` and `work_record` from its step prompt. The node is unannotated now.
- **Nested specialist state is outside the declared subgraphs.** `aget_state(config with checkpoint_ns)` looks the namespace up among declared subgraphs and fails for a graph invoked from a tool. `agent/lead/paused.py` passes the checkpointer explicitly (`CONFIG_KEY_CHECKPOINTER`) to read and patch the specialist's namespace, and resolves databot's layer subgraph for UI patches.
- **AG-UI adapter.** `ag_ui_langgraph` 0.0.44 recognises subagents inside tool calls but its `attributed` mode emits `SUBAGENT_*` events that `@ag-ui/client` 0.0.57 rejects. The server uses `inline` (default; `AGUI_SUBAGENT_VISIBILITY` overrides): databot's tool calls stream live, and the end-of-run messages snapshot keeps only the lead's messages, so databot's work stays visible through the artifact panel (`active_subagent`).
- **Web turns lacked the persona.** AG-UI sends only chat messages; the lead's turn-start node inserts the persona + specialist roster on the first web turn and a turn boundary on later ones (no-op in the CLI, which adds both on accept).

### Verified

- `tests/test_lead_agent.py`: gate interrupt through the lead and resume (the specialist's earlier node runs once), plan marking and `skipped`, budgets and unknown agents, parallel-delegate guard, work record across turns, paused-state view and patch inside a layer subgraph.
- `tests/test_agui_server.py`: the real AG-UI adapter over the lead — persona on a web turn, interrupt outcome with databot's payload, `active_subagent` overlay, resume; `/agui/actions` patching a real databot pipeline paused at its SQL gate inside the lead.
- Full suite: 556 passed.

### Live routing evals (MiniMax-M3, 13 cases)

| Run | Average | What it showed |
|-----|---------|----------------|
| 1 | crash | The model sent `write_plan` and `delegate` in one batch; both wrote `plan` in one step (`InvalidUpdateError`). Fix: `delegate` refuses to run in a batch that contains `write_plan`, and only the first `write_plan` of a batch is applied. |
| 2 | 0.538 | The stub specialist answered "completed: <task>" with no result. The lead rightly refused to invent a number, retried the same specialist four times, then routed the task to unrelated specialists (`swe` to query the warehouse). Fix: lead rule — re-delegate a non-answer at most once to the same specialist, then report what came back; never route around a bad result to a specialist outside its area. Scoring now uses the lead's first move. |
| 3 | 0.795 | Every single-specialist request went to the right specialist; both multi-step requests got a plan. One retry per case remained, because the stub's placeholder still read as a non-answer. |
| 4 | 0.821 | Stub returns a result that reads as complete. Remaining misses: the trend-chart request was planned (databot then data_analysis) instead of delegated once; the stub's fixed "42" does not answer schema-style tasks, so some cases still retry and stray; two clarifying replies were scored `answer` because the heuristic only looks for a trailing "?". |

Follow-ups from the evals: make the stub answer match the task type, count only delegations that ran in `economy`, and classify clarifying replies more robustly than a trailing "?".

### Incident: a web data query hung a 16 GB Mac

The first real web query (databot through the lead) froze the machine during databot's SQL step and needed a hard restart. The system log for that window did not survive the reset. The checkpoint DB showed the run stopped right after a successful `trino_explain`, with nothing unusual in the graph itself (one lead thread, ~10 MB of checkpoints, ~700 KB of databot state per checkpoint).

Measured with a stand-in specialist of the same shape (12 tool rounds, 700 KB state) through the real AG-UI adapter:

| Setting | Bytes streamed to the browser |
|---------|-------------------------------|
| `emit_raw_events=True` (adapter default) | ~95 MB (76 MB RAW events, 19 MB state snapshots each carrying a raw copy) |
| `emit_raw_events=False` | ~0.3 MB |

The adapter attaches each underlying LangGraph event — full prompts, full specialist state — to every AG-UI event, and the browser tab keeps all of it. A real databot run has many more steps, so the stream reached a size that exhausted memory. Nothing in the frontend reads RAW events.

Fixes:

- `agui_server.py` turns raw events off (`AGUI_EMIT_RAW_EVENTS=1` re-enables them for debugging). Regression test: a heavy nested specialist over the real adapter config streams under 2 MB and no RAW events.
- Found during the measurement: nothing set a recursion limit, so every graph used LangGraph's default of 25 steps — about eight ReAct rounds — and a nested specialist inherited the lead's. `GRAPH_RECURSION_LIMIT = 200` (`agent/session.py`) now applies to CLI runs, nested specialists and AG-UI runs; tool and delegation budgets remain the real bounds. Regression test: a 15-round nested specialist completes.

Open questions: whether the old direct-databot web path had the same exposure (raw events were on there too, with the same databot state) is not measured.

### Incident: "what is gmv of wish in last month" escalated into bypassing the SQL gate

Trace of the thread (checkpoint DB):

1. Databot's fetch step found **no table cards** (the Hive metastore refused connections and lookups failed), but the cards gate still asked for approval of an empty list; the SQL step drafted **no SQL**, and the SQL gate still asked. The user approved both, and `execute_sql` failed with `no approved SQL in state`. Same again on the lead's allowed retry.
2. The lead then planned a `diagnostic` step to debug TahoePilot itself. Diagnostic (which has unguarded `trino_run_query` for troubleshooting) reported that direct queries work, so the lead told databot to use "the direct Trino execution path" instead of the approval layer.
3. Databot's SQL step followed that brief: it looked for `trino_run_query`, then used `trino_explain` with `ANALYZE ...` / `EXPLAIN ANALYZE ...` — which **executes** the query — and a cast-error trick to read data, all before any human approval.

Fixes:

| Problem | Fix |
|---------|-----|
| `trino_explain` could execute queries: `ANALYZE SELECT ...` became `EXPLAIN ANALYZE SELECT ...`, which the read-only guard allowed | `validate_plan_only_sql`: the explain tool accepts only a SELECT/WITH query and always sends plain `EXPLAIN`; any EXPLAIN/ANALYZE/SHOW prefix is refused |
| Gates asked for approval with nothing to review | Cards gate with no cards / SQL gate with no draft ends the turn with a "nothing to review" reason, without a prompt and without a (fake) audit entry; the cards layer now checks a stop before a stale deny-comments entry (that ordering bug looped until the recursion limit) |
| A nothing-to-review stop looked like a human halt | Databot reports `halted` only when the last gate decision is a reviewer's `deny-halt`; otherwise `failed`, with the reason in `artifacts.halt_reason` |
| The lead escalated an infrastructure failure | Lead rules: describe what to find out, never tools or bypassing gates; warehouse numbers only from databot; on a TahoePilot/service error, report the error to the user and stop unless asked to investigate |
| No eval for this | Routing cases can script a stub's result (`stub_results`); new case `specialist_infra_error_is_reported_not_debugged` expects databot only, at most 2 delegations |

Not fixed here: databot's SQL step sees the fetch step's tool calls in its history and tries tools it does not have (provider shows them as "Compat…" names); diagnostic's direct `trino_run_query` remains a gate-free path to data that only the lead's rules keep it from being used for data questions.

**Correction (root cause of the empty cards).** The first write-up blamed the Hive metastore. The fetch step's own messages show otherwise: all 10 `fetch_related_models` calls failed with `[Errno 61] Connection refused` because the model index (Qdrant, run by Docker) was down after a reboot. DataHub answered normally. Hive only appeared in the SQL step, where `trino_desc_table` mangled a schema-qualified name and the model fell back to `hive_desc_table`, which needs a direct metastore connection. The design intent — Trino as the only warehouse path, reading the metastore server-side — was right; the tools did not enforce it.

| Problem | Fix |
|---------|-----|
| Qdrant's client wraps the refused connection in `ResponseHandlingException`, so it was classed `unknown` with the hint "adjust the tool arguments": the model rephrased 10 times against a down service | `resolve_exception` follows the cause chain when the outer type is unmapped (→ `connection`, auto-retried once); the connection hint now says other arguments fail the same way and to report the service as down |
| Fetch step kept looking up after an outage | The fetch stage also completes on a model-index connection failure (`model_lookup_outage`); the cards gate's stop reason names the outage and how to start the index. Test: 20 lookups before, 2 after |
| `trino_desc_table("core_data.fct_x")` became `DESCRIBE hive.<default>.core_data.fct_x` | Accepts `table`, `schema.table` or `catalog.schema.table`; name parts win over the arguments |
| Databot's SQL step offered `hive_desc_table` | Removed from databot's `sql` scope; Trino is the only describe path there |

Open design question: when the model index is down but DataHub works, should DataHub dataset/glossary results become cards? Today cards come only from the index.

### Business context: "Wish" is the company, not a brand

With the index back, "what's wish's gmv last month" still ran several semantic searches: the lead's brief asked databot to "identify how the 'Wish' brand/tenant entity is represented", and databot searched for brand and tenant dimensions (`dim_all_products.brand`, …). No prompt said that Wish is the company and the warehouse is Wish's own data.

Fix: a shared `business_context` section ("Business context") in `tahoe.toml` (and databot's own layout), so every agent reads it: TahoePilot works for the Tahoe team at Wish; in a data question "Wish" means the whole marketplace (total GMV, no brand/merchant/store/tenant filter); a name is a merchant or brand only when the user says so; "wish" in table names usually describes the platform. Test: every registered agent's prompt contains it. Live check (MiniMax-M3, two runs): the lead's brief now reads "Wish's total marketplace GMV … no brand, merchant, store, or tenant filters".

### Live web debugging: "tell me wish's gmv in last month"

Driven end to end in the web UI (built-in browser), reading the checkpoint DB and backend log at each step. What it found, in order:

| Found | Evidence | Fix |
|-------|----------|-----|
| Stale table card | The `daily_rev_tahoe` card ("Primary") lists `gmv`, `net_gmv`, `order_approved_day`…; the physical `analytics.daily_rev_tahoe` has none of them (`bi.order_level` has `gmv`, `gross_gmv`, `net_gmv`, `order_approved_dt`) | Not fixed in code: the RAG index describes a newer dbt model than the warehouse table. Re-index, or flag card/table mismatches at fetch time (open) |
| Reviewer's card choice invisible to SQL drafting | After deselecting `daily_rev_tahoe` at the gate (`review_cards = ['order_level']`), the SQL step still described and probed it: `approved_cards` was never rendered into its prompt, and the fetch history's `commit_cards` still listed both | The SQL stage's opening message now lists the approved cards (tables, selected metrics/dimensions, notes, description), names removed cards as "do not use", says card columns must be confirmed and `trino_explain` returns no values, and gives today's date (America/Los_Angeles) |
| SQL step called fetch-only tools | `datahub_get_dataset_queries`, `datahub_list_schema_fields`, glossary lookups — "not a valid tool" | The SQL stage's view drops tool calls/results for tools it does not have (its own history kept for redrafts); state keeps the full history |
| Correct result, "truncated" summary, full re-run | The query returned all 37 rows (`truncated: False`); the summary model saw a fixed 5-row preview — daily rows sorted before the monthly totals — and wrote "only Oct 1–5 visible"; the lead re-delegated the whole retrieval | Preview keeps rows up to 200 / ~12k chars and always states rows shown of total |
| Lead read the specialist's answer as a file preview | The 2,231-token `delegate` result exceeded the 2,000-token offload threshold | `lead.toml` `[compression] never_offload_tools = ["delegate"]` |
| Unreachable services cost minutes per call, repeatedly | DataHub GMS stopped answering (`connection failed: timed out`, classed `timeout` → "narrow the query" → rephrased retries, ~90 s each); Trino later unreachable, 181 s per call (driver retries 3×, then the wrapper once) | DataHub "connection failed…" → `connection`; per-turn breaker: after a `connection` failure a tool returns that failure immediately for the rest of the turn; Trino driver `max_attempts = 1`, `request_timeout_seconds = 30` (181 s → 60 s) |
| UI | The gate panel's "2 model(s)" header does not refresh after a card is deselected (state is correct); CopilotKit's floating inspector button covers "+ New chat" | Open |

With the fixes, the SQL step drafted against `bi.order_level` only, for October 2026, without fetch-tool detours. The run could not finish: DataHub and then Trino (`*.tahoe.wish.site`) became unreachable from this machine during the session.

### Live re-run (2026-11-17): first complete answer

Services reachable again; three more runs of "tell me wish's gmv in last month" in the web UI found three more problems before the fourth produced the answer.

| Found | Evidence | Fix |
|-------|----------|-----|
| A correct answer was thrown away | Replaying the summary call offline: the model wrote "GMV for October 2026 was 767,083.27 across 46,656 orders…" with its SQL in a code block; `is_internal_assistant_narration` flags any text over 200 chars containing `date_trunc`/`interval` (a rule meant for mid-loop reasoning), so the row-count fallback ("34 row(s) are in the Results tab") replaced it and the lead re-delegated | `_looks_like_user_summary` judges the prose with fenced code removed |
| The lead had no values to fall back on | Databot artifacts carried the SQL, columns and row count, never a value | `artifacts.execution.leading_rows` (20 rows / 4k chars); the fallback summary also lists leading rows |
| Totals cut from the summary's view | A 79-row result sorted Sep days, Sep total, Oct days, Oct total…; the 12k-char preview stopped at Oct 17, so the summary refused to quote a partial month | Preview budget covers a whole executed result (≤ 100 rows: 200 rows / 60k chars); the SQL instruction asks for answer rows (totals) first and small breakdowns |
| Frontend crash | `selections.filter is not a function` in `CommitCardsToolRender`: `commit_cards` arguments arrived as a string (streaming) or `{item: [...]}` | `asList()` in `toolRenderUtils.ts` accepts arrays, JSON strings and `{item(s): [...]}` |

Result (fourth run): cards gate (stale `daily_rev_tahoe` unticked) → SQL gate with monthly totals first → query → databot summary with the number in about a minute → the lead answered without re-delegating: **October 2026 GMV 767,175.04** by payment-received day (`bi.order_level.gmv`), 767,083.27 by order-approved day — the same order-approved figure the summary model produced the day before from a different query.

Still open: the stale `daily_rev_tahoe` card (re-index); the lead's own reasoning text still shows in its final chat message; the gate header does not refresh after a card is unticked; CopilotKit's inspector button covers "+ New chat"; the SQL step still "checks" value formats with plan-only `trino_explain` (a small read-only sample tool would end that).

### Not done yet

- Routing evals not re-run since these prompt changes.
- The web UI does not render the lead's `plan` yet; the state carries it.
- `docs_site/` reader pages still describe the intent router.
- The frontend production build fails on 5 TypeScript errors in files this change did not touch (CopilotKit slot typings, `useAgentRefresh`); they fail the same way before this change.

<!-- Append the next optimization section above this line -->







## Foldable chat rows (2026-11-17)

**User request:** tool messages, reasoning, thinking and the response all render
inline; make the secondary ones (thinking, tool messages) foldable.

**Design** (frontend only):

- **Thinking** — `<think>` blocks inside assistant text used to be stripped and
  dropped. They now render as a collapsed "Thinking" row (`FoldSection`), open
  only while the block is still streaming. AG-UI `reasoning` messages use
  CopilotKit's built-in reasoning row (open while streaming, "Thought for Ns"
  and folded after) instead of being hidden.
- **Reasoning / narration** — text the narration heuristic used to discard
  (internal monologue, long prose next to tool calls) now goes into a collapsed
  "Reasoning" row, so nothing is lost but it does not compete with the answer.
- **Tool cards** — `ToolCallCard` headers are a toggle. Cards are open while
  the tool runs and fold when it completes; `gate`, `answer` and `warning`
  cards stay open because the user must read or act on them. A manual toggle
  wins over the automatic open/fold. The default card for other tools
  (`delegate`, `write_plan`, memory) was already collapsible in CopilotKit.
- **Response** — the user-facing reply is unchanged and always visible.

## Routing: definitions go to knowledge, not databot (2026-11-17)

**Incident:** "What does GMV mean in our glossary?" was delegated to databot,
which ran its cards pipeline and stopped at the cards gate asking the user to
approve tables — for a question that needs no data.

**Cause:** the roster the lead reads overlapped. Databot's `delegate_when`
claimed "metric/glossary definitions and schemas", while knowledge's omitted
glossaries even though its own prompt prefers DataHub glossary lookups.

**Fix:**

- `databot.delegate_when`: finding tables and schemas for a data need, or a
  concrete data question with SQL; explicitly "not for what a metric or term
  means".
- `knowledge.delegate_when`: now starts with "what a metric, KPI or business
  term means (DataHub glossary definitions)".
- `lead.toml` rule: "what does X mean / how is X defined" → `knowledge`; send
  it to databot only when the user also wants a number (the existing
  `composite_gmv_definition_then_query` case still plans knowledge → databot).
- New routing eval case `knowledge_glossary_definition`.

Live re-run: the lead delegated to knowledge, which answered from the DataHub
glossary (`gmv` = sum of `gmv_variation` on `core_data.fct_transaction_variations`,
LTD items excluded) without any gate.

## Two front agents and a ReAct data specialist (2026-11-17)

**User direction.** Asked whether databot should become "a fully react agent",
the user decided:

- add a **new ReAct agent as the lead's data specialist**, and keep databot;
- take databot **off the specialist roster** and treat it as a **front agent at
  the same level as the lead**;
- give the two front agents **different web URIs**;
- **design a new UI for the lead**.

**Why a new specialist rather than rewriting databot.** Most databot bugs we hit
were seams between its stages: approved cards invisible to the SQL step, a
foreign tool trail confusing it, empty gates turning into "no approved SQL", a
stale deny looping the cards layer, a summary step fed through preview budgets.
One ReAct loop with one message history removes those handoffs, and lets the
same agent skip discovery for a definition, repair a failed query, or answer a
follow-up without re-running a pipeline. The staged pipeline stays available on
its own page for anyone who wants the card review.

**Design.**

- **`warehouse` specialist** (`agent/specialists/warehouse/`,
  `config/agents/warehouse.toml`). Tools: `fetch_related_models`, Trino
  describe/list/explain, a few DataHub tools, DataHub MCP, plus two gate tools.
  - **The review is enforced in tools, not the prompt.**
    `request_sql_approval(sql, explanation, tables)` interrupts; on approval it
    stores a fingerprint of the exact SQL (whitespace-insensitive) in
    `approved_sql`. `run_sql(sql)` refuses anything whose fingerprint is not
    there, so skipping the review or editing SQL after it cannot run anything.
    `trino_run_query` is never bound. The reviewer may edit the SQL; the edited
    version is what gets approved.
  - The review must be the only call in its batch (on resume the whole tool
    batch re-runs), and only a single SELECT/WITH is accepted
    (`validate_select_sql`).
  - `[run_context.gates] sql_enabled = false` approves automatically but keeps
    the order (review tool, then run).
  - Result: answer text (think blocks stripped), artifacts `tables`, `sql`,
    `execution.leading_rows`; `halted` only when the reviewer stopped it;
    `failed` when the last query errored.
- **Front agents.** `front = true` in an agent file marks it; the lead's roster
  (`delegatable_agents`) skips front agents. Lead and databot are front agents.
  Lead rules now name `warehouse` for data and `knowledge` for definitions.
- **Server.** `agui_server.py` serves each front agent at `/agui/<name>`
  (`/agui/lead`, `/agui/databot`, plus `/agui/databot/actions`) over one shared
  SQLite checkpointer. `LeadGraphView` overlays a paused specialist as
  `active_subagent`; the new `DatabotGraphView` overlays databot's paused gate
  layer, because the root checkpoint still holds pre-layer values and the
  artifact panel said "idle, no models" while the gate listed them.
- **Web.** `/` chooses an agent; `/databot` is the existing databot UI talking
  to agent `databot`; `/lead` is new:
  - chat on the left (thinking, reasoning and tool cards fold; delegation,
    plan, SQL-review and query cards);
  - warehouse's SQL review renders **in the chat** (`useInterrupt`): editable
    SQL, explanation, tables, Approve / Request changes / Stop;
  - a workspace on the right: **Plan** (steps and status), **Specialist** (the
    running or paused specialist; for warehouse: Results table/chart, SQL with
    review status, Tables considered), **Work record** (every delegation,
    newest first, expandable with summary and SQL);
  - a teal accent and its own logo so the two pages are not confused.

**Live run** ("what was wish's gmv last month?" on `/lead`): the lead delegated
once to warehouse; the review card appeared with the workspace showing "Waiting
for you"; approving resumed the run, `run_sql` returned the month's totals and
the lead answered **October 2026 GMV $785,378.49** (gross, finance spine
`bi.daily_finance_metrics`), with net GMV, refunds and the glossary
`gmv_variation` cross-check ($768,779.81). Problems found and fixed on the way:

- **Offload loop.** A large schema result was offloaded; reading it back with
  `read_offloaded_file` offloaded *that* result again, so the agent got a new
  path every time and never saw the content. Reader results are now never
  offloaded (`ALWAYS_KEEP_TOOL_RESULTS`).
- **Over-exploration.** About 25 discovery calls before the first review; the
  workflow now says three to six lookups, then draft and put open questions in
  the explanation for the reviewer.
- **Think block as the summary.** Warehouse's final message was mostly a
  `<think>` block, which filled the summary budget and cut the answer off; the
  lead still answered from `leading_rows`. `BaseAgent.result_from_state` now
  strips think blocks, and warehouse falls back to "answer rows are in the
  artifacts" when only reasoning came back but the query ran.
- **Answer folded as "Reasoning".** The frontend narration filter flagged the
  lead's answer because the SQL it quoted contains `date_trunc`; it now judges
  prose only (fenced code removed), the same fix as the backend filter.
- **Stale "Waiting for you".** After approving, the workspace kept the paused
  badge until the next snapshot; `paused` is ignored while the run is going.
- **Provider overload.** MiniMax returned 529 "service cluster under heavy
  load" twice; the LLM retry was two tries 0.5 s apart. It is now four tries
  with 2/4/6 s backoff and treats 529/overloaded as transient.
- **One-row results drawn as a line chart.** A single row now defaults to the
  table view.

**Routing evals** after the switch (15 cases, MiniMax-M3): average **0.889**
(0.800 before). Data cases route to `warehouse`, the glossary case to
`knowledge`. Misses: `analysis_trend_chart` went elsewhere than
`data_analysis`, `clarify_unclear_fix` was not scored as a clarification, and
two plan cases used one delegation more than the budget.

**Open.** Warehouse still explores more than needed on MiniMax, and the finance-spine vs
glossary GMV question (which is canonical) is for the team to settle; the
business-context section could then name it.

**Follow-up: no DataHub in warehouse (2026-11-17).** User direction: don't let
the data specialist behind the lead search DataHub or compare glossary
definitions. In the live run it spent much of its ~25 lookups on glossary
terms and schema fields and then weighed finance-spine GMV against the
glossary `gmv_variation`. Now: no `[accepted_mcp]`, no `datahub_*` tools, and
`WarehouseAgent.is_datahub_tool` drops any that a config change adds (native
`datahub_*` and the DataHub MCP `search` / `get_entities` / `get_lineage` /
`list_schema_fields`). Its workflow says to use the definition in the task or
context, else the metric as the chosen dbt model defines it (stated in the
review explanation), and never to search for or compare glossary definitions.
Definitions remain the `knowledge` specialist's job; the lead passes them in
`context` when a data task needs one.

**Follow-up: Tables tab listed every search hit (2026-11-17).** The user saw 27
tables in the lead workspace's Tables tab, most unrelated to the SQL. The view
listed `staging_cards`, i.e. every `fetch_related_models` hit (about five per
search). `WarehouseAgent.ui_view` now returns `tables` = the tables the SQL
reads (`FROM`/`JOIN` targets via `sql_table_names`, CTE names and
`extract(... FROM col)` excluded) plus any the review lists, each with its dbt
description, and `candidates` = the other hits by name. The tab counts only
used tables; candidates fold under "Also found by search, not used (N)". Live
re-run: Tables (1) `bi.order_level`, 14 candidates folded; with DataHub removed
warehouse reached its first review after ~8 tool calls (was ~25).

**Follow-up: DataHub limited to table docs and lineage (2026-11-17).** User
direction: warehouse may use DataHub, but only to search lineage and table
documentation. Allowed tools: `datahub_get_lineage`,
`datahub_get_lineage_paths_between` and a new `datahub_get_table_docs`
(`WAREHOUSE_DATAHUB_TOOLS`); everything else, glossary/catalog search, raw
GraphQL and all DataHub MCP tools, is dropped by `is_datahub_tool`. No existing
tool fit "table documentation": `datahub_list_datasets` is a catalog search that
also returns glossary terms, tags and lineage. The new tool returns one
table's documentation only. Measured live, `bi.order_level` has a 35k-char
Markdown description and 24k chars of column notes (67k in one result, which
would be offloaded and read back), so it returns the description's first
2,000 chars plus section headings and column names (~7k), with `section=` for
one section and `columns=` for up to 12 column notes (short keywords such as
`dt` match names only). The workflow tells warehouse to read docs only when a
candidate's purpose, grain or columns are unclear, and lineage only to see
where data comes from or how two tables relate.

**Follow-up: Airflow MCP was not usable (2026-11-17).** Asked whether the
Airflow MCP (the diagnostic specialist's) was ready, two problems turned up:

- `mcp.json` ran `uv run --directory /Users/cdpac/sbox/airflow-mcp-server`, a
  path from another machine; both servers closed on start and loaded 0 tools.
  At the user's request `mcp.json` (and `mcp_tmp.json`) now name the local
  checkout directly: `/Users/jixie/wbox/airflow-mcp-server` (the newer
  ContextLogic clone; `~/sbox` holds an older fork).
- Every MCP tool was unusable even when it loaded: `get_tools_for_server`
  loaded tools inside `async with client.session(...)`, so the session closed
  before any call (`ClosedResourceError`). It now uses
  `MultiServerMCPClient.get_tools(server_name=...)`, whose tools open a
  session per call; the old test that asserted the session pattern was
  rewritten to assert the fix.

Checked live: `airflow_tahoe` and `airflow_legacy` each load 41 read-only
tools; `get_health` reports healthy and `get_dags` returns DAGs on both.
`mcp.json` has no `datahub` server, so `[accepted_mcp] datahub` entries load
nothing (agents fall back to the native DataHub tools).

## Metric catalog before semantic search (2026-11-18)

### Why (design discussion)

`fetch_related_models` finds dbt models by vector search over the Qdrant index.
It covers every indexed hive model and also answers column, dimension and
entity questions. Ranking follows embedding similarity, though, so a metric
question ("GMV last month") can surface a table that mentions GMV but computes
a different variant, or rank the right model below a look-alike.

The repo now has a curated metric catalog (`tools/data/lib/`): 75 metric roots
(`final_root.csv`), 455 members, the precise variants of each root such as
with/without LTD or distinct vs. row count (`root_member.csv`), and a mapping
from 39 dbt models' metrics to `(root_id, member_id)` with a `related_ratio`
(`root_member_assign.json`). The model files are copied into
`semantic_models/<db>/` from data-governance.

The user's position: the catalog lookup should perform better but has lower
coverage, so use it first and fall back to semantic search when it cannot
determine the metric. The options weighed were:

- **Replace `fetch_related_models` outright.** Rejected: the catalog covers 39
  models against the full index, has nothing for column or entity questions,
  and `commit_cards`, the human card gate, the frontend and tests are built
  around the staged card shape.
- **Catalog first, semantic search as fallback (chosen).** Both tools stage
  the same `TableCard` shape into `staging_cards`, so everything after
  staging (`commit_cards`, the gate, warehouse's candidate list) is unchanged.

Two hints the user asked to put in the prompts:

1. The LLM resolves the most relevant `root_id` and `member_id` from the CSV
   files itself, by grep-like search, rather than the tool guessing them.
2. `related_ratio` is a preference, not the decision. The LLM weighs every
   candidate model on description, grain, dimensions, time column and the
   matched metric definition, and may pick a lower-ratio model that fits better.

### What changed

- `tools/data/metrics.py`: typed loaders (`Root`, `Member`,
  `MetricAssignment`, `Model`), cached on first use, and two tools.
  - `search_metric_catalog(pattern, scope, root_id, limit)` is the "grep" over
    the CSVs: a case-insensitive regex (literal fallback) over ids, Chinese
    names, definitions and aliases. `scope="roots"` returns roots with `not_a`
    (look-alikes to rule out); `scope="members"` with `root_id` lists that
    root's members, the default first. The tool description lists all root ids.
    A dedicated tool instead of `bash`/`grep` because databot's fetch scope
    and warehouse have no shell, and they should not get one for this.
  - `find_models_metrics(root_id, member_id, limit)` stages one card per model
    assigned to the pair, with `related_ratio` and the matched metric(s)
    (definition, agg, confidence, evidence). The compact result shows each
    candidate's description, usage, time column, dimensions and metrics so the
    LLM can compare them. An unknown pair, the `unassigned` root or an empty
    result returns a message pointing to `search_metric_catalog` or
    `fetch_related_models`; `alternative_tool` registers the fallback too.
- `rag/dbt/ingest.py`: `build_model_payload` extracted from the Qdrant ingest,
  so catalog cards and indexed cards are built by the same code.
- Prompts: databot's fetch-stage instruction, next-step and budget prompts, and
  warehouse's workflow step 1 describe the catalog-first order, the fallback
  conditions and the `related_ratio` hint.
- Tool scopes: databot (default, fetch, rag) and warehouse (default) get both
  tools. Tool names are added to the narration filters in `graph/messages.py`
  and `databotChatUtils.ts`.

### Guardrails

- Fallback to `fetch_related_models` when no root or member fits, nothing is
  staged, or the question is about columns or entities.
- `unassigned` assignments in the JSON are never served.
- Both tool schemas use plain strings and ints (no `Literal`/`Union`), like
  `fetch_related_models`, for strict OpenAI-compatible providers.

### Verified

`tests/test_metric_catalog.py` (12 tests): catalog files agree with each other,
every assigned model has its yml, lookups are sorted and do not mutate the
index, regex and Chinese search, card shape, staging merge and fallback
messages. Full suite: 624 passed. Not yet checked in a live chat run.

## Model selection eval: semantic search vs. metric catalog (2026-11-18)

### Why (design discussion)

After adding the metric catalog in front of `fetch_related_models`, the user
wanted to measure the difference: a dedicated agent that only selects the
model (no SQL, no query) for a question, run with each retrieval method.

**Could warehouse do it?** Asked directly; the answer was no, for three reasons:

- Its job and prompt end in SQL: discovery, `trino_desc_table`,
  `request_sql_approval` (a human interrupt), `run_sql`. A "just pick the model"
  instruction fights the workflow, and the review gate would pause eval runs.
- It has both retrieval tools at once, so a run cannot isolate one method;
  every arm needs its own tool set and its own workflow prompt.
- Its result is free text plus SQL artifacts; the eval needs a structured choice
  to score, and the staged candidates to tell a retrieval miss from a choice miss.

Building it as a warehouse mode would mean a mode flag across its prompt, tools
and gate. A small agent on `BaseReactAgent` is less code and keeps warehouse
unchanged.

### What changed

- `model_selection` agent (`agent/specialists/model_selection`,
  `config/agents/model_selection.toml`, `ModelSelectionAgentConfig`). `front =
  true`, so the lead never delegates to it. `run_context.retrieval` picks the
  arm: `rag` (`fetch_related_models`), `catalog` (`search_metric_catalog` +
  `find_models_metrics`) or `hybrid` (catalog first, search as fallback). The
  agent keeps only that arm's tools and the prompt renders only its
  `workflow_<arm>` section; the choosing rules (grain, dimensions, metric
  definition; ratio/score are preferences) and the JSON output are shared.
  Profile refinement is off so eval runs write no user profiles.
- `evals/selection_case.py` and `python -m evals -a model_selection [--arms ...]
  [--out file.json]`: each case runs per arm and per LLM (one agent per
  pair), scored on selection (chosen model in `expected_models`), recall (an
  expected model was staged at all) and economy (tool calls vs. budget). The
  report adds a case x arm matrix and a per-arm table with mean tool calls,
  candidates and seconds.
- Seed cases `evals/cases/model_selection.json`: six metric questions, one
  entity question and one metric outside the catalog (`ads.country_spend`).
  Gold models are a first pass from the catalog and model descriptions and
  need the user's review.

### Found on the way

25 of the 39 catalog models (everything under `wish/` and `wishpost/`) are not
in the Qdrant collection `aug_dbt_models`; `core_data` models and other hive
schemas are. Until the index is rebuilt, `rag` cannot find those gold models,
which shows up as recall 0, not as a choice error.

### Live smoke run (MiniMax-M3, 1 case)

`dau_yesterday_without_bots`, all three arms:

| Arm | Chosen | Selection | Recall | Tool calls | Seconds |
|-----|--------|-----------|--------|------------|---------|
| rag | `fct_dau_w_bots` (look-alike that keeps bots) | 0 | 1 | 2 | 59.5 |
| catalog | `fct_dau` | 1 | 1 | 5 | 32.8 |
| hybrid | `fct_dau` | 1 | 1 | 3 | 16.4 |

Vector search staged the right model but ranked the bot-inclusive table first
and the LLM took it; the catalog's member definitions steered to `fct_dau`.
One case only: the full 8-case run is still to do.

### Full run (2026-11-18, MiniMax-M3, 8 cases x 3 arms)

The 39 catalog models were ingested into a new Qdrant collection,
`metric_catalog_models` (5,234 points; job `rag-jobs/metric_catalog_models.json`),
and `rag` was pointed at it with `--rag-collection`, so all three arms search
the same 39 models. Results: `evals/results/model_selection_2026-11-18.json`.

| Arm | Selection | Recall | Mean tool calls | Mean candidates | Mean seconds |
|-----|-----------|--------|-----------------|-----------------|--------------|
| rag | 0.75 | 0.88 | 3.6 | 9.4 | 77.9 |
| catalog | 0.88 | 0.88 | 4.0 | 3.1 | 17.4 |
| hybrid | 0.88 | 0.88 | 4.0 | 5.8 | 26.9 |

- The only choice difference is the DAU case: `rag` again picked
  `fct_dau_w_bots`, ranked above `fct_dau` by search; both catalog arms
  picked `fct_dau`. On the other six covered cases all arms chose an accepted model.
- The catalog is about 4x faster and stages a third of the candidates. `rag`
  needed 8 searches for the refund case.
- `facebook_ad_spend_by_country` scores 0 everywhere by construction:
  `country_spend` is not in the 39-model corpus. It exposed a real problem
  though: catalog and hybrid ran out of tool budget (9-10 calls) and ended
  without the JSON answer instead of returning `"model": null`.
- Seven covered cases is too few to call 0.88 vs 0.75 significant; more cases
  (especially look-alike tables) and more LLMs are needed.

### Follow-up: warehouse uses the metric catalog only (2026-11-18)

User direction after the eval: warehouse finds models with
`search_metric_catalog` + `find_models_metrics` and no longer has
`fetch_related_models` (RAG). Databot keeps catalog-first with the RAG fallback.

- `config/agents/warehouse.toml`: `fetch_related_models` removed from `[tools]`;
  workflow step 1 is the catalog flow. When the catalog has no fitting root or
  member, or stages no model, warehouse stops and says no catalog model covers
  the task (listing what it checked) instead of browsing catalogs or guessing.
  This also gives it an explicit exit for the "nothing fits" case where the
  eval agents ran out of budget without answering.
- Consequence: warehouse can now only answer questions whose metric maps to
  one of the 39 catalog models (`semantic_models`); column or entity
  questions and metrics outside the catalog get a "not covered" answer.

## Fewer `read_offloaded_file` round trips (2026-11-18)

### Why (design discussion)

`read_offloaded_file` was called often. Layer-1 offload runs on every
compression pass regardless of context fill, and the threshold was 2,000
tokens (1.5% of the 128k window). The offload store showed most offloaded
results sat at 2–4k tokens: `trino_run_query`, `search_metric_catalog`,
`fetch_related_models`, `trino_desc_table`, `bash`. The 10-line / 2,000-char
preview was too short to work from, so the agent read the file back. Because
`read_offloaded_file` results are never offloaded, the full text landed in
context anyway, plus an extra LLM round trip and the preview tokens. The
largest file group was `prior_turn_tools_archive` (57 files): follow-ups that
needed an earlier turn's query output had to read the archive.

### What changed

- `tool_result_offload_threshold` 2000 → 8000 (`base.toml`, `CompressionConfig`).
  Results that are actually large (`get_dags`, `datahub_list_datasets`, big
  `trino_explain`) are still offloaded.
- `preview_lines` 10 → 30; the preview character cap (`_PREVIEW_MAX_CHARS`)
  2,000 → 6,000, otherwise more lines would still be cut at 2,000 chars.
- `register_tool(offload=False)` marks a tool whose result stays in context at
  any size (`tools.registry.never_offload_tool_names()`, merged with
  `[compression] never_offload_tools` in layer 1). Applied to
  `trino_desc_table`, `hive_desc_table`, `search_metric_catalog`,
  `fetch_related_models`, `read_offloaded_file`.
- `warehouse.toml` and `databot.toml`: `[compression] prior_turns_qa_only = false`,
  so earlier turns' tool results stay available for follow-ups. Layer 3
  summarization still bounds the context when fill passes `fill_trigger`.

### Open

- A fill-aware layer 1 (skip offloading while fill is low) would remove most
  remaining round trips; not done.



### 69-case evaluation (2026-11-18)

The 8-case result was too thin to act on, so the evaluation was redone with 69
cases (41 metric, 14 look-alike traps, 7 entity, 7 out-of-corpus) on the same
39-model corpus for every arm. Motivation, method, results and threats to
validity are in [`evals/MODEL_SELECTION_EVAL.md`](../evals/MODEL_SELECTION_EVAL.md).
Changes made on the way: `staging_cards` merge reducer (parallel retrieval calls
crashed LangGraph), crash-tolerant runner with `.partial.jsonl` output, JSON
answer forced at tool-budget end, `<think>`-aware answer parsing, abstain cases
(`expected_models: []`), and `python -m evals.selection_report [--rescore]`.

Outcome (all arms, 69 cases): `catalog` 69/69, `hybrid` 69/69, `rag` 67/69
(two choice misses: `fct_dau_w_bots` for "DAU excluding bots", and `null` for
merchant ticket response time). 2–0 is not significant, so the decision does
not rest on accuracy but on cost: the catalog shows the LLM 2.1 candidates
against 9.6, stays within the 4-call budget on 60 of 69 cases against 49, and
needs no embedding calls. That supports catalog-first databot and catalog-only
warehouse. `hybrid` fell back to `fetch_related_models` in 33 of 69 runs
without changing a single answer, so in production the fallback should stay a
last resort (no fitting root, or nothing staged), not a second opinion.
Out-of-corpus questions cost every arm about 8 tool calls before the `null`
answer: a cap on catalog retries is a candidate change for warehouse. Reviewing
every miss also found two wrong gold labels, both of which had penalised `rag`.

## One config directory for deployment (2026-11-19)

### Why (design discussion)

The image is going to k8s with its working directory at `/tahoepilot`. The
user wants configuration handled the way the Flink deployment does it: one
ConfigMap whose keys are the config files, mounted as a volume at
`/tahoepilot/config`. Settings were scattered: loaders read files next to
their own code (`models/models.toml`, `tools/mcp/mcp.json`,
`tools/data/lib/*`), many non-secret values had env overrides
(`TAHOEPILOT_LOCAL_DIR`, `QDRANT_URL`, `AGUI_PORT`, `DATAHUB_GMS_URL`, ...), and
the CLI took `--checkpoint-db` / `--profile-dir`. The user's rule: every module
reads configuration from that directory; the directory itself is set by an env
var (from `.env`), default `/tahoepilot/config`; no module accepts its own
directory or path override.

Options weighed:

- *Env var per path* (`SEMANTIC_MODEL_PATH`, `AGENT_CONFIG_PATH`, ...): built
  first, then dropped; it adds more scattered knobs instead of one mount.
- *Keep the `config` Python package and copy code elsewhere in the image*:
  rejected, dev and image layouts would differ. `config/` was both a package and
  the data folder, so a mount there would hide the loaders.
- *Rename the package* (chosen): loaders moved to `settings/`; `config/` holds
  data only.

### Decision

- `settings/paths.py` owns the location: `config_dir()` is
  `$TAHOEPILOT_CONFIG_DIR` (relative → project root), default
  `/tahoepilot/config`. It loads `<root>/.env` on import, so every entry point
  sees the variable and secrets first. A checkout sets
  `TAHOEPILOT_CONFIG_DIR=config` in `.env`; tests pin it in `tests/conftest.py`.
- Every config file lives in `config/`: `agents/`, `tools.toml`, `runtime.toml`, `semantic.toml`,
  `models.toml`, `rag.toml`, `server.toml` (new), `tool_groups.toml`,
  `mcp.json`, `metrics/` (metric catalog CSV/JSON, ~650 KB).
- Non-secret env overrides and CLI path flags are gone: `[paths]` and `[user]`
  in `runtime.toml`; metric catalog paths in `semantic.toml`; Qdrant URL, embedding settings, weight cache
  dir, HF endpoint and Tika endpoint in `rag.toml`; AG-UI host/port/path/stream
  options and the Next.js host/port/backend URL in `server.toml`; DataHub URL,
  kubeconfig path, S3 region/endpoint in `tools.toml`.
- Secrets stay in the environment (`.env` locally, a k8s Secret in a cluster),
  named by `*_env` keys or `${VAR}` in `mcp.json`.
- The semantic models (`<db>/<model>.{yml,sql}`, 1.2 MB) are data, not config:
  `semantic_models/` at the project root, where the user mounts a git-sync
  volume; `models_dir` in `semantic.toml` points there.

### Guardrails

- A ConfigMap mount replaces the whole directory: it must carry every file,
  including `agents/base.toml`, `tahoe.toml`, `stage.toml` (other agents
  `extends` them). Subdirectories need `items[].path` (`agents/lead.toml`).
- ConfigMaps cap at 1 MiB; `config/` is ~740 KB, mostly
  `metrics/root_member_assign.json`.
- `test_copied_config_dir_is_self_contained` loads agent configs from a copy of
  `config/` alone.
- Left as inputs, not config: `python -m rag` job arguments (`--path`,
  `--tasks`, `--checkpoint`) and `python -m evals --cases-dir/--out`.

### Naming follow-up (2026-11-19)

`local.toml` / `LocalConfig` / `LocalPaths` dated from "machine-local data under
`.local/`" and no longer fit: the file had gained metric catalog paths and the
default user id, and `LocalPaths` read like a config class although it is the
resolved output. Renamed to `runtime.toml`, `settings/runtime_config.py`,
`RuntimeConfig` (file schema) and `RuntimePaths` (resolved paths), with
`get_runtime_paths()` / `ensure_runtime_dirs()`. The metric catalog paths moved
to their own `semantic.toml` (`settings/semantic_config.py`: `SemanticConfig` →
`SemanticPaths`), since they belong to `tools/data/metrics.py`, not runtime
state. Convention: `*Config` mirrors a file as written; `*Paths` is what
callers use.

### Secrets file (2026-11-19)

`.env` mixed the config-location variable with API keys. Secrets now live in
their own file: `TAHOEPILOT_SECRETS_FILE` (set in `.env`, default
`/tahoepilot/secrets/secrets.env`, where a k8s Secret is mounted like the
config ConfigMap) names a `KEY=value` file that `settings/paths.py` loads after
`.env`, never overriding real env vars, so `envFrom` still works. `.env` keeps
only `TAHOEPILOT_CONFIG_DIR`, `TAHOEPILOT_SECRETS_FILE` and `HF_*` library
flags; `secrets.env` is git-ignored and `secrets.env.example` lists every
name. Entry points no longer call `load_dotenv` themselves; importing
`settings.paths` does it once.

### Code-tool workspace (2026-11-19)

The user saw agents use `bash` to browse the TahoePilot repo. The code tools
ran in the server's working directory (the repo root, `/tahoepilot` in the
image), the editor accepted any absolute path, and every subprocess inherited
the full environment, secrets included. Options weighed: removing `@code` from
agents that do not need it (databot, knowledge), a workspace folder, or a real
sandbox (separate container/user). The user chose the workspace folder:
`[paths].workspace_dir` in `runtime.toml` (default `<data_dir>/workspace`);
`bash` and `python_execute` start there, `str_replace_editor` refuses paths
outside it after resolving symlinks, and subprocesses get a minimal env
(`tools/code/workspace.py`). `base.toml` tells the model about the folder. It
is a guard rail: an explicit `cd` still leaves the folder, and the dev default
`.local/workspace` sits inside the checkout.


### One user id per run, CLI and web (2026-11-19)

The CLI resolved `user_id` in `accept_user_request` and put it only in state;
the web path set none, so web turns fell back to `[user].default_id` / the OS
user, and tools (which see no state) had no way to know the visitor. Agreed
design: one resolver (`memory.profile_store.resolve_user_id`), run once per
request, result in two places. State `user_id` drives the profile, persona and
`delegate`; run config `configurable.user_id` serves tools
(`run_user_id()` via `langgraph.config.get_config()`), is inherited by nested
specialists, and survives gate resumes (the AG-UI adapter ignores client state
on resume). The CLI passes it through `session_graph_config(session, user_id)`;
the web server takes it from the `[agui].user_header` request header
(`X-Tahoepilot-User`), else the thread's checkpointed id, else the default, and
overwrites the client's `state.user_id`. Config over LangGraph's context API:
no graph changes, and nested `ainvoke` already inherits config. The Next.js
route needs no change because CopilotKit forwards `x-*` headers; the ingress
must set the header and strip the browser's copy. Using it in the Trino tool
(tag vs impersonate) is still open.

### Login page with LDAP (2026-11-19)

The user asked for a basic login page: username and password, only the
username kept as identity, password checked against the company directory
(LDAP), chosen over a users file, Trino credentials or no check. Design:
`[auth]` in `server.toml` (off by default). The backend binds to LDAP as the
user (`user_dn_template`, DN-escaped; empty passwords refused because an empty
password is an anonymous bind) and returns a token, `base64(json{u, exp})`
signed with HMAC-SHA256 under `TAHOEPILOT_SESSION_SECRET` (secrets file), so the
key never reaches Next.js. Next.js keeps the token in an httpOnly cookie and
sends it as `Authorization: Bearer` from per-request CopilotKit agents and the
databot actions route; `proxy.ts` redirects to `/login` without a cookie.
With login on, the token's username is the run's `user_id` and the
`user_header` is ignored; without a valid token AG-UI runs and databot actions
are 401. No server-side sessions: sign-out drops the cookie, rotating the key
signs everyone out.

Follow-up: the directory is Active Directory, configured for Trino as
search-then-bind (service account searches `OU=WishUsers,...` by
`sAMAccountName`). A DN template cannot express that, so `[auth]` gained
`user_base_dn`, `user_search_filter`, `bind_user` and `bind_password_env`
(`LDAP_BIND_PASSWORD` in the secrets file); when the filter is set, the service
account finds exactly one DN and the user then binds as it. A rejected service
account is reported as a server problem (503), not as bad user credentials.

Follow-up: the developer's Mac reaches the AD server by ping but not on TCP
389/636/3268 (filtered from the VPN; Trino in the data center can reach it).
As a workaround the user asked to always pass the LDAP check, so `[auth]`
gained `skip_password_check` (default false): any password is accepted, the
username is still validated and becomes the identity, and the backend warns at
startup and on each login. The repo's `server.toml` has it on for local use; a
deployment's ConfigMap must set it to false.

### Trino runs queries as the signed-in user (2026-11-19)

The user chose impersonation over tagging. `[trino].user_identity` in
`tools.toml` (`"service"` | `"impersonate"`, repo set to `"impersonate"`): the
service account (`TRINO_USER` / `TRINO_PASSWORD`) still authenticates, and the
session user is the run's `configurable.user_id` (`run_user_id()`), so Trino
applies that user's permissions after checking its impersonation rule. No run
user (tests, direct calls) means the service user. Connections are cached per
thread and user (bounded at 32) instead of one per thread, so one visitor's
connection is never reused for another. Caveat: the identity is only as
strong as the login; with `skip_password_check` anyone can query as anyone.

### Metric questions use the metric catalog, not the DataHub glossary (2026-11-19)

"What's the definition of GMV" went to Knowledge, which only had the DataHub
glossary; the curated definitions live in `config/metrics/` and are searched
by `tools/data/metrics.py`. The user asked to stop using the glossary and to
answer every metric/model question with the metrics.py tools. Changes:
`datahub_list_glossary_terms` left the `@datahub` group and databot's fetch
scope, `record_metric_conflict` (dbt metric vs glossary term) left databot's
lists, prompts for knowledge, databot, warehouse and the lead's routing rule
now point to `search_metric_catalog` → members → `find_models_metrics`, and
Knowledge gained both tools plus a `KnowledgeState` with `staging_cards`
(`find_models_metrics` writes staged cards; `BaseReactAgent.state_class` is
the new hook). Knowledge's roster line now covers "how it is calculated and
which models carry it". The glossary tool code stays registered but unused;
`tests/test_no_glossary_tools.py` keeps it out of every agent's lists.

Follow-up: the user objected that Knowledge should not hold data-pipeline
state for a knowledge question. `find_models_metrics` stages cards into
`staging_cards` for Databot's `commit_cards` (and Warehouse), which is why it
needed `KnowledgeState`. Replaced for Knowledge by `describe_metric_models` in
metrics.py: same catalog lookup (`find_models_metrics_cards`), returned as a
plain read-only summary (no staging ids, no state, no SQL). `KnowledgeState`
and the `BaseReactAgent.state_class` hook were removed.

### Knowledge evals for metric and lineage questions (2026-11-19)

The user asked for evals of data questions answered by Knowledge, in two
classes, designed first. Agreed design: each class is checked twice with the
existing case types. Routing (lead, specialists stubbed): `routing.json` suites
`metric` (definitions, formulas, which-model → knowledge; numbers → warehouse;
define-then-query → plan) and `lineage` (upstream, downstream, DAG-of-table,
tables-of-DAG → knowledge; a failed DAG → diagnostic). Answers (Knowledge
alone): `knowledge_metrics.json` (catalog `root_id`/`member_id`/`model`, with
lookalike members, a Chinese query and a not-in-catalog case expecting nulls)
and `knowledge_lineage.json`. For lineage the user chose DataHub lineage over a
new `describe_model` tool. DataHub was unreachable from the dev Mac, so the
gold comes from `semantic_models` `config.meta` (`dag`, `task`,
`upstream_table`) and each case says to verify it against DataHub;
`downstream` cases have no gold yet and score tools and rounds only. The answer
matcher gained list semantics (scalar in list = one of; list vs list = every
expected item present) and `null` = must be null. First smoke run: GMV
definition 1.0, both routing cases 1.0, not-in-catalog (NPS) 0.33 — the agent
searched 10 rounds, including Jira, and replied with two JSON objects.

Follow-up: the not-in-catalog eval (NPS) scored 0.33 — Knowledge searched 10
rounds (catalog, DataHub, Jira) and replied with two JSON objects. Knowledge's
prompt now has a stop rule (at most two root searches with different
synonyms; no fit means "not in the catalog", no lookups elsewhere, catalog
fields null when JSON is asked) and a one-JSON-object rule. Re-run: NPS 1.0 in
2 rounds; GMV and DAU-with-guests stay 1.0.

### One eval framework, cases by agent and objective (2026-11-19)

The user asked to group eval cases by agent and objective (e.g.
`knowledge/not_in_catalog.json`, one file per batch) and to stop adding a case
class per kind of evaluation. Before: three case types (`ToolCallCase`,
`LeadRoutingCase`, `ModelSelectionCase`) with their own loaders, results,
aggregates, runners and printers, and group files with suites inside. Now:
`evals/cases/<agent>/<objective>.json` (folder = agent under test, file =
batch); one `EvalCase` whose expectation keys switch on checks in
`evals/checks.py` (tools, rounds, answer, decision, routes, delegations,
selection, recall, economy; score = mean of the case's checks); one runner
(`evals/runner.py`) with batch-level run options instead of subclasses —
`stub_specialists` for the lead, `variants` (run_context overrides) for the
model-selection arms; one report (`evals/report.py`) whose `--out` JSON stays
readable by `selection_report.py`. A new kind of evaluation is a new check,
not a class. The 130 existing cases moved into 21 batches unchanged; `answer:
{}` no longer adds a free 1.0. A crashed run is now recorded as 0 for every
agent (before, only model selection did that).

### Eval results live next to the cases (2026-11-20)

The user asked to write up finished evals and move their results into the
matching eval folder. Layout: `evals/results/<agent>/` mirrors
`evals/cases/<agent>/` and holds the `--out` JSON (`<date>_<label>.json` plus
`.partial.jsonl`) and a `README.md` write-up (what ran, scores per batch,
failures and why, next steps). `evals/MODEL_SELECTION_EVAL.md` moved to
`evals/results/model_selection/README.md` with its runs. First knowledge/lead
write-ups (2026-11-20): metric questions 0.963, not-in-catalog 1.0, lead
routing 0.949; the lineage batches are not a valid measurement yet because
DataHub calls failed TLS verification (company CA missing from Python's
bundle), which also showed Knowledge has no lineage rule and no stop rule
after a tool failure.

### Golden queries and eval features from ci-add-golden-query-benchmark (2026-11-20)

The user asked to bring the useful golden queries and eval code from branch
`ci-add-golden-query-benchmark` (3 commits on an old base, eval harness under
`observability/` with one case subclass per workload) into this branch. Kept:
the 71 DataBot golden queries, now `evals/cases/databot/find_table.json` (52)
and `find_metric.json` (19) — two gold fixes (`fct_dau` card without db, the
`wish__dim_all_merchants` reply → Hive table `wish.dim_all_merchants`); the
reference SQL is kept as unscored `reference_sql` for the 54 that still compile
on Trino (17 used semantic-layer columns). Its performance set (same 71 with a
3-call budget) became `max_tool_calls: 12` on the same cases (today's pipeline
makes 8–10 calls). Its eval ideas became checks/options of the one framework,
not classes: `tool_policy` (allowed/forbidden tools), `cards`, exact `reply`,
`sql_runs`, batch `run.gate_reply`, `EvalTimer` timing (reported, not scored),
CLI `--models`/`--user-id`/`--list-cases`. Also ported its fix of passing the
agent's listener into DataBot's stage layers, without which evals saw no
DataBot tool calls. Dropped: `PerformanceMiddleware` (old agent design; the
timer covers it), intent cases (agent gone), knowledge/harness duplicates,
`draft_tools`, glossary tools in the gold.

Follow-up: the user pointed out the golden queries should evaluate the
Warehouse agent, not Databot — they ask which table/metric answers a data
question, which is Warehouse's "find the tables for a data need" job and where
the lead routes data questions. They moved to `evals/cases/warehouse/`
(`gate_reply: approve`, Warehouse's tool set as `allowed_tools`, budget 12).
`commit_cards` and `expect_sql_runs` were dropped (a table-identity answer needs
no SQL); the `cards` check became `tables` (Databot cards, else Warehouse's
reviewed-SQL tables, else its staged models) and `sql_runs` reads Warehouse's
`execution` too. The runner now strips `<think>` blocks from the recorded reply
(Warehouse's reply kept them, failing every exact-reply check). Smoke run: 3 of
3 at 1.0.

Follow-up: the golden batches now ask Warehouse for one JSON answer,
`{"models_selected": [...], "proposed_sql": [...]}`, and tell it not to use the
SQL review gate and to leave both lists empty when it cannot answer. The gate
tools are `forbidden_tools` (and `gate_reply: stop` is a safety net, so no SQL
runs). The SQL is scored without running it: `sql_tables` (the proposed SQL
reads the expected table) and `sql_compiles` (Trino EXPLAIN plans it). The
user's point: the SQL matters, but it need not run. Smoke run 3/3 at 1.0; the
SQL shapes still differ from `reference_sql` (latest snapshot vs date range,
extra breakdowns), which no check compares yet.

Golden queries, first full run (2026-11-20, MiniMax-M3, 71 cases): average
0.981. Table/metric choice and `sql_tables` were 1.0 on every case. Six SQL
replies did not plan (`sql_compiles` 0.915), and none of those runs had called
`trino_explain`, while all 29 runs that did call it planned. Six runs went over
the 12-call budget, four of them on `fact_trans_detail` grain questions.
`datahub_get_table_docs` is 79% of tool time. Proposed next changes: an
"EXPLAIN before answering" rule, caching table docs, and scoring SQL shape
against `reference_sql`. Write-up: `evals/results/warehouse/README.md`.

Golden queries, optimization step 1: Warehouse's workflow step 3 changed from
"optionally EXPLAIN" to "always EXPLAIN the final SQL before approval or
answer; fix and re-check at most twice". This was the only change, re-run
into a new file and the baseline kept. Results: average 0.981 → 0.995,
`sql_compiles` 0.915 → 1.000 (all 6 failures fixed through EXPLAIN-and-repair),
other checks unchanged. The cost was about 0.9 more tool calls per run, with the
same mean wall time; 6 runs were still over budget (a different set). 67 of 71
runs followed the rule. Kept. Next candidates: Trino notes for the error types
seen (fewer repair loops), and caching table docs. The log is in
`evals/results/warehouse/README.md`, under "Optimization log", which is the
place to record each later step.

## One `tahoepilot` package (2026-11-21)

The Python code was about ten top-level packages with generic names (`agent`,
`graph`, `tools`, `rag`, `memory`, `models`, `settings`) plus loose root
scripts (`main.py`, `cli.py`, `compat.py`, `agui_*.py`, `langgraph_graphs.py`).
It only ran from the repo root, `models` and `settings` could clash with
third-party packages, and `pyproject.toml` had no build backend, so the project
was never installed as a package. Agreed with the user: move everything under one
package. The reasons and the rules for new code are in
[ARCHITECTURE.md](ARCHITECTURE.md#why-one-tahoepilot-package).

| Before | After |
|--------|-------|
| `agent/`, `tools/`, `rag/`, `memory/`, `models/`, `settings/` | `tahoepilot/<same name>/` |
| `graph/` (only `agent/` imported it) | `tahoepilot/agent/graph/` |
| `agui_server.py`, `agui_auth.py`, `agui_history.py`, `langgraph_graphs.py` | `tahoepilot/server/app.py`, `auth.py`, `history.py`, `graphs.py` |
| `cli.py`, `compat.py` | `tahoepilot/cli.py`, `tahoepilot/compat.py` |
| `main.py` / `python main.py` | `tahoepilot/__main__.py` / `python -m tahoepilot` (or the `tahoepilot` command) |
| `python agui_server.py` | `python -m tahoepilot.server.app` |
| `python -m rag ...` | `python -m tahoepilot.rag ...` |

- `pyproject.toml` gained a setuptools build backend (`tahoepilot*` packages),
  so `uv sync` installs the project editable; `uv.lock` changed only that.
- `langgraph.json` names `tahoepilot.server.graphs:*` and
  `tahoepilot.server.app:app` by module path, not file path, so each module is
  loaded once under its package name.
- `PROJECT_ROOT` is now `parents[2]` of `tahoepilot/settings/paths.py`;
  `config/`, `semantic_models/` and `.local/` stay at the repo root.
- Docker: the image sets `PYTHONPATH=/tahoepilot` (it still skips installing the
  project), the model stage copies `tahoepilot/{__init__.py,settings,rag}`, and
  `entrypoint.sh` uses `python -m` for every component.
- The server logger is `tahoepilot.server` (was `agui_server`).
- Left at the top level on purpose: `evals/` and `tests/` (dev harnesses that
  import the package), `frontend/` and `docs_site/` (self-contained projects;
  moving `docs_site/` under `docs/` would have made a top-level `docs` Python
  package, the same naming problem).
- Housekeeping: removed `docs/.env.local` (a stray frontend env file whose
  variables nothing reads any more) and a Jupyter autosave under `rag/`;
  `config/mcp.json` is no longer tracked (it was already in `.gitignore`, holds
  machine-specific paths). `config/mcp.json.example` was later removed too; the
  format and a sample server are in `config/README.md`.

Earlier sections of this file and `docs/superpowers/` keep the old paths; they
describe the layout as it was then.

## Chat history sidebar (2026-11-25)

### Why (design discussion)

The user wants past conversations listed on the left of `/lead` and
`/databot`, like other chat apps, and asked how much of that is backend work.
Conversations were already durable: every thread's full state is in the SQLite
checkpointer, with the owner's `user_id` in it. Three things were missing:

1. **No list.** LangGraph's saver can't cheaply answer "this user's threads,
   newest first, for this page". Scanning every checkpoint grows with history.
2. **No title or timestamps.** Checkpoints have neither in a queryable form.
3. **No way to reopen a thread.** CopilotKit's `connect` (sent when the chat
   switches to an explicit thread id) is answered by the Next.js
   `InMemoryAgentRunner`, which only knows threads run since that Next.js
   process started. It is also shared by everyone, so any visitor who knows a
   thread id could replay another user's conversation.

### Decision

- **Thread index table** `ui_threads` in the checkpoint DB (same connection):
  `thread_id` (PK), `agent` (`lead`/`databot`), `user_id`, `title`,
  `created_at`, `updated_at`; index on `(user_id, agent, updated_at)`. Code:
  `tahoepilot/server/threads.py` (`ThreadIndex`).
- **Written on every run** by `POST /agui/{agent}`: the first run inserts the
  row with a title, later runs bump `updated_at`. The title is the first user
  message, whitespace-collapsed and cut to 80 characters. That's free and good
  enough to start with; an LLM title can come later and only changes this
  insert.
- **Ownership.** A thread belongs to the user and agent page that first ran
  it. Every thread endpoint, including runs, returns **404** for a thread
  owned by someone else or by the other page (404, not 403, so ids can't be
  probed). Threads from before the table exist only in checkpoints: they are
  readable if the checkpoint's `user_id` matches, and the next run adds the
  row. They are not listed until then (no backfill).
- **Endpoints** (all under `[agui].base_path`, with the same user resolution
  as runs):

  | Method | Path | Does |
  |--------|------|------|
  | GET | `/agui/{agent}/threads?limit=` | The caller's threads for that page, newest first |
  | GET | `/agui/{agent}/threads/{id}/events` | Replay as AG-UI events: `RUN_STARTED`, `STATE_SNAPSHOT`, `MESSAGES_SNAPSHOT`, then `RUN_FINISHED` (with the interrupt outcome if the thread is paused at a gate) |
  | PATCH | `/agui/{agent}/threads/{id}` | Rename (`{"title": ...}`) |
  | DELETE | `/agui/{agent}/threads/{id}` | Delete the row **and** the thread's checkpoints |

- **Reopening uses CopilotKit's own path.** The sidebar calls
  `setActiveThreadId(id)`; `CopilotChat` then calls `connect`. The Next.js
  route's runner (`BackendHistoryRunner`, subclass of `InMemoryAgentRunner`)
  answers it by asking the backend for `/threads/{id}/events`, which also
  enforces ownership. Only when the thread is running in this Next.js process
  does it hand over to the in-memory runner, so the client joins the live
  stream. A 404 or backend failure replays nothing. A replayed paused thread
  shows its gate again, because the interrupt outcome sets `pendingInterrupts`
  as a live run does.
- **Messages come from the checkpoint**, with the original ids, so the next
  run is a plain continuation for the adapter (no regenerate). State is
  filtered to the graph's output keys, as live `STATE_SNAPSHOT`s are.
- **Frontend.** `ChatHistorySidebar` (left column on both pages) lists the
  page's threads via `/api/threads/{agent}`, highlights the open one, and
  supports rename and delete. It refreshes on mount, on thread switch and after
  each run, and is disabled while a run is in progress.

### Guardrails

- The run-endpoint hook is best effort: an index write failure is logged and
  the run goes on. The ownership check is not best effort: it always runs.
- Deleting the open thread starts a new chat. Delete asks the user to confirm
  first.
- Known gap: with `subagent_visibility = "inline"`, a specialist's streamed
  steps are shown live but are not in the lead's checkpoint messages, so a
  reopened lead thread shows the `delegate` call and its result, not every
  inner step.
