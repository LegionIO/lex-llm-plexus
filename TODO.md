# lex-llm-plexus — Build Plan (Epics → Stories → Tasks)

## Local implementation status — 0.9.0

The [README](README.md) describes the working LEX, registration requirements and verified
host revision. The original planning notes below predate the native task implementation.
Follow the public runner contracts and framework standards when extending this version.

- [x] Synchronous default with inline shared review, complete results and no task database.
- [x] Native Converse, Deathmatch and Turn subscriptions with Tasker, Conditioner and Transformer.
- [x] Role inversion, labeled panels, model substitutions and shared-prefix comparisons.
- [x] Task-backed public transcript, paged history and per-turn route evidence.
- [x] Host-managed tool execution, bounded observation sharing and nested shared review.
- [x] Native discovery of all six Plexus tools and standalone review from an ordinary chat.
- [x] Direct and Fleet routing with model-visible guidance and per-review selection.
- [ ] Evaluate mandatory route inheritance from a Fleet parent to its child reviews.
- [x] Lite integration, stock API requests and a disposable RabbitMQ discovery test.
- [ ] Confirm automatic batch registration and pooled Lite startup on a compatible host release.
- [ ] Exercise live provider families and model context limits.
- [ ] Evaluate semantic narrowing, independent scoring and history retention policies.

## Original scaffold plan (historical)

> **Epic 1 is the MVP**: two LLMs go back and forth for N turns (10 in the example), through canonical
> role inversion, human at the endpoints. Written for **parallel-agent fan-out** — pin §Contracts +
> §File Layout first, then each story is independently implementable.

---

## KEY ARCHITECTURE DECISION — code-to-code (in-process), working in canonical

plexus does **NOT** call the HTTP API. It runs inside the daemon and drives the pipeline
**module-to-module**, replicating what the `/v1/messages` route does minus the Sinatra layer
(traced in `legion-llm/lib/legion/llm/api/namespaces/anthropic/messages.rb` + `api/debug_formats.rb`):

```
Perspective.render → { system:, messages: }          (role-inverted; plain-hash messages)
  → Inference::Request.build(messages:, system:, routing:{provider,model,instance}, tokens:, generation:, caller:)
  → Inference::Executor.new(req).call                 → Inference::Response
  → API::DebugFormats.canonicalize_response(resp)     → Canonical::Response → .text   (== X-Legion-Format: canonical)
```

- No HTTP/loopback. Pure in-process `Legion::LLM::*` calls.
- Uniform canonical shape (`.text/.stop_reason/.usage/.model`) via `DebugFormats.canonicalize_response`.
- Participant model/provider pinned via `Inference::Request.routing` (not a header).
- The **only** file touching `legion-llm` internals is `helpers/dispatcher.rb`, behind an **injectable
  executor seam**, so the in-flight SSOT v3 router changes have a one-file blast radius.
- **Statelessness:** plexus owns the transcript and re-renders every turn. Dispatch must not let the
  pipeline inject stored history — use a fresh ephemeral `conversation_id` per turn (VERIFY).

---

## FILE LAYOUT (standard lex — MANDATORY)

Do NOT dump flat files. Use the standard extension structure:

```
lib/legion/extensions/llm/plexus.rb              # entry: requires all files + default_settings   [exists]
lib/legion/extensions/llm/plexus/
├── version.rb                                   # [exists]
├── errors.rb                                    # Plexus::Error / DispatchError / InvalidSessionError
├── participant.rb                               # Plexus::Participant  (Data.define)
├── session.rb                                   # Plexus::Session      (Data.define + .build)
├── result.rb                                    # Plexus::Result       (Data.define + #to_h)
├── transcript.rb                                # Plexus::Transcript   (class)
├── helpers/
│   ├── modes.rb                                 # Plexus::Helpers::Modes
│   ├── perspective.rb                           # Plexus::Helpers::Perspective
│   └── dispatcher.rb                            # Plexus::Helpers::Dispatcher
└── runners/
    └── converse.rb                              # Plexus::Runners::Converse  (owns the turn loop)
# actors/ — none for MVP. The runner auto-gets a Subscription actor via meta-actor generation;
#           explicit actors arrive with Epic 2/3 (e.g. the deathmatch tool).
```
Specs mirror the tree under `spec/legion/extensions/llm/plexus/{,helpers/,runners/}`.

Value objects live top-level (like `lex-llm-vllm`'s top-level `provider.rb`/`translator.rb`). Internal
machinery lives in `helpers/`. The public surface lives in `runners/`. The **runner owns
orchestration** (per house rule "runners orchestrate; helpers do one thing") — there is no separate
Orchestrator file; the turn loop lives inside `Runners::Converse`.

---

## MVP acceptance (Epic 1 "done")

- [ ] `Legion::Extensions::Llm::Plexus::Runners::Converse.converse(seed:, participants:, mode:, max_turns: 10)`
      runs **exactly 10 turns**, `L1 → L2 → L1 → …`, returns a Hash with the transcript.
- [ ] Each model sees the OTHER's turns as `role: :user`, its OWN as `role: :assistant` — neither told
      it's talking to a model.
- [ ] Thinking never crosses (only `Canonical::Response.text` enters the transcript).
- [ ] Each turn = one in-process `Inference::Executor.new(req).call` → `DebugFormats.canonicalize_response`.
- [ ] Full suite green + `rubocop` 0 offenses.
- [ ] Verified offline by **stubbing the executor seam** — no live provider in the suite. Live run is
      human-run.

In scope: 2 participants, fixed-length round-robin, role inversion, symmetric mode baseline, seed,
in-process dispatch, text-only turns (NO tools), Hash result. Out of scope (Epic 2+): tools, deathmatch,
nesting, scramble, N>2, model-swap, ambient trigger, fork/judge, ledger, distillation, streaming.

---

## Contracts (PIN — implement against these exactly)

### Data shapes
```ruby
Turn = { producer: Symbol, content: String, index: Integer, usage: Hash }
Participant = Data.define(:id, :model, :provider, :instance, :system_baseline)
Session = Data.define(:id, :participants, :mode, :seed, :max_turns, :metadata)   # participants[0] = initiator
Result = Data.define(:session_id, :mode, :turns, :transcript, :usage, :status)   # status: :completed | :error
```

### `Plexus::Helpers::Modes` (`helpers/modes.rb`, module_function)
- `MODES = %i[adversarial find_a_solution agreement].freeze`
- `baseline_for(mode:, seed:) -> String` — SYMMETRIC system baseline = mode instruction + task(seed).
  Default `:find_a_solution` MUST include "don't just agree — pressure-test". Text from
  `Legion::Settings[:extensions][:llm][:plexus][:modes][mode]` (use `.dig`) with a frozen constant
  fallback. Unknown mode → `Plexus::InvalidSessionError`.

### `Plexus::Helpers::Perspective` (`helpers/perspective.rb`, module_function) — role-inversion translator
- `render(transcript:, participant:, session:) -> { system:, messages: [{role:, content:}] }`
- `system = Plexus::Helpers::Modes.baseline_for(mode: session.mode, seed: session.seed)`.
- Initiator (`session.participants.first`) → `messages` begins `{role: :user, content: session.seed}`.
- Walk `transcript.turns`: `producer == participant.id` → `{role: :assistant, content:}`, else
  `{role: :user, content:}`.
- Text only (no thinking). `messages` starts with `:user` and strictly alternates.

### `Plexus::Helpers::Dispatcher` (`helpers/dispatcher.rb`, module_function) — IN-PROCESS; only file touching legion-llm
- `dispatch(participant:, request:, session:) -> { content:, stop_reason:, usage:, model:, raw: }`
- Build `Legion::LLM::Inference::Request.build(messages: request[:messages], system: request[:system],
  routing: {provider:, model:, instance:}.compact, tokens: {max: max_tokens}, generation: {temperature:},
  tools: nil, caller: plexus_caller_hash(session), conversation_id: <fresh ephemeral>)`.
- Run via INJECTABLE seam `executor_runner` (default
  `->(r){ Legion::LLM::Inference::Executor.new(r).call }`, overridable so specs inject a fake) →
  `Legion::LLM::API::DebugFormats.canonicalize_response(resp)` → return `.text/.stop_reason/
  (.usage&.to_h || {})/.model` + `raw`.
- `max_tokens`/`temperature` from settings w/ constant fallback. Blank text / error →
  `handle_exception(level: :warn, operation: 'llm.plexus.dispatch')` then raise `Plexus::DispatchError`.

### `Plexus::Transcript` (`transcript.rb`, class)
- `new(seed:)`; `append(producer:, content:, usage: {}) -> Turn` (0-based `:index`); `turns`/`size`/
  `last_producer`/`to_a`.

### `Plexus::Runners::Converse` (`runners/converse.rb`) — public LegionIO surface, owns the loop, returns a Hash
- `converse(seed:, participants:, mode: nil, max_turns: nil, **) -> Hash`
  (`participants` input: `Array<{id:, model:, provider:, instance?}>`).
- Build `Session` (defaults from settings). Bounded loop `session.max_turns.times do |i|` (**no `loop do`**):
  `participant = session.participants[i % size]` → `req = Helpers::Perspective.render(...)` →
  `res = Helpers::Dispatcher.dispatch(...)` → `transcript.append(...)`; aggregate usage.
- Rescue `Plexus::DispatchError` → stop, `status: :error` + partial transcript; else `:completed`.
- Return `Result#to_h`: `{ status:, mode:, turns:, transcript: [Turn...], usage:, participants: [ids] }`.
- `extend self`; include `Legion::Logging::Helper` (+ `Legion::Extensions::Helpers::Lex` if defined).

### Errors (`errors.rb`)
`Plexus::Error < StandardError`; `DispatchError < Error`; `InvalidSessionError < Error`.

---

## Cross-cutting rules (EVERY agent — see docs/legionio-standards.md)
- Fully-qualified Legion constants across boundaries; `Legion::JSON` only (symbol keys); never bare `::JSON`.
- Every `rescue` → `handle_exception(e, level:, operation:)`; never silent; never `:debug` on an exception.
- `include`/`extend Legion::Logging::Helper`; `log.*` shaped `[llm][plexus][component] action=verb key=val`.
- kwargs-only public methods, trailing `**`; required = plain kwarg; no `_foo:` / `**_rest`.
- Bounded iteration only; no `retry`/`redo` in bounded blocks. `::Data.define` (inside module Legion).
- Tunables in `plexus.rb default_settings` — no inline `|| literal`. Runner returns a **Hash**. No specs in `lib/`.
- No company/personal identifiers (`l1`/`l2`, `user@example.com`). Thinking never crosses (Perspective; text-only transcript).
- Per file: `ruby -c` (syntax) + `rubocop` 0 offenses (if bundle available). **Never** a live provider — stub the executor seam.

---

# EPIC 1 — MVP stories

- [ ] **1.1 Types & errors** — `errors.rb`, `participant.rb`, `session.rb` (+ `Session.build` validation →
      `InvalidSessionError`), `result.rb` (+ `#to_h`). Specs each.
- [ ] **1.2 `helpers/modes.rb`** — `MODES` + `baseline_for`; settings-with-constant-fallback; unknown → error. Spec.
- [ ] **1.3 `transcript.rb`** — class per contract; 0-based index. Spec.
- [ ] **1.4 `helpers/dispatcher.rb`** — in-process build→executor(seam)→canonicalize; injectable; caller hash;
      verify statelessness. Spec injects a fake executor_runner (no live provider).
- [ ] **1.5 `helpers/perspective.rb`** — role-inversion render per contract. Table-driven spec (turns 1–4):
      initiator t1 → `[user(seed)]`; p2 t1 (`[t1@l1]`) → `[user(t1)]`; initiator t2 (`[t1@l1,t2@l2]`) →
      `[user(seed), assistant(t1), user(t2)]`; strict alternation; own→assistant/other→user; no thinking.
- [ ] **1.6 `runners/converse.rb`** — owns the bounded turn loop (round-robin, render→dispatch→append,
      usage aggregate, DispatchError→:error+partial), returns `Result#to_h`. Spec stubs `Helpers::Dispatcher`;
      asserts N turns, `l1/l2` alternation, `:completed`/`:error`.
- [ ] **1.7 Wiring + settings** — edit `plexus.rb` to require all files + expand `default_settings`
      (`enabled:false, default_mode: :find_a_solution, max_turns: 10, temperature: 0, max_tokens: 1024,
      modes: {…}`). Edit `spec/spec_helper.rb` to also `require 'legion/llm'` (guarded) so
      `Inference::Executor`/`API::DebugFormats` exist to stub.
- [ ] **1.8 10-turn acceptance** — `spec/support/plexus_stubs.rb` (deterministic fake executor seam) +
      `spec/legion/extensions/llm/plexus/runners/converse_ten_turn_spec.rb`: 2 models × 10 turns, assert
      10 turns, producer alternation, role inversion visible in the rendered messages, text-only.
      *(human-run: a live 10-turn run in a running daemon — never from an agent.)*

## Agent fan-out (waves; one-writer-per-file)
- **Wave A (parallel):** 1.1 types · 1.2 modes · 1.3 transcript · 1.4 dispatcher
- **Wave B:** 1.5 perspective *(reads Wave A files)*
- **Wave C:** 1.6 runner *(reads Perspective/Dispatcher/Transcript/Session/Result)*
- **Wave D:** 1.7 wiring + 1.8 acceptance *(one integrator; reads everything)*

---

# EPIC 2+ — Post-MVP backlog (design in docs/llm_chicken-scramble/)

- **Epic 2 — patterns:** N>2 panels (`turn ≠ model`), model-swap, periodic lineage shake-up, chicken
  scramble, natural-stop detection.
- **Epic 3 — tools + A2A-Deathmatch:** pass LegionIO tool defs into `Inference::Request` (both sides get
  server-executed tools); `runners/deathmatch.rb` as a callable tool (delegate-instead-of-guess); hidden
  role-inverted sub-loop; nesting (narrowed prompt, depth/budget caps); consensus/termination oracle. First
  `actors/` land here.
- **Epic 4 — fork/judge:** fan-out a turn; judge (conditioner) + summarize (transformer) + feed back (chain).
- **Epic 5 — triggering:** ambient auto-trigger via `Legion::LLM::Hooks` (only core-daemon seam); API/streaming.
- **Epic 6 — data engine:** emit trajectories to `lex-llm-ledger`; capability-archaeology tagging; distillation export.
- **Epic 7 — governance/hardening:** budget/depth caps + tool sandboxing for nested loops; calibration signal;
  mid-stream failover; self-generated harder-test eval; streaming turns.
