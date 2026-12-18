# Role Inversion — Design / Plan (ROUGH DRAFT)

> **Status:** Rough draft / exploratory plan. NOT a spec. This is the "what do we build after the MVP,
> and how do we not paint ourselves into a corner" doc for the `reverse user:assistant` mechanic of
> `lex-llm-plexus` (`Legion::Extensions::Llm::Plexus`).
>
> **Audience:** the implementing engineer + future implementing agents.
>
> **Scope:** the role-inversion translator only — `Legion::Extensions::Llm::Plexus::Helpers::Perspective`
> and everything it touches. Tool injection, mode design, and orchestration patterns are covered in the
> sibling vision docs (`03-canonical-substrate.md`, `04-tool-injection.md`, `06-orchestration-patterns.md`);
> this doc is where those visions collide with the wire contract and we figure out what actually renders.
>
> **Grounding:** the current MVP code, the canonical type definitions in `lex-llm`, and a research sweep
> across (a) LLM-as-user-simulator / in-distribution literature and (b) how AutoGen/AG2, CAMEL, LangGraph,
> and Semantic Kernel map one agent's output into another's history. Citations are inline as `arXiv:XXXX`
> or `<framework> source`. Speculative ideas are marked **[SPECULATIVE]**.

---

## 0. The one-sentence contract

Each seat sees a *normal* user/assistant transcript — its own turns as `:assistant`, everybody else's as
`:user` — with **no signal that any counterpart is a machine**, rendered fresh from a single canonical
transcript every turn. That combination (invert to `user` **and** suppress every "you're talking to an AI"
tell) is the thing no existing framework does: AutoGen and CAMEL invert roles but leak identity (AutoGen via
the OpenAI `name` field, CAMEL via role-play inception prompts); LangGraph and Semantic Kernel don't invert
at all (`framework synthesis`). Everything below is in service of protecting that contract as we add
structure, thinking, tools, and N>2.

---

## 1. Recap — what the MVP inverter does today

The MVP is deliberately the *easy case*: **text-only, exactly 2 seats, strictly alternating.**

### 1.1 The mechanic

`Legion::Extensions::Llm::Plexus::Helpers::Perspective.render(transcript:, participant:, session:)` walks the
authoritative `Legion::Extensions::Llm::Plexus::Transcript` and emits `{ system:, messages: }`:

```ruby
transcript.turns.each do |turn|
  role = turn[:producer] == participant.id ? :assistant : :user
  messages << { role: role, content: turn[:content] }
end
```

- **Role by producer identity.** `producer == self → :assistant`, else `:user`. Role is assigned at *render
  time* from who produced the turn, never carried on the turn. This is the same inversion AutoGen does
  (`_append_oai_message` forces `assistant` on send / `user` on receive, `autogen conversable_agent.py`) and
  CAMEL does (`OpenAIBackendRole` at memory-write, `camel chat_agent.py`) — but they persist N per-counterpart
  copies; plexus keeps **one** canonical transcript and re-renders it per participant. That single-transcript
  choice is what makes the chicken scramble a pure re-render instead of a memory rewrite (§2f).
- **Seed as the initiator's opener.** The seed is the human's opening task, not a turn (it has no producer).
  `Perspective` injects it as `participants.first`'s first `:user` message so the initiator has something to
  answer on turn one. Non-initiator seats do **not** see the seed as a message — they rely on the mode system
  baseline to carry the task.
- **System is a top-level field, never a message.** `system:` comes from
  `Legion::Extensions::Llm::Plexus::Helpers::Modes.baseline_for(mode:, seed:)` — a **symmetric** baseline
  (both seats get the identical mode instruction + shared task). This is correct per the canonical SSOT rule:
  system content rides in `Legion::Extensions::Llm::Canonical::Request.system`, never as a `role: :system`
  message.
- **Text only.** `Transcript` turns are `{ producer:, content: String, index:, usage: }`. Only
  `canonical.text` is ever appended (via `Legion::Extensions::Llm::Plexus::Helpers::Dispatcher`), so no
  thinking, tool blocks, or media ever enter the transcript. "Thinking never crosses" holds *by construction*.
- **Stateless dispatch.** `Dispatcher` builds a `Legion::LLM::Inference::Request` pinned to the participant's
  routing, `tools: nil`, and a **fresh ephemeral `conversation_id` every turn** so the pipeline injects no
  stored history on top of the re-rendered list. Blank text raises `DispatchError`.

### 1.2 Stated / implied assumptions (the load-bearing ones)

1. **Exactly 2 seats, strict alternation.** The docstring asserts messages "start with `:user` and strictly
   alternate." That is *emergent* from the 2-seat round-robin driver in `Runners::Converse`
   (`i % seats.size`), **not enforced** by `Perspective`. It breaks the moment N>2 or a seat produces two
   turns in a row (`canonical invariants synthesis`).
2. **Every turn is a plain string.** No structured content, no tool blocks, no media. `Transcript` cannot even
   represent them.
3. **Thinking is absent, not stripped.** Because only `.text` is stored, the downstream strippers are no-ops;
   there is no `own-vs-other` thinking distinction to make yet.
4. **Initiator renders first.** Non-initiator-at-turn-zero would produce `messages == []` (no leading user
   turn) — currently unguarded, currently never hit because `Converse` always runs the initiator first.
5. **Canonical validates nothing about ordering.** `Legion::Extensions::Llm::Canonical::Message::ROLES` is a
   closed set, but `Message.build` enforces **no** start-with-user / alternation / system-placement rule
   (`lex-llm canonical/message.rb`). The real ordering contract lives in the *provider* translators (Anthropic
   strictest: start with user, strict alternate, tool_result adjacent to its tool_use). So the inverter's true
   job is "emit a list each provider translator can render into a valid payload." The MVP satisfies this only
   inside its 2-seat/text-only box.
6. **Prefix caching survives.** The append-only immutable transcript + deterministic producer→role mapping
   keep each seat's rendered prefix byte-stable turn-over-turn, which is exactly what provider prefix caching
   rewards (`caching synthesis`). This is a property worth *protecting* — see §2g.

Everything past here is about leaving that box.

---

## 2. The hard cases

Each subsection: a concrete example, a creative approach, tradeoffs, open questions.

### 2a. Structured content blocks (not just strings)

**Example.** A seat produces a turn that is a `Legion::Extensions::Llm::Canonical::ContentBlock` array:
`[text("Here's the diff"), image(data:, media_type: "image/png")]`, or a turn with interleaved text + a
citation block. Today `Transcript` stores `content: String`, so `Perspective` emits `content: turn[:content]`
— the image and every non-text block are silently dropped (`canonical invariants: Perspective String-only`).

**Creative approach.** Promote the transcript turn from `content: String` to a **canonical message shape**:
carry `content` as *either* a String (fast path, backward compatible) *or* a
`Legion::Extensions::Llm::Canonical::ContentBlock` array. `Perspective` then re-renders the block array under
the flipped role instead of a bare string. The binding limitation is the `Transcript` `Turn` struct — it must
grow to hold the full canonical message (blocks, and later `tool_calls` / `tool_call_id`) before *any*
structured inversion is possible (`canonical invariants: implications`). Keep the String fast-path so the MVP
loop's cache-stability (§2g) is untouched for text-only sessions.

**Tradeoffs.** More surface to keep deterministic (block ordering, `cache_control` placement must be stable or
the prefix cache breaks). Media round-trips are provider-scoped — an image `media_type` one provider accepts,
another may reject; blocks crossing the seam are a cross-provider compatibility question, not just a rendering
one.

**Open questions.**
- Do we invert *media* at all, or is a cross-lineage loop text-first for v1 and media is a later modality
  epic? (Lean: text-first; media is real but not the differentiator.)
- Where does `cache_control` live when a block array is re-rendered per seat — minted per seat, or never on
  plexus-owned blocks (let the provider step add it)?

### 2b. THINKING — own-vs-other, the never-crosses invariant

**Example.** Seat A is a reasoning model on Anthropic; it emits a `:thinking` block with a provider-bound
`signature` plus its answer text. Seat B is on OpenAI. Three questions collide: (1) does B ever see A's
thinking? (2) does A see its *own* prior thinking when it's A's turn again? (3) what happens on the seam when
A and B are different providers?

**The invariant.** legion-llm invariant #4 (G4): reasoning + signatures + `redacted_thinking` survive
**same-provider** replay, but on **any cross-provider transition** thinking is stripped, because "signatures
are provider-bound; foreign chain-of-thought is out-of-distribution" (`legion-llm CLAUDE.md invariant 4`).
The Anthropic translator already drops thinking when parsing an incoming assistant message into canonical
(`anthropic_messages.rb normalize_assistant_message`).

**Mapping G4 onto role inversion.** In an inverted loop every *other* seat's turns arrive as `:user`. Another
seat is (potentially) a different provider, so its signature is meaningless-to-hostile to the reader. Therefore:

- **Other seat's thinking → strip, always.** It renders as `:user` content; a user turn carrying another
  model's chain-of-thought is both structurally weird and OOD. Non-negotiable, and it's the same rule as G4's
  cross-provider strip.
- **Own thinking → the interesting case.** G4 *would permit* replaying a seat's own signed thinking back to
  itself on the same provider. Does a seat *benefit* from seeing its own prior thinking as it continues? For a
  pure text debate, probably not — and the MVP throws it away by storing text only, which is safe but forfeits
  G4's same-provider continuity. It becomes **mandatory** the moment tools enter: Anthropic requires the
  original `:thinking` block be preserved inside an assistant turn that continues a tool-use turn on the same
  provider (`canonical invariants: hard case`). So "store text only" is a shortcut with a known expiry date.

**Creative approach.** Store thinking on the turn but **tag it with its producing provider**, and make
`Perspective` apply a *rule*, not omission:
- rendering turn for the **producer**, same provider → may keep own `:thinking` (+signature);
- rendering turn for **anyone else**, or a cross-provider producer→reader pair → strip.

The transcript already knows the producer; the participant already pins the provider. The rule is expressible
once the turn carries blocks (§2a). **[SPECULATIVE]** we could even keep own-thinking *off* by default and make
it a per-mode knob — "does self-thinking help adversarial mode converge faster?" is a cheap experiment (§4).

**Tradeoffs.** Keeping own-thinking reintroduces provider-bound signatures into the stored transcript, so the
transcript is no longer purely portable text — a chicken scramble (§2f) or a mid-run model swap would have to
strip it at the swap boundary (it's now cross-provider). Text-only keeps the transcript a clean, swappable
artifact at the cost of same-provider reasoning continuity.

**Open questions.**
- Does a seat seeing its own thinking measurably change loop quality, or is it a no-op for text debates?
- If we keep own-thinking, the "cheap swappable transcript" property degrades — is that a price the scramble /
  swap patterns can pay, or do we keep thinking out and accept the G4 continuity loss?

### 2c. TOOL-CALL turns — the genuinely hard one

**Example.** Seat A's turn is `assistant` + `tool_use(id: "toolu_123", name: "bash", input: {...})`, the proxy
executes it server-side, and a `tool_result(tool_use_id: "toolu_123", ...)` comes back. How does that turn
appear to seat B as a `:user` message?

**Why the naive flip is invalid.** Flip A's tool-bearing assistant turn to B's `:user` role and you get: (1)
`tool_use` content sitting in a **user** message — Anthropic only permits `tool_use` in assistant messages, so
the provider 400s; (2) the paired `:tool` result becomes an **orphan** — its matching `tool_use` no longer
lives in an assistant turn from B's view → `unexpected tool_use_id in tool_result` (`canonical invariants`;
Bedrock/Anthropic reject); (3) provider-scoped ids (`toolu_*`, `call_*`, `fc_*`) and signatures don't
round-trip across seats/providers. **Every framework surveyed dodges exactly this**: AutoGen force-sets
tool-call turns to `assistant` regardless of direction and only passes the final text to the peer (`autogen
conversable_agent.py`); CAMEL writes tool activity as `OpenAIBackendRole.FUNCTION` inside the actor's own
memory and only the final `BaseMessage` text crosses (`camel chat_agent.py`); LangGraph and SK keep tool
turns `assistant`+`tool` and share them verbatim, which *orphans tool_call_ids across a handoff* and is a
known cross-provider break vector (`langgraph README`; `semantic-kernel chat_history_channel.py` even
broadcasts `FunctionResultContent` to every agent). Nobody presents a foreign tool_call as a peer's user turn,
because it can't be done validly.

**The execution-proxy contract changes the framing.** Per `04-tool-injection.md`, plexus tools are **injected
and executed server-side by the daemon**, not passed back to a client — the tool_use/tool_result cycle
completes *inside the acting seat's own turn* before anything crosses to the other seat. So the tool exchange
never *needs* to cross as a tool exchange; only the *outcome* crosses. That's the same discipline AutoGen and
CAMEL landed on, and it's structurally forced here anyway. Two options:

- **(A) Observed-outcome text (recommended for v1).** A seat's tool_use+tool_result stays inside *its own*
  assistant history (own-provider replay, own ids, own thinking preserved per §2b). To the *other* seat, the
  turn collapses to the final assistant `.text` — or, if we want the other seat to know a tool ran, a
  neutral **observed summary** folded into the `:user` message ("Ran the tests; 3 failed: ..."). Lossy but
  always valid, and it matches the ceiling every other framework hit. This is essentially what plexus does
  today, since `Dispatcher` canonicalizes to `.text` and a pure tool-only turn (empty text) already raises
  `DispatchError('blank text')`.
- **(B) Full execution-proxy per seat.** Each seat runs as a genuine execution-proxy conversation: its own
  `tool_use`/`tool_result` live as `assistant`/`tool` in *its* view, ids minted per seat, and **only
  cross-seat text is inverted**. This means plexus can no longer treat the transcript as a single flat text
  list — it needs a per-seat *private tail* (the seat's own tool cycle) plus the *shared* inverted history.
  More powerful (both sides really "have hands," per the vision), much more machinery.

**Hard sub-cases to design for regardless of A/B.**
- **Pure tool-only turn (no assistant text).** Inversion would yield an empty `:user` message. Need a text
  surrogate ("[ran `git log`]") or the loop must define what a tool-only turn *means* — dispatcher already
  rejects blank.
- **Interleaved thinking + tool_use in one assistant turn.** Stripping thinking is correct rendering *to the
  peer*; but replaying the seat's *own* tool-bearing turn to itself on Anthropic requires the thinking block
  preserved (§2b). The flat text transcript can't express this split — option (B) needs the structured turn.
- **Id/signature minting.** If tools ever cross the seam, canonical MUST regenerate `tool_call_id`s per
  participant and never forward a foreign provider's raw tool_call into another's history (the exact latent
  break in SK's broadcast and LangGraph's shared ids). The server-side execution model mostly sidesteps this
  by keeping calls out of the cross-seat channel.
- **`tool_use.input` must be a JSON object.** `args_as_object` coerces degraded output to `{}` rather than
  violate the wire contract (`anthropic_messages.rb`) — inherit that discipline anywhere we synthesize a call.

**Open questions.**
- Do we ship (A) and call it done for v1, accepting "both sides see outcomes but only the acting seat holds the
  hands," and treat (B) as the epic that fulfills the "real hands on BOTH sides, shared set" vision?
- If (B): is the per-seat private tool tail worth the loss of the single-flat-transcript property (which makes
  the scramble trivial)?

### 2d. N>2 attribution WITHOUT leaking that a counterpart is a model

**Example.** A 3-seat panel `L1 → L2 → L3 → L1 ...`. From L1's view both L2 and L3 invert to `:user`. Two
problems at once: (1) consecutive `:user` messages (alternation, §2e), and (2) L1 can no longer tell L2 apart
from L3 — the panel collapses into an undifferentiated "user."

**The name-field tension.** The obvious fix is the OpenAI `name` field — which is *exactly* how AutoGen
GroupChat (`message["name"] = speaker.name`) and LangGraph (`name=` on messages) do attribution. But that is
**precisely the leak plexus rejects**: a `name` on every turn tells the reader "there is another named agent
here," which nudges the model toward situational/eval awareness and the AI-to-AI mutual-agreement collapse
(`arXiv:2407.04694` situational awareness; `arXiv:2310.13548` sycophancy; `arXiv:2509.11035` multi-agent
conformity). So the tension is real and unavoidable: **distinguishable speakers vs. in-distribution
"just a user."**

**Creative approaches (ranked, all speculative until tested).**
- **(1) In-content neutral labels, human-plausible.** Fold attribution into the `:user` text as something a
  *human* transcript would actually contain — "A colleague pushed back:" / "Another reviewer said:" — never
  "L3 (an AI) said." This keeps a real user framing while preserving who-said-what. Risk: still a mild tell,
  and labels must be **deterministic and append-only** or they break the cacheable prefix (`caching hard
  cases`).
- **(2) Merge-all-others-since-my-last-turn into one `:user` block.** Solves alternation for free (§2e) but
  **destroys per-speaker identity** — the panel becomes "here's what the room said." Fine for consensus modes,
  bad for panel/tribunal where a seat needs to address a *specific* other. This is the honest "punt" AutoGen
  and LangGraph both take, just made explicit.
- **(3) [SPECULATIVE] Seat-scoped persona voices, not names.** Give each seat a stable *stylistic* frame in
  the merged block ("the skeptic," "the builder") so they're distinguishable-by-role without ever naming a
  model. Borrows from the "role asymmetry as a choice" panel idea in `06-orchestration-patterns.md`. Risk:
  personas move guardrail/moral behavior as a side effect (`arXiv:2507.22171`, `arXiv:2511.08565`) and can
  drift over long dialogues (`arXiv:2506.19352`) — a persona is not behavior-neutral.

**Tradeoffs.** Every attribution scheme is a spectrum between "the model can address specific others" and "the
model can't tell it's in a panel of machines." There is no free lunch; N>2 forces a *deliberate* choice here,
and it should be **per-mode** (consensus mode can merge; tribunal mode needs neutral labels).

**Open questions.**
- Is there a labeling scheme that a frontier model reads as a *normal multi-party human thread* (group chat,
  PR thread) rather than a panel of bots? Human group chats *do* have names — maybe the leak isn't the name
  itself but naming *models*; neutral human-ish handles might be in-distribution.
- Do we even need per-speaker identity for the flagship modes, or is "the room said X" enough for v1?

### 2e. Strict alternation / consecutive same-role after inversion — merge strategies

**Example.** After inversion (N>2, or a seat producing two turns in a row after a server tool round), L1's view
is `[user(seed), user(L2), user(L3)]` — consecutive `:user`, which Anthropic strict-alternation rejects with a
400. `Perspective`'s alternation "guarantee" is emergent from 2-seat/alternating only (`canonical invariants`).

**Creative approach.** An explicit, deterministic **coalescing pass** in `Perspective` (or a small
`Legion::Extensions::Llm::Plexus::Helpers::Alternation`-style helper) that, *after* role assignment,
concatenates consecutive same-role turns with a neutral separator into one message. Must be **deterministic and
append-only** to stay cache-stable (§2g) — a non-deterministic merge (timestamps, reordering) would break every
within-seat cache hit. This is where attribution (§2d) and merging interact: the separator is the natural place
to carry a neutral label, or not.

**Tradeoffs.** Merging is lossy for identity (§2d). It also interacts with tool turns (§2c) — you can't merge
across a tool boundary that must stay adjacent. And a leading non-user turn (first-message constraint: Anthropic
requires messages start with `:user`) must be guarded: initiator turn-1 is `[user(seed)]` (fine),
participant-2 turn-1 is `[user(t1)]` (fine), but a swap (§2f) or a non-initiator-at-turn-zero path could produce
an assistant-first history that must be caught (`canonical invariants: hard cases`).

**Open questions.**
- Neutral separator text — what's a separator that reads as natural human input and stays cache-stable?
- Should coalescing live in `Perspective` (render-time, per seat) or be a provider-step concern? Lean:
  `Perspective`, because canonical validates nothing and the provider translators shouldn't have to guess
  plexus's intent.

### 2f. The CHICKEN SCRAMBLE — wholesale authorship rewrite

**Example (from `06-orchestration-patterns.md`).** After `L1 → L2 → L1 → L2`, at the scramble point invert
their messages so each is now arguing the opposite side, and **the stuff the *other* model said, they now
think *they* said.** Each keeps defending the stance it was just attacking; neither notices, because neither has
special knowledge it's in a loop.

**Why the single-canonical-transcript design makes this clean.** This is the *payoff* of plexus keeping one
authoritative transcript and re-rendering per seat rather than persisting N per-counterpart copies (contrast
AutoGen's `_oai_messages`, where a scramble would be a memory rewrite across every stored copy). A scramble is
just **a change in the producer→seat mapping used at render time.** Concretely: swap the `producer` attribution
(or, equivalently, swap which participant id each seat is treated as) and re-render each seat's full view from
the transcript. Because role is assigned at render time from producer identity, flipping authorship *is* the
scramble — no in-place edit of stored turns.

**The trap.** A naive *append* after the swap leaves two consecutive same-role turns or an assistant-first
history (`canonical invariants: hard case`). The scramble MUST be a **full re-render of the canonical transcript
from each seat's NEW perspective** (seed still first `:user`), not an in-place patch of the tail. That's cheap
here precisely because re-render-from-scratch is already the per-turn model. The coalescing pass (§2e) and the
first-message guard both apply post-swap.

**Thinking interaction.** If own-thinking is kept (§2b), a scramble is now a cross-provider boundary for that
thinking (L1's signed thinking would render into L2's view) → it must be stripped at the swap. This is a
concrete argument for keeping the transcript text-only, or at least for stripping all thinking at any
authorship-rewrite boundary.

**Tradeoffs.** The scramble is a controlled perturbation (positional disagreement vs. robust conclusion — see
`06`), and its cleanliness is a *direct dividend* of the single-transcript choice. The cost is that anything we
add to a turn that is provider-bound (thinking signatures, tool ids) has to be scrub-able at the swap boundary.

**Open questions.**
- Is the scramble a pure authorship swap (relabel producers) or does it also swap the *system baseline* stance
  per seat? In adversarial mode both seats share a symmetric baseline, so relabeling producers may suffice — but
  if modes ever become per-seat, the scramble has to decide whether stance travels with the seat or the chair.
- Does the seed's authorship get scrambled too, or is the seed a fixed anchor? (Lean: seed is a fixed anchor —
  it's the human's, not a seat's, and moving it breaks the first-`:user` prefix + cache.)

### 2g. Prompt caching + cost under full per-turn re-render

**Example.** A 200-turn adversarial loop. Each turn plexus re-renders the *entire* history for the active seat
and dispatches it fresh. Does re-rendering blow up cost, and does role inversion defeat the provider prefix
cache?

**The good news.** Role inversion does **not** defeat prefix caching in the current design. The append-only
immutable `Transcript` + deterministic producer→role mapping mean a given seat's rendered message list grows
*append-only* and its prefix is **byte-identical turn-over-turn** — exactly the shape Anthropic ephemeral
`cache_control` and legion-llm's incremental breakpoint logic reward (`caching synthesis`;
`Legion::LLM::Inference::Steps::PromptCache`). The classic "flipped roles kill the cache" fear does not bite,
because each seat pins its own provider/model, so **cross-seat cache sharing was never possible** — only
*within-seat* amortization matters, and that's preserved. **Protect this property:** any per-turn nondeterminism
in the prefix (timestamps, reordering, re-summarizing older turns, a non-deterministic system baseline, or a
non-deterministic §2d/§2e merge) breaks within-seat cache hits.

**The real cost driver is not the flip — it's unbounded full re-render.** Input tokens grow ~O(T²/N) per seat
(full history every turn). Prefix caching cuts the *price* of the repeated prefix (cache read ~0.1×, write
~1.25×) but does nothing for the context-window *limit* (`caching implications`). Two concrete hazards:
- **Executor compaction diverges the prompt from the transcript.** Today plexus relies on
  `Legion::LLM::Inference::Executor::ContextWindow` to fit the request; once tokens cross the threshold it
  compacts/halves *fresh each turn on the role-inverted list*, which mutates the previously-stable cached prefix
  (cache invalidated from the compaction point) and means what the model sees ≠ `transcript.turns`
  (`caching hard case`). **Fix direction: move compaction ownership into plexus, applied once on the canonical
  transcript and frozen into history**, so every seat's prefix stays stable and cacheable and
  `transcript == prompt`.
- **The curator is unsafe on inverted views.** The fresh-per-turn `conversation_id` already bypasses
  `Legion::LLM::Context::Curator` entirely (it's `conversation_id`-scoped). Good — because the curator's
  heuristics are *role-framing-dependent*: it counts `role == 'user'` to size the preserve window (under
  inversion every non-self seat is "user," so the axis is wrong), `resolved_exchange?` wants
  `first == user && last == assistant`, and curated-summary keys include `role` (the same canonical turn under
  two seats' inverted roles hashes to two different keys → cross-seat reuse silently misses)
  (`Legion::LLM::Context::Curator`). **Rule: never point the curator at per-seat rendered views.** If curation
  is wanted, curate the **canonical producer-labeled transcript ONCE** (role-neutral) and invert as the *last*
  render step, reusing only role-independent transforms (dedup, fold on producer labels, distill tool results).

**TTL / threshold caveats.** Caching only injects `cache_control` above a size threshold
(default ~1024 tokens ≈ 4096 chars of system) and within the ephemeral TTL (default 5 min). Short plexus
sessions never cache; and with many seats or slow turns, the gap between a single seat's *consecutive* turns can
exceed 5 min → cold prefill despite a stable prefix (`caching hard cases`). Consider the 1-hour extended cache
scope for slow/wide loops, and consider lowering `min_tokens` or forcing a breakpoint for long plexus
transcripts.

**Don't over-invest in incremental rendering.** Appending a delta instead of rebuilding saves negligible CPU
and *zero* provider cost — the only lever on provider token cost is prefix-cache stability, which the current
immutable-transcript design already enables. Invest in **cache-stability + plexus-owned compaction**, not
incremental rendering (`caching implications`).

**Open questions.**
- Should plexus own compaction now (before it silently bites a long run), or wait until a real long-horizon
  session forces it?
- Add a pipeline flag (`render_authoritative: do-not-inject-history`) + a **stable per-seat `conversation_id`**
  to resolve the STATELESSNESS ASSUMPTION note in `Dispatcher` without double-counting context — worth it, or
  does fresh-per-turn stay the simplest correct thing?

---

## 3. Creative options worth prototyping (ranked)

Ranked by signal-per-effort. All are cheap to try relative to their information value.

1. **Observed-outcome tool rendering (§2c option A).** Highest priority: it's the smallest step that makes
   tools *usable* on both sides (both see outcomes) while staying wire-valid, and it's the ceiling every other
   framework already validated. Unblocks the tool-injection vision without the per-seat-private-tail machinery.
2. **Deterministic coalescing pass for consecutive same-role (§2e).** Prerequisite for N>2 *and* for a robust
   scramble. Small, self-contained, testable offline against the Anthropic alternation rule. Do this before
   N>2 lands.
3. **Structured-turn transcript (§2a), String fast-path preserved.** Enabling change for §2b, §2c-B, and media.
   Medium effort, but everything structured depends on it. Keep text sessions byte-identical to today.
4. **Neutral in-content attribution for N>2 (§2d option 1), per-mode.** Prototype against the "does the model
   read this as a human group thread?" question. Cheap to A/B: run the same 3-seat panel with (merge-all) vs.
   (neutral labels) and eyeball for meta-leak / mutual-agreement collapse.
5. **[SPECULATIVE] Own-thinking replay toggle (§2b).** Once §2a lands, a per-mode boolean: does a seat seeing
   its own prior signed thinking change convergence in adversarial mode? Pure experiment, low stakes, high
   curiosity value.
6. **[SPECULATIVE] Full execution-proxy per seat (§2c option B).** The big one — real hands on both sides with
   private tool tails. High effort; only after (1) proves the outcome-text ceiling is actually limiting.

---

## 4. Phased plan (cheap/high-signal first)

The ordering is chosen so each phase de-risks the next and the cheapest experiments come first. Every phase
should follow the N×N discipline: capture live evidence → encode as a failing offline spec (matrix/conformance)
→ fix at the boundary → sibling check → one restart+run. Offline specs first; live e2e is confirmation, never
the debugger.

**Phase 0 — harden the MVP box (guards only, no new capability).**
- Guard the non-initiator-at-turn-zero / assistant-first-history case in `Perspective` (§1.2, §2e) — make the
  precondition explicit instead of relying on `Converse` ordering.
- Add offline specs asserting the current 2-seat text invariants (start-with-user, alternation, seed-only-for-
  initiator, cache-prefix byte-stability turn-over-turn) so later phases can't silently regress them.

**Phase 1 — coalescing pass (§2e).**
- Deterministic merge of consecutive same-role turns, cache-stable, guarded first-message. Unblocks N>2 and the
  scramble. Offline spec against Anthropic alternation.

**Phase 2 — N>2 attribution (§2d).**
- Ship merge-all-others (option 2) as the safe default *and* per-mode neutral labels (option 1). A/B for
  meta-leak and premature-consensus (`arXiv:2310.13548`, `arXiv:2509.11035`, `arXiv:2505.23840`). This is where
  the "distinguishable vs in-distribution" question gets its first real data.

**Phase 3 — structured-turn transcript (§2a).**
- Promote `Transcript` `Turn.content` to String-or-`ContentBlock[]`, String fast-path preserved. Enabling
  change; no user-visible behavior shift for text sessions.

**Phase 4 — thinking rule (§2b).**
- Implement the own-vs-other / same-vs-cross-provider strip rule on structured turns. Ship "strip all thinking
  at any cross-seat or authorship-rewrite boundary" first (safe, = today's behavior), then add the optional
  own-thinking replay toggle as an experiment.

**Phase 5 — plexus-owned compaction + cache hardening (§2g).**
- Move compaction onto the canonical transcript, applied once and frozen, so `transcript == prompt` and the
  prefix stays cacheable at long horizons. Decide the stable-per-seat-`conversation_id` + `render_authoritative`
  flag question. Do this *before* the first real long-horizon session, not after it bites.

**Phase 6 — tools, observed-outcome (§2c option A).**
- Both sides see tool *outcomes* as neutral observed text; acting seat holds the hands (own tool cycle inside
  its own turn per the execution-proxy contract). Regenerate/never-forward foreign ids. This is the first phase
  that touches the ledger-adjacent tool path — double-pass any emission change (ledger is compliance-critical).

**Phase 7 — chicken scramble (§2f).**
- Authorship-swap as a full re-render (relabel producers, re-render each seat), coalescing + first-message guard
  + strip-thinking-at-boundary all reused from earlier phases. Cheap once Phases 1/3/4 exist.

**Phase 8 — [SPECULATIVE] full execution-proxy per seat (§2c option B).**
- Per-seat private tool tail + shared inverted history. Only if Phase 6's outcome-text ceiling proves limiting.
  This is the "real hands on BOTH sides, shared set" endgame from the vision.

---

## 5. Open questions / things to verify

- **STATELESSNESS ASSUMPTION.** `Dispatcher`'s fresh-per-turn `conversation_id` relies on the pipeline treating
  an unknown `conversation_id` as empty history. Verify against the in-flight SSOT v3 router — if a future
  change pre-seeds by `conversation_id`, inverted context double-counts. (Flagged OPEN in `Dispatcher`.)
- **Provider ordering contract coverage.** Canonical validates *nothing* about ordering
  (`lex-llm canonical/message.rb`); the real rules live in each provider translator (Anthropic strictest).
  Confirm the exact set (start-with-user, strict alternate, tool_result adjacency, tool_use.input-must-be-object)
  against the current Anthropic/OpenAI-Responses translators before building the coalescing pass, and encode
  them as matrix-harness assertions.
- **Content-level identity leak.** Role/name inversion does *not* sanitize *content*: a model may self-identify
  ("as an AI I…"), name itself, or a tool result may echo the other model's name. The "neither told it's an AI"
  guarantee is only as strong as the content flowing through (`framework hard case`). Decide whether any content
  scrubbing is in scope — and note that scrubbing risks its own OOD tells.
- **System-prompt bleed.** Ensure a peer's system baseline / mode framing is never captured into transcript
  turns (only `.text` enters). The symmetric baseline is currently system-field-only, which is correct — keep it
  that way through the structured-turn change.
- **Does withholding "you're talking to an AI" actually keep the loop in-distribution?** Capable models have
  measurable situational awareness and may infer the meta-context anyway (`arXiv:2407.04694`). The mitigation is
  not just withholding but *in-distribution presentation* — realistic formatting, a plausible goal, human-like
  friction — so that even if a seat suspects, the path of least resistance is to behave like a real user
  (`arXiv:2309.13233`). Verify empirically per mode; watch for assistant-voice bleed ("How can I help you?"),
  premature agreement, and the low-entropy collapse basin (`arXiv:2405.20253`, `arXiv:2310.13548`,
  `arXiv:2604.26206`). A DuetSim-style verifier/regenerate pass (`arXiv:2405.13028`) may be needed to reject
  turns with assistant tells or meta-leaks — **open whether that belongs in plexus or is a mode concern.**
- **Mode baseline audit.** Confirm no mode text in settings (`extensions.llm.plexus.modes.*`) or in
  `Legion::Extensions::Llm::Plexus::Helpers::Modes::DEFAULTS` ever names or describes "the other model" — the
  differentiator is that the baseline frames *stance only*, never identity.
- **Weak-model / long-loop stability.** Self-play destabilizes with iteration and only strong models self-play
  well (`arXiv:2305.10142`); reasoning models resist sycophancy (`arXiv:2505.23840`). Verify seat model-class
  guidance (prefer stronger/reasoning models on the driving seat; keep loops bounded — `Converse` already caps
  `max_turns`).

---

### The single most important open question

**Do we ship the observed-outcome tool model (§2c option A) as v1 — "both sides see tool *outcomes*, but only
the acting seat holds the hands" — or do we commit to the full per-seat execution-proxy (§2c option B), "real
hands on BOTH sides over a shared set," which is the load-bearing vision claim but forfeits the single-flat-
transcript property that makes the chicken scramble trivial?** Everything structural (transcript shape, thinking
rule, scramble mechanics, caching) tilts one way or the other based on this answer, so it should be decided
before Phase 3.
