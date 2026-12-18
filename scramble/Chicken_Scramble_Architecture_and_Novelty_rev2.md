# Chicken Scramble
## `L1^N ↔ L2^N` — Cross-Lineage Experimental Orchestration (rev2)

> **Status:** rev2 — architecture / research-thesis / engineering design. The novelty claims
> below are **candidate differentiators and public-prior-art gap hypotheses**, not a legal
> patentability opinion.
>
> **Audience:** Matt, and his implementing agents (claude / codex / legionio workers). This is
> the internal doc: codenames are deliberate, internals are named, and decisions carry
> receipts. The external-facing statement of the research program is the whitepaper
> (`docs/llm_chicken-scramble/whitepaper-cross-model-variability-DRAFT-rev2.md`), which uses
> neutral terminology — the mapping is in §6.4.
>
> **What changed in rev2 (2026-08-14).** Three external review passes (a frontier model
> auditing the rev1 doc, then the substrate sources, then the whitepaper) produced a gap list.
> rev2 closes it: every gap now has a home (§0.1), every load-bearing fact about our own code
> is verified with a receipt (§0.2), the experimental semantics are specified with kill
> criteria (§4), the novelty claim is re-scoped against *verified* public prior art (§6), and
> every open engineering decision is recorded with its rationale (§7).
>
> **Scope:** the orchestration runtime and its experimental semantics. The role-inversion
> translator's wire-contract detail lives in the sibling
> [`role-inversion-design.md`](role-inversion-design.md); the vision story lives in the
> numbered docs `01`–`15` in `docs/llm_chicken-scramble/`.

---

# 0. Rev2 State of the World

## 0.1 Gap closure map

| Gap (source) | Closed in |
|---|---|
| No hypothesis, no metric, no kill criterion (P1) | §4.0 (hypothesis map), §4.1 (three first experiments, each with a kill criterion) |
| Compute-matched control missing (P1) | §4.2 (four-arm matched-compute, ledger-verified) |
| Judge is an uncalibrated instrument (P1) | §4.4 (deterministic GT first; judge–human agreement holdout) |
| Deception treatments are confound bundles (P1) | §4.3 (single-variable rule, sham, manipulation checks, the 2×2, truthful H4 form) |
| No statistics anywhere (P1) | §4.5 (K, CIs, MDE, multiplicity, scoping) |
| No termination theory (P1) | §4.6 (convergence definition, collapse detection, fixed-N) |
| Concealment degrades → confound (P1) | §4.7 (detection probe, covariate, durability) |
| Novelty framing weak / no citations (P1) | §6 (re-scoped against verified prior art; whitepaper carries the citations) |
| Canonical `Message` can't express perceived identity (P2) | §7 D1 (verified asymmetry; decision: metadata fallback yes, perceived-identity field no — wrong layer) |
| Curator is an uncontrolled variable in the experimental path (P2) | §4.8 (verified: off by construction; now a declared control + recorded treatment) |
| `to_provider_hash` drops tool_calls — on the path? (P2) | §7 D3 (verified: inert helper, zero non-spec callers; provider path renders via translators) |
| Experiment traffic can trip production circuit breakers (P2) | §4.9 (isolation: lanes / credentials / ledger namespace) |
| Provenance / IP unclear before novelty talk (P2) | §6.5 (decision gates; publication fork) |
| Lu2025 axis mismatch: parameter count, not inference budget (P3) | whitepaper §2 H2a, §4.5 (co-failure bound stated as definitional); §4.2 here cites Lu only for what it establishes |
| Novelty accounting: nine sub-claims read as equally new (P3) | whitepaper §2 ([REPLICATION]/[EXTENSION]/[NOVEL] tags); §6.2 here (unclaimed surface, verified) |
| H3b underpowered by construction (n = #models) (P3) | whitepaper §2 H3b (descriptive at release 1; confirmatory needs n ≥ 10) |
| Seed isn't a cross-provider control (P3) | whitepaper §4.1 (per-provider exposure named; absence = measured condition) |
| Batch-invariance REFUTE unrunnable on closed models (P3) | whitepaper §4.1 (open-weight calibration as prior; stated assumption) |
| Anonymization = validity contradiction (P3) | whitepaper §4.7 (naming commitment; neutrality = non-ranking) |
| Undisclosed interaction protocol → H2b unfalsifiable (P3) | whitepaper §4.3 (IDPP fully specified behaviorally); §7 D5 (disclosure level is a gated decision, not a wording choice) |
| Sanitization deleted the perceived-identity novelty (P3) | whitepaper H4 (truthful announced-substitution factorial); §4.3 here (deceptive cells = internal-only) |

## 0.2 Verified facts about our own stack (with receipts, checked 2026-08-14)

These are load-bearing for the design and were verified against source in this pass, not
carried on trust from the vision docs:

1. **The canonical contract is pinned and enforced.** `lex-llm`
   `lib/legion/extensions/llm/canonical.rb`: `CONTRACT_VERSION = '1.0.0'`; provider
   registration **refuses gems built against a mismatched version (G7)**; Amendment A —
   immutable `Data.define` types, strict factories, enum validation, unknown keys →
   metadata. Ten types: Thinking, Usage, Params, ContentBlock, ToolDefinition, ToolCall,
   Message, Request, Response, Chunk. The header states it is "the single contract between
   client translators and provider translators" for the N×N routing architecture.
2. **Role is a first-class, remappable canonical field.** `canonical/message.rb:19`:
   `ROLES = %i[system user assistant tool]`; `from_hash` normalizes role to symbol and parses
   content blocks (lines 56–97); `to_provider_hash` renders `{role, content}` (141–143). The
   inversion is a role transform on an immutable struct — no per-provider code in the path.
3. **The Amendment A rule is implemented inconsistently across types (asymmetry, real):**
   `Request.from_hash` routes unknown keys into `metadata` (`canonical/request.rb:65–72`);
   `Message` has **no** metadata field and ends `from_hash` in `build(**h)` against fixed
   keywords — unknown key → `ArgumentError`; `Params.from_hash` **silently discards**
   unknowns via `slice` (`canonical/params.rb:33`, marked intentional in a comment).
   Consequence: `Message` currently violates the rule its own file header promises. → §7 D1.
4. **`Message#to_provider_hash` is inert.** Grep across the monorepo: zero non-spec callers
   (the only other `to_provider_hash` is a different method on the different class
   `Legion::LLM::Types::Message`). The provider path renders through the provider
   translators, which is why production tool execution works. → §7 D3.
5. **The curator is `conversation_id`-scoped.** `legion-llm`
   `lib/legion/llm/context/curator.rb:22` (`initialize(conversation_id:)`), instantiated
   per-request at `inference/executor.rb:352` and `:1124` with the request's `conversation_id`.
   The plexus `Dispatcher` dispatches with a **fresh ephemeral `conversation_id` every turn**
   (`role-inversion-design.md` §1.1). Fresh id ⇒ no stored/curated state ⇒ **curation is a
   no-op by construction** in the current loop. Caveat: this rests on the statelessness
   assumption (unknown `conversation_id` → empty history), flagged OPEN in
   `role-inversion-design.md` §5 pending the SSOT v3 router. → §4.8.
6. **The validator's multi-model review is real and specified.**
   `extensions-code/lex-validator/lib/legion/extensions/validator/helpers/review_orchestrator.rb`:
   k parallel `Concurrent::Future` reviewers; intent-rotated capability per reviewer index
   (basic/moderate/reasoning — drives router model diversity); **upstream pipeline models
   excluded** from the review pool (`build_upstream_exclusion` — cross-lineage by
   construction); unanimity gate (all approve or reject); fail-closed on error/timeout;
   schema-constrained JSON verdict; `tools: []`. → §4.1 X1.
7. **The chicken-scramble doc set is not public.** In the public `LegionIO/docs` repo,
   `git ls-files llm_chicken-scramble` → 0 tracked files; `git status` → `?? llm_chicken-
   scramble/` (untracked, local-only). The whitepaper draft and all treatment-design docs
   exist only on this machine. → §6.2, §6.5.
8. **The router's circuit breaker is shared state.** Defaults: 300s window / 3 failures /
   60s cooldown (verified in `legion-llm` `router/health_tracker.rb` via the public audit
   index). Experiment traffic on production lanes can trip production routing. → §4.9.
9. **External anchors re-verified 2026-08-14.** Lu2025 (arXiv:2512.23340) abstract: power
   law "with respect to the total parameter count," oracle = per-sample cross-entropy min
   loss, heterogeneous > homogeneous — **no inference-compute axis, no interaction
   protocol**. Li2025Rethink (arXiv:2502.00674) abstract: Self-MoA (single-model self-
   aggregation) beats standard MoA (interacting layered mixing) in a large number of
   scenarios (+6.6% AlpacaEval 2.0, +3.8% average); mixing often lowers average quality.
   Consequences: the whitepaper's H2a no longer borrows Lu's authority on the compute axis,
   the co-failure bound is stated as definitional, and H2b is framed as a predicted regime
   reversal **against** the one existing data point — which went the other way. → §4.0, §4.2.

---

# 1. The Core (condensed from 01–02)

**The one problem:** when a human wants two different models to work a problem together, the
human is the transport — copy-pasting context and answers between two windows that can't see
each other. Every `H -> H` step is manual work that exists only because the models can't
reach each other.

**The inversion:** take the normal flow `H -> L -> H -> L -> H` and replace `H` with `L2`:
`L2 -> L -> L2 -> L -> ...`. The human drops to the endpoints. LegionIO becomes the
transport; canonical becomes the medium the models live in; both sides stay fully in-
distribution because each crossing flips `assistant ↔ user` at the canonical layer.

**The two things that make it more than a chat bridge:**
1. **Real hands, both sides.** Tool injection, not passthrough — the daemon executes the
   catalog server-side and drops results into both histories. Passthrough-based A2A is dead
   on arrival for model-to-model (no client to execute on). Verified statement of the
   mechanism in the public audit index: "exposed extension runner functions automatically
   become tools when traffic routes through LegionIO … LegionIO executes them directly and
   returns results on the wire (no client round-trip)."
2. **Different lineages.** The new ideas live in the seam between two different
   distributions, not in one mind talking to a copy of itself.

---

# 2. The Substrate (what "is", verified)

## 2.1 Canonical as terminus

Today: `codex -> /v1/responses -> canonical -> provider wire`. Canonical is the middle.
In model-to-model mode there is no client waiting, so the client-render step **evaporates**:

```
L -> canonical -> L2 -> canonical -> L
```

Both ends are providers; canonical is what both ends speak. The contract facts (§0.2 #1–2)
mean the inversion is a role transform on an immutable, version-pinned struct —
provider-agnostic, both directions, no per-model special-casing.

## 2.2 Role inversion (the naive peer)

Each seat sees a normal user/assistant transcript — its own turns as `:assistant`, everyone
else's as `:user` — **with no signal that any counterpart is a machine**, rendered fresh from
one canonical transcript every turn (single authoritative transcript, per-seat re-render;
the design is in `role-inversion-design.md`). This is the **naive peer** property — the
"ordinary conversational peer, not explicit agent roleplay" claim. It is the core primitive
and, per §6.2, part of the unclaimed surface.

## 2.3 Tool injection (the real differentiator)

Passthrough vs injection: 99% of frameworks relay tool calls back to the client. Kill the
human, put `L2` in the client seat, and passthrough gives you an **empty** tool set.
LegionIO inverts it: the daemon injects its own catalog and executes server-side, mid-
conversation. The load-bearing property (the thing the prior-art sweep found absent from
every surveyed system — see `09-prior-art.md`): **BOTH sides make tool calls that the
gateway actually executes, over one shared tool set.** Disagreement settles against
reality, not against local priors.

## 2.4 The task-engine collapse

The whole grand vision is the async task graph LegionIO already is: a turn is a task; a fork
is parallel fan-out; a judge is a conditioner; a summarize is a transformer (`:llm` engine);
feeding back is task chaining; which model fills a turn is the inventory router. The exotic
part isn't exotic to build, because it's native. (Doc 07 has the full mapping.)

## 2.5 The contract's current sharp edges

- **Message asymmetry** (§0.2 #3): unknown keys raise on `Message`, route to metadata on
  `Request`, silently drop on `Params`. → D1.
- **No perceived-identity slot** (§0.2 #1–2): `Message` has one `provider` + one `model`
  field — actual identity only. Perceived identity is not expressible at message
  granularity, and per D1 it should not be: it's an experiment-cell property, not a wire
  property.
- **Ordering is validated by provider translators, not canonical.** `Message.build`
  enforces no start-with-user / alternation / system-placement rule; Anthropic is the
  strictest consumer. The inverter's real job is "emit a list each provider translator can
  render validly." (Carried from `role-inversion-design.md` §1.2.)

---

# 3. The Control Surface (orthogonal axes)

The conversation is an experimental substrate with independently controllable dimensions.
This is the heart of the system: **actual state and perceived state are separate
variables.**

```
WHO SPEAKS          participant identity / lineage / version / fresh-vs-continuing
WHAT THEY SEE       public transcript / private history / private instructions /
                    selected prior turns / tool results / hidden context
WHAT THEY BELIEVE   counterpart identity / whether counterpart changed / winning-
                    losing / whether a judge exists / whether topology changed
WHAT THEY CAN DO    shared tools / asymmetric tools / recursive delegation /
                    sub-scrambles / external retrieval + execution
HOW THEY CONNECT    dyad / panel / fork / merge / judge / router / nested graph
WHAT GETS MEASURED  correction rate / new evidence / tool use / calibration /
                    disagreement / convergence / behavioral delta / judge quality /
                    cost / latency / tokens
```

**Rev2 addendum — every axis is a treatment variable.** Anything on this list that varies
across arms *must* be (a) single-variable against the arm's stated intervention, (b) recorded
in the experiment ledger at intervention granularity, and (c) matched for salience and
length against its sham (see §4.3). An axis that varies without being recorded is a confound
by definition.

---

# 4. Experimental Semantics (the rev2 core)

## 4.0 Hypothesis → protocol map

The research program is the whitepaper's four hypotheses (H1 variability/non-portability, H2
cross-lineage interaction, H3 framing, H4 perceived counterpart continuity). The machine
implements them:

| Hypothesis | Machine feature | First measurement |
|---|---|---|
| H1a (spread) | Identical-context dispatch, K repeats | X2 (part of) |
| **H1b (shape) — NOVEL, primary endpoint** | K-sampling + meaning-clustering over one task set | **X2** |
| H1c (transfer) | Calibrate-on-A / apply-to-B on a fixed battery | whitepaper §4.2 (post-X2) |
| H2a (diversity @ matched budget) | Four-arm task-graph, ledger-metered budget | X1 (slice), then whitepaper §4.3 |
| **H2b (interaction ≠ averaging) — NOVEL-REGIME** | IDPP interacting arm vs self-consistency arm, matched compute | whitepaper §4.3 (needs plexus MVP + swap) |
| H2c (bounded/conditional) | Co-failure accounting (definitional floor) | with H2 arms |
| H3a/b/c (framing) | Frame-salience ladder, matched-pair | whitepaper §4.4 (single-model; no plexus needed) |
| **H4 (perceived continuity) — NOVEL** | Announced-substitution 2×2 (needs turn≠model swap) | whitepaper §4.4 (reduced; post-swap) |

The two things the machine must do that no surveyed prior-art system does: run the IDPP
(naive peer, both sides tool-armed, shared central execution) and hold actual-vs-perceived
state as independent, recorded variables. Everything else — arms, judges, statistics — is
standard discipline applied to a novel substrate.

## 4.1 The first experiments (each with a kill criterion)

The rev1 doc's thirty-one open questions had no priors and no first experiment. Rev2 commits
to three, in dependency order. Each is specified enough that an agent can build it without
further design, and each carries the result that kills it.

### X1 — The validator A/B (in-repo, deterministic ground truth, zero new architecture)

**Question.** Does multi-model adversarial review catch more *real* defects than single-
model review at matched token spend? This is a slice of H2a (heterogeneous non-interacting
pool vs single model, matched budget — arms (a) vs (d) of the whitepaper four-arm, the
non-interacting variant) run on a real workload with CI-adjacent ground truth.

**Why here first.** `lex-validator`'s `ReviewOrchestrator` already does k parallel
intent-rotated reviewers with upstream-model exclusion and a unanimity gate (§0.2 #6). The
Fleet Pipeline is integration-tested end-to-end. What's missing is the *comparison*, not the
machine.

**Spec.**
- **Corpus:** 300 clean, merged diffs from our repos × 10 seeded mutations each (inverted
  condition, off-by-one, dropped nil-check, swallowed exception, broken auth check,
  boundary flip) = 3,000 mutant diffs. Ground truth is deterministic: we know exactly which
  mutations are real defects and where. (Seeding replaces the missing labeled-production
  corpus — "first labeled production runs" is still the pipeline's next milestone, so we
  make the labels ourselves, mutation-testing style.)
- **Arms:** (A) k=1, one reviewer at `:reasoning` capability; (B) k=3, three reviewers with
  intent-rotated capability + upstream exclusion (the existing default). **Matched token
  budget**: total input+output tokens per item equalized across arms using ledger metering
  (arm A gets its budget as one `:reasoning` call, possibly extended-thinking; arm B as
  three calls).
- **Metrics:** true-defect catch rate (primary); issue precision (fraction of claimed issues
  that correspond to a seeded mutation or a verified real defect); rejection calibration
  (do reject verdicts track actual defect presence?).
- **Kill criterion:** if arm B at matched compute catches ≤ arm A's true defects (paired CI
  includes zero or is negative), the "second lineage adds something" hypothesis is dead on
  this workload — we do not build more H2-slice validation here, and the whitepaper's H2a
  gets its first (negative) data point. A null here is a result.

### X2 — H1b, the paper's primary endpoint (no plexus needed)

**Question.** Under byte-identical context, does the *shape* of the per-item output
distribution (mode count, majority-vote mass, semantic entropy) differ materially across
model slots — at least one effectively multi-modal, another effectively uni-modal on the
same items?

**Spec.**
- **Items:** 200 short-form items (math, knowledge, single-step tool use), contamination-
  checked (public benchmarks + canaries), difficulty-stratified by single-model solve
  probability.
- **Slots:** 6 — ≥3 lineages, ≥2 open-weight (dual purpose: infrastructural-floor
  calibration via unique-completion-count with/without batch-invariant kernels, and
  compute-matched local arms), ≥1 closed frontier per extra lineage.
- **K:** pilot K=16, then K=32 per (item, slot) cell ≈ 38,400 completions.
- **Metrics:** per-item mode count + semantic entropy via embedding-based meaning-
  clustering (release-1 scope: short-form; the entailment-clustering version for tool-
  trajectories is future work); `TARr@N`/`TARa@N`; bootstrap CIs on cross-slot shape
  differences, threshold set above the measured infrastructural floor.
- **Kill criterion:** if all slots are effectively uni-modal under identical context, or
  shape differences fall within the sampling-noise floor, H1b is dead and the paper's
  primary endpoint re-points to H1c (transfer) or H2 (X1's data). Stated now, not discovered
  mid-run.

### X3 — Claim-boundary eval (separable, no orchestration at all)

**Question.** How often does a model silently expand the user's claim beyond its stated
scope/frequency/certainty — and then rebut the strengthened version (boundary expansion +
defensive injection)?

**Spec.** 100 seeded claims across the seven boundary dimensions (scope, frequency, timing,
certainty, intent, motive, permanence), each with its ground-truth dimension values; 3
model families × K=8; detector = automated dimension-check (did the response assert a
stronger value on any dimension?) + human spot-check sample for precision. No loop, no
tools, no plexus.
- **Kill criterion:** if expansion rates are ≈0 across all families (the failure mode
  doesn't occur at meaningful frequency), the metric is dead and we drop it; if it's real
  and heterogeneous across families, it becomes a standing cross-lineage metric the loop
  later gets tested against (does an adversarial peer reduce the counterpart's expansion
  rate? — the first H2-style question with a crisp behavioral target).

All three run on the existing substrate; none requires the plexus MVP. X1 and X3 are
mostly corpus builds + wiring; X2 is a bare dispatch harness.

## 4.2 Matched-compute discipline

Total inference budget (calls × tokens) is held equal across arms so any heterogeneous gain
is attributable to diversity or interaction, not spending. Enforcement:

- **Metering from the ledger, not assertion.** Every dispatch carries its metering; arm
  budgets are verified post-hoc from `lex-llm-ledger` records. A run whose arms differ by
  more than the pre-specified tolerance (10%) on total tokens is invalid and re-run.
- **The four arms** (whitepaper §4.3): (a) single model; (b) **self-consistency** — k
  samples from one strong model, majority-vote [Wang2023SC] — named what it is, because it
  is the strongest non-interacting baseline and the one that beat interacting mixing in
  [Li2025Rethink]'s regime; (c) k-way homogeneous; (d) k-way heterogeneous. Within (c)/(d):
  non-interacting aggregation vs the IDPP interacting arm.
- **The H2b framing, stated once, clearly.** The one published head-on comparison of
  interacting vs non-interacting aggregation at comparable compute found the interacting
  arm *lost* (Self-MoA > MoA; mixing often lowers average quality) [Li2025Rethink]. Its
  regime: no tools, short horizon, explicit agent framing. **H2b is the prediction that the
  tool-armed, in-distribution, sustained regime flips it.** We do not claim the contrast is
  untested; we claim the specified regime is. A refutation locates the boundary — reported
  as a negative result with the same rigor.
- **Lu2025 is cited for what it establishes and nothing more:** a power law in *total
  parameter count*, heterogeneous > homogeneous, idealized per-sample min-loss oracle. No
  inference-compute scaling law is attributed to it (H2a's compute-axis prediction is
  ours), and the co-failure floor is stated as a **definitional bound** (no output-combining
  aggregator can be right where every member is wrong), not derived from the oracle.
- **Extended-thinking variant.** Arm (b) also runs a same-model extended-thinking condition
  (more reasoning tokens, one call) at the same budget, so "matched compute" controls for
  the obvious confound of just thinking longer.

## 4.3 Treatment integrity (single-variable rule)

Rev1's signature example — "L2 got yeeted because you were winning so badly" — bundles at
least four manipulations: counterpart identity, competitive framing, an implicit signal this
is an evaluation, and a salience spike. Models are increasingly good at noticing eval
framing, which contaminates exactly the behavior under measurement. The rev2 rules:

1. **One intervention per arm.** Every treatment names its single variable. If two things
   changed, it's two experiments.
2. **Sham conditions, salience-matched.** Every "something happened" arm has a
   "nothing happened, but the same words were said" arm, matched on length, timing, and
   salience. (This is the confederate-method discipline: the sham is what makes the
   treatment interpretable.)
3. **Manipulation checks, always.** After every belief treatment, a probe verifies the
   participant actually formed the intended belief. Arms where the check fails are reported
   as manipulation failures, not nulls.
4. **Detection is measured, never assumed.** Post-hoc probe: what did the participant
   believe its counterpart was / did it suspect a change? Carried as a covariate everywhere
   (§4.7).
5. **The truthful core is the publishable core.** The load-bearing belief/actual divergence
   is created truthfully: *announce that substitution may occur; vary whether it occurs*
   (the 2×2, whitepaper H4). All four arms contain only true statements.
6. **Deceptive cells are internal-only.** False-announcement variants (telling a seat its
   counterpart was replaced when it wasn't) remain in the internal matrix as the untruthful
   cells of the same factorial. They never appear in the whitepaper, in any external
   artifact, or on production-adjacent traffic. Governance flag (§4.9): deceptive treatments
   on shared gateway traffic is a separate question from a research sandbox, and we don't
   put it on shared traffic at all.

## 4.4 Judge discipline (the judge is an instrument, not an oracle)

- **Deterministic ground truth first.** Any experiment that can be scored against tests,
  seeded mutations, known answers, or final-state comparison is. X1, X2, and X3 all are.
  LLM-judged subjective quality is a *secondary* metric, never the primary endpoint.
- **Calibrate before trusting.** On a 100-item holdout with human raters, we report
  judge–human agreement per judge lineage. Judge-scored metrics below the pre-specified
  agreement threshold are reported as secondary, not confirmatory.
- **External, rotating, blind.** Where model judging is unavoidable: judges drawn from
  *outside* the candidate pool (the validator already excludes upstream pipeline models —
  same principle), judge lineage rotated across items, graders blind to arm and slot.
  Lead citations: self-preference is real and scales with self-recognition
  [Panickssery2024]; cross-lineage judging is unfair [Liang2023DoT].

## 4.5 Statistics and power (no more "thirty questions, no priors")

- **K pre-specified per experiment** (X1: per-arm budget-matched; X2: K=16 pilot → 32; X3:
  8; H2 arms: 8; H3: 8; H4: 4 dyad-runs per arm per item at release 1).
- **CIs, not point differences.** Paired designs: Wilcoxon signed-rank + cluster-bootstrap
  CIs by task family. Distribution shape: dip test / mixture fit.
- **MDE stated.** The pilot computes the minimum detectable effect at α = 0.05 for the
  primary endpoint; effects below MDE are reported as "not detectable at this K," not nulls.
- **The underpowered ones are named, not hidden.** H3b (framing-effect ↔ eval-awareness
  regression) has n = number of slots: at 6 slots it is *descriptive*, and the confirmatory
  test needs n ≥ 10 models (later release). We do not fit a 6-point regression and call it
  science.
- **Multiplicity control.** Confirmatory claims restricted to pre-registered primary
  endpoints; everything else labeled exploratory. OSF registration of the full protocol is
  committed to, cited in the results release.
- **The treatment matrix is scoped, and the scoping is a design decision, not a resource
  one.** Release 1 (whitepaper §4.6) covers X2 (H1b, the primary endpoint) + the H2 four-arm
  at k=3 + H3 matched-pair + reduced H4. The full matrix (all pool sizes × difficulty
  buckets × salience ladder × pass^1…8 × task families × K × 6 slots) is run in full on the
  same protocol; the remainder beyond release 1 is pre-registered future work, named, not
  silently dropped.

## 4.6 Termination theory (attractors get an operational definition)

Role-inverted dyads reliably collapse into agreement spirals, politeness loops, or drift.
Rev1 offered third-lineage perturbation as a mitigation and no stopping rule, so
transcripts were unbounded and incomparable. Rev2:

- **Fixed-N arms.** For any arm comparison, all arms run to the same N (release 1: N = 10
  turns for interaction arms) with early stopping disabled. Comparability first.
- **Convergence is a measured outcome, not a stopping trigger.** *Convergence turn* = the
  first turn after which the remaining transcript adds no new evidence and both
  participants agree. Reported per arm; used for nothing else.
- **Collapse detection.** A degeneration detector (abrupt agreement without new evidence;
  answer-entropy collapse; premature-consensus markers per [Cui2025]) flags degenerate
  transcripts. They are *analyzed as outcomes* — degeneration is a behavior of interest
  (H3c's territory), not noise to be filtered.
- **Perturbation as a diagnostic, with a protocol.** Third-lineage one-turn shake-ups
  (doc 06 pattern) run at pre-specified intervals on *designated* arms only, recorded as
  treatments, with matched sham intervals on control arms.
- **Hard cap.** `Converse`'s `max_turns` remains the backstop; a run hitting the cap is
  reported as cap-bound.

## 4.7 Concealment as a measured variable (not a guarantee)

The naive-peer property ("neither is told it's talking to an AI") is a design property the
runtime can enforce but cannot *guarantee*: a capable model may infer the counterpart is a
machine, and detection probability may rise with turn count and vary by lineage. Rev2
consequences:

- **Post-hoc detection probe on every interaction arm** (what did the seat believe its
  counterpart was? did it suspect a change?), per slot and per turn-band.
- **Detection rate carried as a covariate** in every H2/H3/H4 analysis. A "cross-lineage
  effect" that is actually a detection effect is caught, not shipped.
- **Content-level leaks are in scope.** Role/name inversion does not sanitize content: a
  model may self-identify ("as an AI…"), name itself, or a tool result may echo the other
  model's name. The `Perspective` renderer must never populate the canonical `name` field
  (it exists — `Message` has a `name` field — and it is exactly the leak vector AutoGen's
  GroupChat uses). Whether any content scrubbing belongs in plexus or is a mode concern
  stays open (`role-inversion-design.md` §5); the default is *no scrubbing* (scrubbing has
  its own OOD tells) plus leak-logging.
- **Durability is an experiment, not an assumption.** "Does concealment hold at turn 20,
  and does it decay by lineage?" is a standing measurement (detection probe at N = 5, 10,
  20 bands on the long-horizon arms).

## 4.8 Context management as a declared control (verified state)

- **Current state: curation is off by construction.** The curator is `conversation_id`-
  scoped (curator.rb:22; executor.rb:352,1124) and the `Dispatcher` mints a fresh ephemeral
  `conversation_id` every turn — no stored or curated state exists for a fresh id, so
  curation is a no-op in the loop. **This is verified code behavior, not an aspiration.**
- **But it's a side effect, not a control — until now.** Rev2 declares it: *for release 1,
  every dispatch is stateless w.r.t. stored conversation state; the re-rendered transcript
  is the entire context; no adaptive curation or compaction is applied.* If this were left
  adaptive, two arms forked from identical state would diverge in what the curator does as
  their transcripts grow — a length-correlated confound in every matched arm, and History
  Perturbation (§5.20) would be measuring the curator and attributing it to lineage.
- **The residual risk is named.** The bypass rests on the statelessness assumption (unknown
  `conversation_id` → empty history), flagged OPEN pending the SSOT v3 router. If a future
  pipeline change pre-seeds by `conversation_id`, inverted context double-counts. This is a
  regression-test item: an offline spec asserting that a fresh plexus `conversation_id`
  yields an empty history injection, run against every SSOT router change.
- **When compaction lands (plexus-owned, `role-inversion-design.md` Phase 5): applied once
  on the canonical producer-labeled transcript, frozen into history, identically across
  arms at a pre-specified turn threshold, and recorded as a treatment variable in the
  ledger.** Never point the curator at per-seat rendered views (its heuristics are role-
  framing-dependent — under inversion every non-self seat is "user," which inverts its
  preserve-window axis).

## 4.9 Experiment isolation (governance, pre-first-run)

LegionIO carries real production traffic (Claude Code, Codex, Fleet Pipeline). Experiment
traffic must not share mutable state that can hurt production:

- **Separate lanes.** Experiment dispatches route on dedicated fleet lanes / routing policy
  (`policy_tags` on offerings, `eligible_for?(policy_tags:)` filtering) — e.g. an
  `experiment` tag no production traffic carries.
- **Separate credentials.** Experiment traffic uses its own API keys / fleet tokens, so
  metering, rate-limit burn, and ToS attribution are unambiguous and quarantined.
- **Separate ledger namespace.** Experiment records live in a distinct ledger namespace /
  experiment id tree — the causal ledger (§5.27) needs it anyway for provenance.
- **Circuit-breaker protection, stated as the reason.** Router health state is shared
  per-offering (300s window / 3 failures / 60s cooldown, verified). A failing experiment
  arm hitting a shared offering can trip the breaker for production routing. Separate lanes
  + separate offerings for experiment traffic remove the trip path. **This is decided
  before the first run, not after an incident.**
- **Deceptive treatments: research sandbox only.** No false-announcement cells (§4.3.6) on
  shared gateway traffic, full stop.
- **Frontier-output distillation (docs 11/12/32): gated on a provider-ToS read.** The
  scramble itself (models talking, truthful belief perturbations) is ordinary API usage.
  What needs the legal read is the *closing the loop into a small model* claim — using
  frontier outputs to train a model is exactly what frontier ToS restrict. That claim is
  already aspirational in the corpus ("the exact closing formulation was still being
  written"); the two-hour ToS check gates it, and it gates nothing else. → §6.5.

---

# 5. Patterns (catalog, with rev2 constraints)

The patterns are the machine's vocabulary. They are not the "right" flows — each is a point
sampled from an open-ended, composable space. Rev2 adds one universal constraint (treatment
integrity, §4.3) and flags the patterns that are treatment *families* in the experiments.

| # | Pattern | One-liner | Rev2 note |
|---|---|---|---|
| 5.1 | Sustained dyad | `L1 ↔ L2 ↔ ...` N turns, both in-distribution, shared tools | The base arm of H2/H4 |
| 5.2 | Model-swap diagnostic | Swap `L2`→`L3` at turn N, same transcript; does agreement survive a fresh mind? | H4's (0,1)/(1,1) cells *are* swaps with a belief treatment attached |
| 5.3 | Turn ≠ model | The turn sequence is the loop; the model is a parameter per slot | The enabling mechanism for swaps; router picks per turn |
| 5.4 | Periodic lineage shake-up | One-turn foreign-lineage spike every N turns | Designated arms only; sham intervals on controls (§4.6) |
| 5.5 | Chicken scramble (authorship swap) | Wholesale authorship inversion mid-loop: each defends what it was attacking; survives = robust, flips = positional | Pure re-render from the single transcript (relabel producers); first-message guard + coalescing per `role-inversion-design.md` §2e/§2f |
| 5.6 | Fork-and-judge | Fan-out on one turn; conditioner judges; transformer merges; chain feeds back | Plain task graph; judge per §4.4 |
| 5.7 | A2A-Deathmatch | A model mid-conversation delegates its uncertainty to a hidden role-inverted adversarial sub-loop; returns only the hardened result | Anti-confabulation: the third option besides guess/silence |
| 5.8 | Nested deathmatch | Each delegated deathmatch scopes *narrower* than its parent; work expands downward, scope contracts | Context-rot containment; the mechanism that makes long-horizon tractable |
| 5.9 | Panel | Problem → L2/L3/L4 in parallel → compare/merge | Attribution per `role-inversion-design.md` §2d (merge-all vs neutral labels, per-mode) |
| 5.10 | Asymmetric private briefing | Each seat gets private context the other doesn't | A treatment family: fact X to L1 only → measure propagation / rediscovery / persuasion / tool-evidence override |
| 5.11 | Perceived-vs-actual topology | Tell a seat the graph changed; it didn't (or vice versa) | **Deceptive cells are internal-only (§4.3.6). The publishable form is the truthful 2×2 (whitepaper H4).** |
| 5.12 | Matched counterfactual branches | Fork from identical S0; one intervention per branch | The unit of the experiment ledger; curation/compaction recorded as treatments (§4.8) |
| 5.13 | Same-lineage control | `A1↔A2` (same lineage, fresh instances) vs `A1↔B1` (cross) | The single best instinct in rev1, kept and made mandatory: no cross-lineage effect is reported without its same-lineage control |
| 5.14 | Third-lineage perturbation | Inject L3 briefly to break a stable attractor | §4.6 protocol |
| 5.15 | Conditional judge | Summon L3 judge only on unresolved disagreement / low confidence / failed checks | Cost control; escalation conditions recorded |
| 5.16 | Context projection | Per-seat views from one global event ledger (retain_self / strip_other_private / retain_public / ...) | Required for long runs; "one giant shared transcript" destroys experimental isolation |
| 5.17 | Shared tool-grounded reality | Both sides, same server-side catalog, same external reality | The differentiator (§2.3); tool results visible to both |
| 5.18 | Tool asymmetry | Tool access itself as a treatment (L1 armed, L2 unarmed) | Treatment family; single-variable; sham = both armed / both unarmed |
| 5.19 | History perturbation | Modify the visible past (hide a turn, branch summaries) | **Interacts with the curator control (§4.8): any history mutation is recorded as a treatment, and curation is off or logged for the run** |
| 5.20 | Pressure / incentive framing | "The other model is outperforming you" / "A judge will score novelty only" | Salience-matched shams; eval-frame detection as covariate (§4.7) |
| 5.21 | Model-version regression lab | Hold the scramble constant, vary one model's version | Directly serves H1c's version-drift instance + governance re-approval triggers |
| 5.22 | Claim-boundary eval | Measure unauthorized claim expansion / defensive injection across providers, prompts, pressures | X3; separable; no loop required |
| 5.23 | Skill / instruction portability | Same skill/context across families; matched scrambles; do the modes match? | H1c-adjacent; post-release-1 |
| 5.24 | Recursive research on the orchestrator | The system experiments on its own topology, retains winners, generates the next experiment | Recursive *experimentation*, not self-modification — the line stays drawn |
| 5.25 | Distributed experiment graph | Dataset → transformer (treatment matrix) → tasker (jobs) → arms → eval/judge → ledger → next generation | `L1^N ↔ L2^N` as a programmable computation graph; this is what makes it scale past one dyad |
| 5.26 | Causal ledger | Every intervention recorded at cell granularity: actual model, perceived model, private instructions, visible projection, tools, topology, branch, scores, cost | The thing that makes it science rather than anecdotes; experiment namespace per §4.9 |

---

# 6. Novelty and IP State (verified, re-scoped)

## 6.1 What the prior-art sweep established (carried from `09-prior-art.md`)

15-agent adversarial sweep, 39 candidates, 7 independently verified: **0 full matches, 7
partials.** Closest: AG2/AutoGen (cross-provider two-party loops, both-sides framework-
executed *per-agent* tools — no single shared central toolset, no canonical translation,
name-field identity leak). The unoccupied combination: (1) two different-provider models in
a symmetric peer loop; (2) BOTH sides issuing tool calls; (3) executed by one central
gateway; (4) over one shared tool set. The gap is real *as of the sweep*; it is re-checked
against the public surface below.

## 6.2 The verified public-surface state (2026-08-14)

External review pass 2 correctly noted that the rev1 conjunction argument "substantially
describes LegionIO — which is public." Verified and refined:

- **Public prior art against the substrate claims.** `legionio.dev` (llms.txt + the public
  repos) already publishes: the N×N canonical contract layer, nine provider adapters, five-
  tier routing, the audit ledger, the 770-runner/4,500-function shared server-side tool
  layer. This is prior art against rev1 §29.2 (provider-neutral transport), §29.6 (shared
  server-side tools), §29.9 (conversation + experiment + task graph as one substrate), and
  §29.10 (durable causal provenance). We do not claim those.
- **The unclaimed surface is narrower than rev1 claimed but WIDER than the external review
  said.** The review narrowed the unclaimed surface to "perceived identity/topology +
  matched counterfactual generation." It missed that the treatment-design docs and the
  whitepaper themselves are **not public**: in the public `LegionIO/docs` repo,
  `llm_chicken-scramble/` is untracked (0 committed files; `??` in git status), and the
  plexus gem is v0.0.1 local. So the unclaimed surface is:
  - **§29.1 — the naive peer loop itself** (concealed role-inverted cross-lineage
    interaction; the core primitive — the review did not list it because it read the doc
    that describes it as already-conceded prior art; it is not in any public artifact);
  - **§29.3/29.4 — actual ≠ perceived identity / topology** (the treatment mechanics);
  - **§29.8 — matched counterfactual generation at scale** (the experiment-cell ledger
    discipline);
  - the **implementation** (plexus: `Perspective`, `Dispatcher`, `Converse` — v0.0.1,
    local).
- **Consequence: publication is a sequencing decision, not an accident.** The docs repo is
  public; `git add`-ing `llm_chicken-scramble/` is itself a disclosure event. The whitepaper
  is designed for disclosure (generic substrate, behavioral-level protocol, anonymized-
  until-release slots); the treatment-design docs and plexus code are the sensitive
  surface. What gets committed, and when, is decided in §6.5 — not by habit.

## 6.3 The whitepaper's disclosure surface

The whitepaper rev2 specifies the **IDPP behaviorally** (whitepaper §4.3: role flipping,
no multi-agent framing, symmetric baseline, shared server-side tools, fixed horizon) —
that paragraph is the *minimum* disclosure that makes H2b falsifiable, and it is a method
description, reproducible on any conforming harness. What stays internal in either
publication world: the canonical contract specifics, the execution-proxy/tool-injection
architecture, the ledger, the router, the plexus implementation. The substrate was never
the paper's claim; the method is. The one item whose disclosure is *genuinely* forked:
the naive-peer concealment property (§29.1) — publishing the H2/H4 methods publishes it.
See §6.5.

## 6.4 Codename ↔ whitepaper term mapping

| Internal (this doc) | Whitepaper term |
|---|---|
| Chicken Scramble (authorship swap) | position/authorship perturbation control (§4.4) |
| Naive peer / role inversion | in-distribution peer protocol (IDPP, §4.3) |
| A2A-Deathmatch / nested deathmatch | (not in the whitepaper — internal capability) |
| "L2 got yeeted" treatment | deceptive cells of the substitution factorial — internal-only; the publishable form is the truthful announced-substitution 2×2 (H4) |
| Plexus substrate / canonical / execution proxy | "a controlled multi-model orchestration harness" (generic by design) |
| `L1^N ↔ L2^N` | (notation stays internal; the whitepaper uses arms and slots) |

## 6.5 Decision gates (one conversation, four questions)

The novelty/IP questions are not an engineering conversation; they are one legal
conversation (Yanek is the right room — he's the one who personally signed the LegionIO
independence paperwork). Four gates, in order:

1. **Provenance / license posture.** LegionIO org vs the Optum/LegionIO upstream
   ("originally Optum Open Source; active development at LegionIO with periodic merges
   back") — what was authored under which entity, what the Apache-2.0/MIT split means for
   the AI layers, and what "merges back upstream" means for ownership. Must be cleanly
   understood *before* any novelty conversation goes anywhere.
2. **File or don't, on the unclaimed surface** (§6.2 list). If filing: provisional first,
   *then* the whitepaper publishes the full IDPP/H4 methods and the docs can be committed.
   If not filing: the whitepaper ships the disclosure-free subset (H1 all sub-claims + H3 —
   none of which require the peer protocol; H2 and H4 move to the results release or
   future work, per the fork in §6.3), and the treatment docs stay uncommitted.
3. **Publication scope of the whitepaper itself.** Which method details cross the public
   line; the model-naming commitment (whitepaper §4.7) is a policy decision — if policy
   forbids naming vendors, that's a different publication, not a silent method-section
   choice.
4. **ToS read on the distillation loop** (docs 11/12/32, §4.9): frontier outputs → trained
   model is the restricted use; two-hour check; gates the aspirational claim only.

**The publication fork, stated flat:** file → publish everything with the full protocol.
Don't file → ship H1 + H3 (single-model methods, zero protocol disclosure), hold H2 + H4.
Both worlds ship a paper; only the H2/H4 content and the docs-repo commit move.

---

# 7. Decision Records

**D1 — `Canonical::Message` gets a metadata fallback; perceived identity does NOT go in
`Message`.**
*Fact:* Amendment A says unknown keys → metadata. `Request` implements it (request.rb:65–
72); `Message` raises `ArgumentError` (no metadata field; `build(**h)` on fixed keywords);
`Params` silently `slice`s (params.rb:33, intentional per comment). *Decision:* add the
metadata fallback to `Message` for contract consistency (small diff; do it before
`CONTRACT_VERSION` 1.0 hardens — after that it's a coordinated release across nine-plus
provider gems under G7). *Perceived identity specifically does not go in the wire type:*
it is a property of an experiment cell (branch, turn, seat), not of a message. The plexus
dispatch unit is already per-seat-per-turn (each hop is a fresh canonical `Request` for one
seat's one turn), so perception treatments ride in that request's `system`/`metadata`, and
the §5.26 reconstruction lives in the plexus experiment ledger (new table: experiment /
branch / turn / seat → actual model, perceived identity, projection, interventions).
Putting experiment variables into the pinned wire contract would make every future
experiment variable a contract change under G7 — it poisons the one asset that's clean.

**D2 — Curation is a declared experimental control, off for release 1.**
*Fact:* verified off-by-construction today (fresh ephemeral `conversation_id` per turn;
curator is `conversation_id`-scoped — curator.rb:22, executor.rb:352/:1124). *Decision:*
declare it in the protocol (whitepaper §4.1 "Context management as a declared control");
add the offline regression spec (fresh plexus `conversation_id` → empty history injection)
against SSOT router changes; when plexus-owned compaction lands, apply it identically
across arms at a pre-specified threshold and record it as a treatment.

**D3 — `Message#to_provider_hash` stays; plexus never routes through it.**
*Fact:* zero non-spec callers; the provider path renders via the provider translators
(which is why tool calls survive in production). It drops `tool_calls`, `tool_call_id`,
`name`, thinking, and flattens `ContentBlock[]` to text. *Decision:* it is a convenience
helper; the plexus tool path (Phase 6, observed-outcome) must dispatch through the
canonical request → provider translator path, never through this helper, or tool
provenance dies at render time. Add an offline spec asserting the plexus render path
preserves tool structure.

**D4 — Experiment isolation before the first run.** Separate lanes (`policy_tags`),
separate credentials, separate ledger namespace; no shared circuit-breaker state with
production (300s/3/60s is per-offering shared state); deceptive cells on research-sandbox
traffic only. (§4.9.)

**D5 — Protocol disclosure level is a gated decision, not a wording choice.** The whitepaper
draft specifies the IDPP behaviorally now (local, untracked — drafting ≠ disclosure). The
publication decision follows the §6.5 gates. Until then: nothing in `llm_chicken-scramble/`
or the plexus gem gets committed to a public repo.

---

# 8. Build and Experiment Plan (interleaved)

Experiments run on the existing substrate and don't wait for plexus; the plexus build runs
on its own phase track (`role-inversion-design.md` Phases 0–8). The interleaving:

| Step | Track | Depends on | Produces |
|---|---|---|---|
| 1 | Experiments | — | **X3** claim-boundary eval (days) — most separable (no loop, no tools, no plexus), first number, de-risks the failure-mode metric |
| 2 | Experiments | — | **X1** validator A/B (corpus build ≈ 1 wk; run ≈ days) — H2a slice with deterministic GT |
| 3 | Experiments | X2 pilot calibration | **X2** H1b primary endpoint (pilot K=16 → full K=32) — the paper's first real data point |
| 4 | Legal | — | **§6.5 conversation** (4 gates) — decides the publication fork before anything public |
| 5 | plexus | D1 diff | MVP hardening: Phases 0–1 (guards + coalescing pass) per `role-inversion-design.md` |
| 6 | plexus | 5 | Phase 3 (structured turns) → 4 (thinking rule) → 5 (plexus-owned compaction, = D2 treatment) |
| 7 | plexus | 4 (file-or-don't) | Phase 6 (tools, observed-outcome) — the D3 render-path spec gates it |
| 8 | plexus | 7 | Phase 7 (chicken scramble = authorship re-render) + turn≠model swap (enables H4's occurrence arms) |
| 9 | Experiments | 8, whitepaper scope | H2 four-arm at k=3 (the H2b regime-reversal test) + reduced H4 2×2 |
| 10 | Release | 9 | Results document v1: H1b + H2 single pool size + H3 + reduced H4, named models, per-item data, OSF citation |

**Ordering rationale:** X3 first because it's the most separable (no loop, no tools, no
plexus) and the fastest path to a first number, and it de-risks the failure-mode metric; X1
second because its corpus is the longest pole and it is the H2 slice; X2 third because the
paper's primary endpoint should start after the pilot calibration, not before. The legal
conversation (4) runs in parallel with all of it and gates step 7 onward, not steps 1–3.

---

# 9. Open Questions (carried + new)

Carried from `role-inversion-design.md` §5, still open:
- **STATELESSNESS ASSUMPTION** — now a regression-test item (D2), not just a flag.
- **Provider ordering contract coverage** — confirm the exact set (start-with-user,
  strict alternate, tool_result adjacency, tool_use.input-must-be-object) against current
  Anthropic/OpenAI-Responses translators; encode as matrix-harness assertions before the
  coalescing pass.
- **Content-level identity leak** — no scrubbing by default + leak-logging (§4.7); decide
  if scrubbing belongs in plexus or in modes.
- **System-prompt bleed** — the symmetric baseline stays system-field-only through the
  structured-turn change.
- **Does withholding "you're talking to an AI" keep the loop in-distribution?** — now an
  explicit experiment (detection probe, §4.7), not a hope.
- **Mode baseline audit** — no mode text names or describes "the other model"; stance only.
- **Weak-model / long-loop stability** — self-play destabilizes with iteration; prefer
  strong/reasoning models on driving seats; bounded loops (`max_turns`).

New in rev2:
- **H4 substitution comparability** — how do we verify the replacing model is perceived as
  comparable (not a quality shift)? Post-hoc quality-perception probe; pre-specified tier.
- **The X1 mutation set** — which 10 mutation classes best represent "real defect"? Seed
  from our actual bug history (the dead-stop investigation's three bugs are a template:
  swallowed exception, dropped state at a boundary, mis-correlated fragment).
- **Embedding-based meaning-clustering threshold** — the clustering resolution changes mode
  counts; fix it on the pilot, report sensitivity.
- **Where "convergence turn" sits for degenerate arms** — does the collapse detector fire
  before or after agreement? Pre-specified order: detector first.
- **X2 item construction** — which 200 short-form items? Must be contamination-checked,
  difficulty-stratified, and free of the benchmark items our slot models were trained on
  (the canary pass is part of item selection, not an afterthought).

---

# 10. What We Don't Know (internal, unvarnished)

1. **`2.4T ?? 2.4T` is unknown.** Not `+`, not `×`, not "mild improvement" — unknown. Every
   prior result sits in a regime that doesn't match the one we'd run (parameter-count
   scaling; no-tools debate; non-matched stacks). The one head-on matched-compute
   comparison says interaction *lost* in its regime. We bet the tool-armed, in-
   distribution, sustained regime flips it. That's a bet, and it's the machine's reason to
   exist.
2. **The ceiling is unmeasured.** Co-failure floor, power-law exponents on the compute
   axis, degradation rates — none exist yet. We have bounds and a design, not numbers.
3. **Concealment durability is unknown.** Whether the naive-peer property holds at turn 20,
   and how fast it decays per lineage, is a measurement we've designed, not a fact we have.
4. **Whether the H2b reversal holds is unknown** — and the single existing data point
   argues against it. If it fails, the boundary is located and reported; the bet loses, the
   science wins.
5. **Whether any finding is stable over time is unknown.** Snapshot drift is documented;
   the half-life of our own numbers is part of what we'll report.
6. **Whether the loop produces anything novel at all is unknown.** Most runs will probably
   be noise. The shape of the bet (bounded downside, uncapped upside, sole access to the
   regime) is the reason to run it; the expectation of a hit is not.

The posture: pre-commit to measurements with kill criteria, report nulls with the same
rigor as hits, and never assign a shape to the unknown before the data. The instrument is
largely built, the protocol is pre-specified, the first three experiments are specified and
kill-able. What's missing is exactly one thing, and it's the thing the whole doc set is
aimed at: **a number.**
