# 09 — Prior Art

> **Method:** 6-angle parallel prior-art sweep (orchestration frameworks, LLM gateways/proxies,
> academic multi-agent debate, vendor A2A/interop, real-world products/demos, user-simulator/
> inversion) → adversarial verification (default-to-refute) of the closest candidates →
> synthesis. 15 agents, ~555K tokens.
>
> **Coverage / confidence caveats (read these):** 39 distinct candidates surfaced; **only 7 were
> independently verified** (top-8 cap, minus 1 agent that errored). **0 full matches, 7 partials.**
> The strongest *vendor* near-match — the OpenAI Agents SDK — was **NOT** independently verified
> (its verifier agent errored). The crux finding (AG2/AutoGen "both-sides tools in a cross-provider
> loop") rests on **inference from component docs, medium confidence** — it needs a direct GitHub
> code-search to fully close. Treat the "B is open" conclusion as strong-but-not-final pending that
> one confirmation.

---

## 1. Verdict

- **(A) Two DIFFERENT-provider models conversing directly in a loop (one's output → the other's
  input): YES — publicly done, multiple times.** Verified in framework form (AutoGen/AG2
  cross-provider round-robin) and as shipped/hobby projects (gpt-claude-chat: GPT↔Claude
  turn-taking; Polyphon: Claude/GPT/Gemini in one thread; hugalafutro/llm-convo: a proxy between
  two OpenAI-compatible endpoints). **This half is well-established, not novel.**

- **(B) BOTH sides issuing gateway-EXECUTED (non-passthrough) tool calls over ONE SHARED tool set,
  cross-provider: NO public evidence of the full combination.** The component pieces exist
  separately (server-side single-model tool execution in LiteLLM/OpenRouter; both-sides
  framework-executed *per-agent* tools cross-provider in AutoGen/AG2), but no primary source shows
  two different-provider models BOTH calling tools that a single *central gateway* executes over
  *one shared tool set* inside a live conversation. The two distinguishing properties —
  **central-gateway execution** (vs in-process-per-agent) and **one shared tool set both sides
  see** (vs per-agent lists) — are absent everywhere surveyed.

## 2. Single closest existing thing

**AG2 (ex-AutoGen fork, `ag2ai`) — and its twin, Microsoft AutoGen v0.4 (AgentChat).** Verified at
high confidence: two different-provider agents (separate `anthropic_client.py` / `openai_client.py`
/ gemini / mistral / bedrock impls) converse directly in a bidirectional multi-turn loop, and BOTH
can issue tool calls that the framework executes in-process (`ToolExecutor.execute_tools` running
real built-ins: `shell.py`, `code_execution.py`, `web_fetch.py`) — **not passthrough.**

**Precisely what it lacks vs the target:**
1. **No single shared tool set.** Each agent owns its own tool registry (`tools=[...]`); there is
   no one central toolset both models see identically.
2. **No central gateway.** Execution is decentralized/in-process by each agent object and its own
   `ToolExecutor`; the Network hub routes messages, not tool execution. No distinct proxy/runtime
   sits between the two model endpoints executing a common toolset.
3. **Framework execution is optional, not mandatory.** AG2 ships a `ClientTool` emitting
   `ClientToolCallEvent` — an explicit client-side passthrough path — so gateway-style execution is
   one of two per-tool modes, not the architecture.
4. **The exact composite is UNVERIFIED.** No single primary source demonstrates two
   different-provider agents BOTH issuing framework-executed tool calls within one conversation
   loop; it's assemble-it-yourself, not a shown instance.

(The OpenAI Agents SDK is arguably the strongest *vendor* near-match — "SDK executes function tools
locally through the Runner regardless of backing provider" — but it was NOT independently verified,
and its inter-agent semantics are handoff/control-transfer with per-agent tools, not a peer loop
over a shared gateway set.)

## 3. Landscape — grouped by why each falls short

**Passthrough tools (route/relay, no central execution):** Portkey MCP Gateway, Kong AI Gateway,
Cloudflare AI Gateway, Helicone, Databricks Unity/Mosaic, Requesty, Martian, Unify.ai; Google A2A
(mandates opaque/black-box agents, "tools are not exposed"); IBM/Linux Foundation ACP (BeeAI);
cross-claude-mcp; Polyphon (MCP inverted); DeepEval Conversation Simulator.

**Same-model / single-provider:** OpenAI Swarm (Chat Completions only); ChatDev; MetaGPT;
Generative Agents / Smallville; AWS Bedrock multi-agent (single Bedrock stack, hierarchical);
Anthropic Claude Code subagents (Anthropic-only); classic debate (Du et al. 2305.14325;
Liang/MAD 2305.19118; ChatEval 2308.07201; Irving 1805.00899) — same-model self-talk, no tools.

**One-orchestrator / one-sided tools:** τ-bench (env tools, but simulated user is toolless);
CAMEL RolePlaying (assistant-only tools by default, per-agent registries); Franz23/red-team
(one-shot advisory relay, only Claude Code has bash, GPT-4o text-only).

**Handoff / control-transfer (not a peer loop) + per-agent (not shared) tools; do execute
framework-side:** LangGraph / langgraph-swarm (`ToolNode` central, but control transfers, one
agent active at a time, per-agent toolsets); LlamaIndex AgentWorkflow (one-directional
`can_handoff_to`); Semantic Kernel AgentGroupChat (per-agent Kernel/plugins); OpenAI Agents SDK
(Runner-executed, handoff, per-agent — UNVERIFIED); CrewAI (delegation, not a loop); Letta/MemGPT
(server-side tools, but async messaging not a synchronous peer loop).

**Text-only / no-tools (multi-model conversation, zero tool execution):** gpt-claude-chat;
hugalafutro/llm-convo; Mixture-of-Agents (feed-forward aggregation, no loop); council/panel
products (karpathy llm-council, Council AI, LM-Council, Roundtable — parallel-answer-then-rank);
DuetSim, Reliable LLM User Simulator (user-sim dialogue, no tools).

**Gateway DOES execute tools server-side, but single-model (no model-to-model loop):** LiteLLM
(`require_approval="never"` — proxy executes MCP tool calls, provider-agnostic, single
model↔tools); OpenRouter (server-side tools incl. a hosted sandboxed shell; "Fusion" is
analyst-synthesizes-panelists, not a two-way loop).

## 4. The gap

The unoccupied combination is the **union of four properties in one system**: (1) two
*different-provider* models in a *symmetric* back-and-forth loop where one's output is directly the
other's input; (2) BOTH sides issuing tool calls; (3) executed by a single *central
gateway/runtime* (not in-process-per-agent, not passthrough); (4) over *one shared tool set* both
models see identically. Public prior art has each piece separately — cross-provider text
conversation (common), single-model server-side gateway tool execution (LiteLLM/OpenRouter), and
both-sides framework-executed *per-agent* tools cross-provider (AutoGen/AG2) — but no surveyed
system combines central-shared-gateway + both-sides + cross-provider + symmetric-loop into one.
**The specific novelty is architectural: a shared central tool surface mediating a peer cross-vendor
loop, versus everyone else's per-agent tools under handoff/orchestration.**

## 5. Follow-up searches that would close the remaining blind spots

1. GitHub code search for any AutoGen/AG2/OpenAI-Agents-SDK example wiring two *different-provider*
   agents that BOTH call framework-executed tools in one loop (closes the crux blind spot).
2. Emerging **MCP-gateway** products (Portkey, Kong, TrueFoundry roadmaps) adding a *shared central
   tool registry* across multiple model endpoints — combined with any multi-model conversation.
3. Newer OpenRouter/LiteLLM chaining features connecting two models with a shared executed toolset.
4. 2025 academic work on tool-augmented multi-agent debate with heterogeneous commercial providers.

## 6. How the gap maps onto LegionIO's existing design

The two properties absent from *every* surveyed system are exactly the two LegionIO already has:

| Missing-everywhere property | LegionIO mechanism that supplies it |
|-----------------------------|-------------------------------------|
| **Central-gateway tool execution** (vs in-process-per-agent, vs passthrough) | The **execution proxy** — the daemon runs tools server-side, mid-conversation ([`04-tool-injection.md`](04-tool-injection.md)) |
| **One shared tool set both sides see** (vs per-agent registries) | **Tool injection** — every `lex+runner+function` from the same catalog to both participants |
| Cross-provider symmetric peer loop | **Canonical** any-to-any + role inversion ([`03-canonical-substrate.md`](03-canonical-substrate.md)) |

The prior-art result is therefore not just "the space is open" — it's that the space is open
*precisely along the axes LegionIO was already built on.* Everyone else is per-agent + handoff or
passthrough; the shared-central-gateway peer loop is the unoccupied ground.

## 7 — How the closest systems actually communicate (mechanism)

**None of them use file edits.** Agent-to-agent communication is message-passing; the shape differs
by version.

- **AutoGen v0.4 (AgentChat)** — *verified (microsoft.github.io docs):* **in-memory Python message
  objects** (`TextMessage`, `MultiModalMessage`) passed as direct object references through an
  actor-style runtime, single process. No serialization, no HTTP, no files.
- **AG2 classic (v0.2 lineage, `ConversableAgent`)** — *architectural knowledge:*
  `user_proxy.initiate_chat(assistant, message=...)` with `send`/`receive`; messages are **Python
  dicts appended to each agent's in-memory conversation history.** Single process.
- **AG2 v1.0 (current `main`)** — *verified (repo README):* a **Hub-and-Channel** architecture — a
  `Hub` owns a registry, a **write-ahead log (WAL)**, and an audit trail; agents talk over typed
  channels (`conversation` / `consulting` / `discussion` / `workflow`). `channel.send(...,
  audience=[agent_id])`; recipients read via `hub.read_wal(channel_id)`. Decoupled, audit-logged
  routing.

**The decision-relevant point:** even AG2 v1.0's Hub — the nearest thing to a "substrate in the
middle" — is a **message router + audit log, NOT a translating tool-executor.**

- The Hub routes and logs messages; it does **not** execute tools. (Confirmed by the verification
  pass: "the Network hub routes messages/channels, not tool execution.")
- Tools stay **per-agent**, executed in-process by each agent's own `ToolExecutor` over its own
  registry.
- **No canonical translation** — each agent carries its own provider client; there is no
  parse-once/render-once neutral envelope the hub translates *through*. Messages move as the
  framework's native objects.

Contrast: their hub **moves and audits bytes**; the LegionIO daemon **translates the message AND
executes a shared toolset for both sides.**

## 8 — Do they do the role inversion (L1 sees L2 as "user", and vice versa)?

**No — not in the sense that matters.** Half of it exists by necessity; the important half does not.

- **The mechanical half EXISTS (table stakes).** To feed a two-party exchange to a chat model, each
  agent labels its own prior turns `assistant` and the counterpart's turns `user` when building its
  LLM call. So at the raw API level the counterpart's message *does* arrive as a `user` message.
  This is the only way chat format works; every two-agent framework gets it for free. *(Stable
  AutoGen/AG2 behavior since v0.2; stated from architecture — the exact `_append_oai_message` source
  line was not pulled this session because the file path had moved.)*
- **The important half does NOT exist — naivety:**
  - the **system prompt names the agent and frames the multi-agent setup** ("you are the Critic,
    collaborating with the Coder" — name, description, role). The model is *told* it's in a panel.
  - **sender identity leaks through the message `name` field** — the `user` turn is tagged with the
    peer agent's name, so the model can see the "user" is an agent, not a human.
  - so each model is a **role-player aware of the collaboration** — not naive, not plainly
    in-distribution.
- **No canonical uniformity** — each agent's own provider client does its own role mapping ad hoc
  (Anthropic one way, OpenAI another); there is no single provider-neutral flip done once at a
  shared layer that holds identically for any client × any provider.

**Therefore the inversion differentiator is NOT "the other agent appears as user"** (everyone gets
that free). It is the composite of **(1) naivety** — no multi-agent framing, no name leak, each
model fully in-distribution as if answering a plain human — and **(2) canonical uniformity** — the
flip done once at a provider-neutral layer for every client×provider pair. Neither AutoGen v0.4, AG2
classic, nor AG2 v1.0 does that composite.

## 9 — Empirical support: cross-lineage / multi-model scaling

> External research pass (relayed from a separate session). The primary paper below **was
> independently verified to exist this session** via arxiv.org; secondary claims are marked relayed.

**Closest direct work — VERIFIED:** *"The Law of Multi-Model Collaboration: Scaling Limits of Model
Ensembling for Large Language Models"* — Dakuan Lu, Jiaqi Zhang, Cheng Yuan, Jiawei Shao, Xuelong Li
— **arXiv 2512.23340** (confirmed on arxiv.org; abstract matches). Reported findings:

- Multi-model systems exhibit a **power-law scaling with total parameter count** — "a more
  significant improvement trend and a lower theoretical loss floor compared to single-model scaling."
- **Heterogeneous** ensembles (different model families) scale better than same-family ensembles —
  "model diversity is a primary driver of collaboration gains."
- *(Relayed, not re-verified: reported exponents ~0.55 heterogeneous vs ~0.36 single-model.)*

**Related results (relayed, not independently verified):** Mixture-of-Agents and multi-agent debate
show real but generally sub-linear gains under matched compute; super-additive cooperation shown
mainly in game-theoretic tasks, not raw capability scaling; routing/voting analyses find a
"co-failure ceiling" (the fraction of questions on which *every* model is wrong bounds the gain);
model-merging shows occasional non-linear effects but as weight-space phenomena within one
architecture, not sustained cross-lineage conversation.

**What is NOT in the literature:** no peer-reviewed/arXiv work claiming or demonstrating a true
exponential (`^`) or clean multiplicative (`×`) relationship between the parameter counts of two
independently-trained frontier models *under interaction*. Best current evidence: better power-law
exponents, lower loss floors, and a strong preference for heterogeneous over homogeneous.

**Bottom line:** the literature gives the *direction* a **green light** — cross-lineage multi-model
interaction is a distinct scaling axis that beats pure parameter addition, especially across
different families. It does **not** yet quantify the ceiling, and the long-horizon, tool-armed,
in-distribution, role-inverted, *nested-adversarial* regime this vision proposes (docs 10–14) sits
**outside** the regimes those papers tested. The operator `??` ([`10-the-operator.md`](10-the-operator.md))
remains an open empirical question. Green light for the direction; the ceiling is unmeasured.
