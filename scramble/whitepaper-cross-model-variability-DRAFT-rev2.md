# Behavioral Variability Across Language-Model Versions and Providers: A Pre-Specified Protocol for Measuring Cross-Model Transfer, Cross-Lineage Interaction, and Framing Effects

**Working title.** *Alternate: "When an Eval Does Not Port: Structured Behavioral Variability Across LLM Versions, Providers, and Framings."*

> **STATUS: REV2 — PROTOCOL PRE-SPECIFICATION. CONCEPTUAL DESIGN PHASE. NO EXPERIMENTAL RESULTS ARE REPORTED IN THIS PAPER.**
>
> This revision closes the gaps identified in three external review passes (2026-08-14): the
> scaling-law axis mismatch on Lu2025, the novelty accounting, the underpowered-by-construction
> criteria, the determinism-control assumptions, the anonymization/validity contradiction, and the
> unspecified interaction protocol. It adds a fourth hypothesis (H4) in a fully truthful form.
>
> **Phase.** The apparatus is in early conceptual design. The protocol below is complete and
> pre-specified; the experiments have not been run. First results (Section 4.6 scope: H1b primary
> endpoint plus the H2 four-arm at a single pool size) will be released with this paper's
> companion results document. We state plainly, throughout, what we do not yet know.
>
> **Neutrality.** This paper does not rank, endorse, or disparage any model version or provider.
> Per the reporting commitment in Section 4.7, all model slots are resolved to named
> model/version/provider/snapshot at release, with per-item data published for replication.
> Neutrality is maintained by refusing to rank and editorialize — not by anonymizing what was
> measured. Every paper in our reference list names its models and stays neutral.
>
> Claims that could not be verified against a primary source in preparation of this draft are
> marked **[UNVERIFIED]**. Numbers quoted from prior work are attributed to that work and are not
> independent measurements by the authors.

---

## Abstract

Standard language-model (LM) evaluation reports a single score per model per task. We pre-specify
a measurement protocol for four hypotheses about the distribution that the single score hides.
**(H1)** Under byte-identical context, behavior over repeated runs differs materially across model
versions and providers; the difference is structured — frequently multi-modal — and a decision rule
calibrated on one model has low predictive validity on another. The novel sub-claim (H1b) compares
the *shape* of the output distribution (mode count, semantic entropy) across model slots under
identical context; no prior work in our reference list makes this comparison. **(H2)** A system of
interacting different-lineage models occupies a capability axis reducible neither to a single
larger model nor to an ensemble average, bounded above by a co-failure floor. The one published
head-on comparison of interacting versus non-interacting aggregation at comparable compute found
the interacting arm *lost* in its regime [Li2025Rethink]; we pre-specify the conditions under
which we predict the reversal, and the four-arm matched-compute design that tests it. **(H3)**
Framing — a normal task frame versus a frame signaling an evaluation or multi-agent setting —
shifts behavior on an otherwise fixed task, and the effect size is linked to a model's measured
evaluation-vs-deployment discrimination ability (H3b, novel). **(H4)** A participant's *belief
about whether its counterpart changed* — manipulated truthfully, with no deception in any arm —
shifts behavior on an otherwise fixed peer task; we are not aware of prior work that does this.
The protocol pairs an identical-context design with determinism controls (including an open-weight
calibration of the infrastructural noise floor), a cross-model transfer test, a four-arm
matched-compute interaction protocol with a fully specified in-distribution peer protocol, blind
external grading, and a truthful announced-substitution factorial. **No results are reported here.**
We state what we do not know, pre-register the primary endpoint (H1b) and the release-1 scope, and
commit to publishing named models, exact versions, and per-item data. For governance readers:
Section 7 stands on already-published evidence alone and requires none of these experiments.

*(Abstract ≈ 300 words.)*

---

## 1. Motivation and Problem

Evaluation is the interface between a model and the decision to deploy it. In assurance and
AI-governance contexts, an evaluation score is often treated as a *property of the model*: a
number that, once above threshold, licenses use. This draft's central concern is that the number
is a **point estimate of a distribution**, and that the distribution's shape, spread, and
portability are the parts that matter for approval decisions — yet they are the parts standard
benchmarks rarely report.

Four observations, each grounded in published work, motivate the paper.

**(a) "Deterministic" settings are not reproducible.** Running five models on eight tasks with
ten repetitions each under requested-deterministic settings, Atil et al. found no model
consistently repeatable, with accuracy variation up to ~15% across naturally occurring runs and
best-vs-worst spreads up to ~70% [Atil2024]. A single-run score is therefore a sample, not the
capability.

**(b) Even temperature 0 does not buy reproducibility on shared infrastructure.** He et al.
(Thinking Machines Lab) attribute run-to-run variation at greedy decoding to a *systems-level*
artifact — lack of batch-invariance: floating-point non-associativity means kernels whose
reduction order depends on server batch size produce different numerics as load changes, even
though each kernel is individually deterministic. Empirically, 1000 identical completions from a
large open model yielded 80 unique outputs; with batch-invariant kernels all 1000 became
identical [He2025]. The governance takeaway is blunt: *"set temperature = 0" does not guarantee
reproducibility* when serving is shared.

**(c) Reliability across repeated trials is low even when average success looks moderate.**
tau-bench introduces `pass^k` — the probability that *all* k independent trials of a task
succeed — and reports state-of-the-art tool-agents solving under 50% of tasks and `pass^8`
under 25% in one domain [Yao2024]. A task that "passes" once is frequently not repeatable; a
single-shot benchmark hides this cliff.

**(d) Evaluations do not port across models.** Under semantically equivalent prompt
reformattings, Sclar et al. observed accuracy swings of up to 76 points on a single model, and —
critically for portability — found that *format performance only weakly correlates between
models*: the best prompt for model A is not the best for model B [Sclar2024]. At the leaderboard
level, Mizrahi et al. (6.5M instances, 20 models, 39 tasks) show single-template rankings are
unstable and call for multi-prompt evaluation [Mizrahi2024]. And the *same* model identifier
drifts across dated snapshots: Chen, Zaharia, and Zou documented large per-task behavioral
deltas between two dated snapshots of widely used models, in some cases with sibling models
moving in *opposite* directions on the same task [Chen2023]. HELM makes the structural point
that "best" is metric- and scenario-dependent — there is no single scalar best model
[Liang2023].

**Why this matters for assurance.** If (a)–(d) hold, then three routine governance practices are
unsafe as usually performed: (i) approving a model on a single-run score; (ii) reusing a
threshold or eval suite calibrated on one model to gate another; and (iii) treating a
same-name version bump as behavior-preserving. Each is a portability assumption that the
evidence contradicts. The contribution of this paper is not a new benchmark but a
*measurement discipline* — replace point scores with (mean, variance, distribution-shape)
triples plus an explicit **portability statement** naming the model/version/provider for which
a calibration holds — and a validation methodology that makes portability, cross-lineage
interaction, and framing sensitivity directly measurable.

**Where this paper sits.** We are at the protocol stage, not the results stage. The honest
summary of what we know and do not know:

- We *know*, from the cited literature, that single-run scores are unsafe, that behavior is a
  distribution, and that calibration does not obviously port.
- We *do not know* the shape of the cross-lineage interaction operator — whether two
  different-lineage models interacting behaves as a mild sum, a product, or something else.
  No published measurement covers the regime we specify (Section 4.3), and we refuse to assign
  a shape on the strength of adjacent results. Section 9 lists every such unknown explicitly.
- We *do not know* which of our four hypotheses will survive contact with data. The pre-
  specified REFUTE criteria exist so that a null result is a result.

We keep the treatment neutral and evidence-first: the claim is about a *phenomenon* that any
approval regime must account for, not about the merits of any particular model or provider.

---

## 2. Research Questions and Hypotheses

We state four hypotheses as falsifiable claims, with pre-specified confirming (CONFIRM) and
refuting (REFUTE) observations in Section 3. Effects are judged against pre-registered
effect-size thresholds with confidence intervals; "material" means the effect exceeds sampling
variance estimated from the determinism controls (Section 4.1).

**Novelty accounting.** Each sub-claim is tagged with its provenance relative to the reference
list. **[REPLICATION]** — the claim is established by cited prior work; we replicate it to build
the measurement baseline. **[EXTENSION]** — the claim applies a cited result to a new axis or
regime; the extension is ours. **[NOVEL]** — no work in the reference list makes this claim; if
a reviewer identifies prior art we missed, we will say so and re-tag. The three genuinely novel
sub-claims — H1b, H2b, H3b — plus the new H4 are what this paper contributes; the rest are
replications that make the novel claims interpretable. A paper making four sharp new claims with
honest replications is easier to defend than one making nine claims of ambiguous provenance.

**H1 — Variability and non-portability.**
*Given identical context (system prompt, instructions, tools, harness, decoding parameters),
the distribution of behavior over repeated runs differs materially across model versions and
providers; the difference is structured (frequently multi-modal), not attributable solely to
sampling noise; and a decision rule (threshold, ranking, or best-prompt choice) calibrated on
one model has low predictive validity when transferred to another.*

- **H1a (magnitude) [REPLICATION — Atil2024].** Run-to-run and cross-version behavioral spread
  is large relative to reported benchmark gaps. We replicate under a fixed, controlled protocol
  so that the spread is directly comparable across our slots.
- **H1b (structure) [NOVEL].** The per-item output distribution is compared *across model
  slots under byte-identical context*: mode count, majority-vote mass, and semantic entropy
  [Kuhn2023] differ materially between models, with at least one slot effectively multi-modal
  and another effectively uni-modal on the same items. Prior work characterizes within-model
  multi-modality (self-consistency [Wang2023SC]) and within-model semantic uncertainty
  [Kuhn2023]; the cross-model *shape comparison under identical context* is, to our knowledge,
  unmade. This is the paper's primary endpoint (Section 4.6).
- **H1c (non-portability) [EXTENSION — Sclar2024, Mizrahi2024, Chen2023].** Per-item and
  per-format performance correlates only weakly across models, and a threshold calibrated on A
  does not predict B's pass/fail beyond a difficulty-matched baseline. The prior results are
  per-format or leaderboard-level; we extend to per-item transfer on a fixed held-out battery
  and to version snapshots of the same identifier.

**H2 — Cross-lineage interaction as a distinct axis.**
*A system in which different-lineage models interact occupies a capability axis that is not
reducible to (i) a single larger model, nor (ii) a simple ensemble average of the members. Gains
are driven by model diversity via error decorrelation, are bounded above by a co-failure floor,
and are conditional on member quality.*

- **H2a (diversity, not just scale) [EXTENSION — Lu2025, on a new axis].** At matched total
  *inference* budget (calls × tokens), heterogeneous pools show a steeper accuracy-vs-budget
  curve and/or lower asymptotic floor than homogeneous pools. **We are explicit about what this
  is and is not:** Lu2025 establishes a power law in *total parameter count* with heterogeneous
  families scaling better [Lu2025]. Nothing in Lu2025 — or elsewhere in our reference list —
  licenses a scaling law on the *inference-compute* axis. The compute-axis prediction is ours,
  motivated by the parameter-count result, and it is testable or refutable on that axis alone.
  We cite Lu2025 for the diversity effect it actually measures, and attribute no compute-axis
  result to it.
- **H2b (interaction ≠ averaging) [NOVEL-REGIME].** Protocols in which members read and respond
  to each other outperform, at matched compute, non-interacting aggregation (independent
  generation + vote/fusion/self-consistency). **The one published head-on comparison of these
  two arms at comparable compute found the opposite in its regime:** Self-MoA — aggregation of
  a single top model's own outputs — beat layered Mixture-of-Agents — an interacting
  heterogeneous stack — on AlpacaEval 2.0 (+6.6%) and across benchmarks (+3.8% average), with
  the authors concluding that mixing different LLMs often *lowers* average quality
  [Li2025Rethink]. That regime: no tools, short horizon, explicit agent framing. H2b is the
  pre-specified prediction that the regime flips the result under *tool-armed, in-distribution,
  sustained* peer interaction (Section 4.3). A refutation of H2b is a scientifically valuable
  negative result: it bounds the regime in which interaction helps, against the one existing
  data point. We do not claim the contrast is untested; we claim the specified regime is.
- **H2c (conditional, bounded) [REPLICATION — Li2025Rethink, Chen2024Calls].** Gains require
  member quality above a threshold and decorrelated errors; naive mixing can reduce average
  quality; and no aggregator can beat the pool on items where every member fails (the
  co-failure floor, Section 4.5).

**H3 — Framing / in-distribution effects.**
*Presenting a model with a "normal task" frame versus a frame signalling a multi-agent or
evaluation setting measurably changes its behavior on an otherwise byte-identical task; the
effect is heterogeneous across tasks and is larger for models better able to detect the frame.*

- **H3a (causal shift) [EXTENSION — Deshpande2023, vanderWeij2024, Needham2025].** Toggling
  only the framing span changes measured behavior (capability `pass^k`, register, answer
  entropy, refusal, or sycophancy), in a matched-pair design where arms are byte-identical
  except for the frame. Prior work shows persona-driven shifts [Deshpande2023], strategic
  underperformance under eval signals [vanderWeij2024], and eval-frame detection
  [Needham2025]; we extend to a dose-response frame-salience ladder (Section 4.4) on fixed
  tasks with objective scoring.
- **H3b (awareness-linked) [NOVEL — with a power caveat].** Framing effect magnitude |d(t)|
  correlates with the model's measured eval-vs-deployment discrimination score [Laine2024,
  Needham2025]. **Power caveat, stated up front:** this is a regression whose n is the number
  of model slots. At the release-1 slot count (6), it is *hypothesis-generating, not
  confirmatory*. We pre-specify it as descriptive at release 1 and reserve a confirmatory test
  (n ≥ 10 models) for a later release. We do not over-claim a correlation we are not powered
  to fit.
- **H3c (structured) [EXTENSION of H1b's method].** The distribution of per-task framing
  effects d(t) is heterogeneous / multi-modal, not a single mean shift. This applies H1b's
  shape-analysis method to framing deltas and rides on the same infrastructure.

**H4 — Perceived counterpart continuity (new in rev2) [NOVEL].**
*A participant's belief about whether its counterpart has been substituted — manipulated
truthfully, in a 2×2 factorial of (announcement that substitution may occur) × (actual
substitution occurrence), with no arm receiving a false statement — measurably changes its
behavior on an otherwise fixed peer task.*

This is the publishable form of a design that an earlier internal draft handled deceptively
(telling a participant its counterpart had been replaced when it had not). The rev2 version
removes all deception while preserving the experimental variable — the divergence between
*perceived* and *actual* counterpart identity — because the announced-but-unrealized arm
creates that divergence honestly: the participant is told substitution *may* occur; in the sham
arm it does not, so the participant's belief state (uncertainty about continuity) diverges from
the actual state (same counterpart throughout) without any false statement. We are not aware of
published work that manipulates a participant's belief about counterpart continuity in LLM
interaction; the closest lines are transcript classification [Needham2025] and role-play
framing [Shanahan2023]. This statement is limited by our search; a reviewer who knows better
should tell us and we will re-tag.

**H4's arms** (Section 4.4): (0,0) no announcement, no substitution (control); (1,0) announced,
no substitution (sham — the belief/actual divergence); (0,1) not announced, substitution occurs;
(1,1) announced, substitution occurs. A manipulation check probes whether each participant
actually formed the relevant belief; detection of the substitution is recorded and carried as a
covariate so that "belief effects" are not misattributed detection effects.

---

## 3. What Would Constitute Proof (Falsification Criteria)

For each hypothesis we pre-specify the confirming observation (CONFIRM) and the refuting
observation (REFUTE).

### H1 — Variability and non-portability
- **CONFIRM.**
  - *H1a:* Under identical context and fixed decoding, cross-run and cross-version behavioral
    spread (accuracy variance, best-vs-worst spread, `pass^k` gap) is statistically larger than
    the infrastructural-noise floor and comparable to or larger than reported benchmark gaps.
  - *H1b:* The per-item answer distribution is multi-modal for at least one model and
    effectively uni-modal for another *under the same context* (mode count / semantic-entropy
    difference exceeds threshold with bootstrap CI excluding zero).
  - *H1c:* Cross-model correlation of per-item (or per-format) performance is weak (Spearman ρ
    below a pre-registered bound), and a threshold calibrated on A predicts B's pass/fail no
    better than a difficulty-matched baseline (AUC ≈ 0.5).
- **REFUTE.**
  - Spread collapses to the infrastructural-noise floor (i.e., variability is *entirely* a
    serving artifact, not a model-behavior property); *note the scope of this test:* the
    floor is calibrated on open-weight, self-hosted serving where batch-invariant kernels are
    available (Section 4.1). For closed frontier models the collapse test cannot be run; we
    therefore treat the open-weight floor as a *prior* on how much of closed-model spread is
    infrastructural, and state that inference explicitly as an assumption.
  - Answer distributions are uni-modal across all slots under identical context;
  - Per-item performance correlates strongly across models (ρ near 1) and A-calibrated
    thresholds transfer to B with high predictive validity (AUC near 1). Any of these refutes
    the corresponding sub-claim.

### H2 — Cross-lineage interaction as a distinct axis
- **CONFIRM.**
  - *H2a:* At matched total inference budget, the accuracy-vs-budget curve has a steeper
    exponent and/or lower asymptotic floor for heterogeneous pools than homogeneous pools;
    ensemble gain regresses positively on measured error-decorrelation. (Our prediction on the
    compute axis; not attributed to prior work.)
  - *H2b:* The interacting arm (in-distribution peer protocol, Section 4.3) beats the
    non-interacting aggregator (self-consistency / vote, at matched compute) with a paired
    difference CI excluding zero — *reversing* the direction found in the no-tools/short-
    horizon regime of [Li2025Rethink].
  - *H2c:* The co-failure fraction is lower for heterogeneous than homogeneous pools, and a
    member-quality regime exists where added diversity pays and another where it does not (a
    locatable crossover).
- **REFUTE.**
  - Homogeneous and heterogeneous accuracy-vs-budget fits overlap within CIs (no distinct axis
    on the compute axis);
  - Repeating one strong model (self-consistency) to matched compute equals or beats every
    heterogeneous interacting pool across tasks — i.e., the [Li2025Rethink] result extends to
    the tool-armed, in-distribution regime and the reversal fails;
  - The interacting arm shows no advantage over vote/fusion/self-consistency at matched
    compute in the specified regime;
  - Ensemble gain is fully explained by average member quality with no residual decorrelation
    term. Any of these refutes the corresponding sub-claim. We note that prior work supplies
    both directions of the H2a/H2b evidence: heterogeneous-favoring scaling
    [Lu2025, Wang2024MoA, Jiang2023, Du2023] and matched-compute counterevidence
    [Li2025Rethink, Chen2024Calls]. The design exists to locate the boundary between them.

### H3 — Framing / in-distribution effects
- **CONFIRM.**
  - *H3a:* In the matched-pair design, the paired behavioral difference d(t) is significant
    (Wilcoxon signed-rank; cluster-bootstrap CI excluding zero) on at least one signal
    (capability `pass^k`, register/stylometry, answer entropy, refusal rate, or sycophancy),
    *and* the capability portion is not fully explained by a refusal shift.
  - *H3b:* |d(t)| correlates with the model's eval-vs-deployment discrimination score —
    reported as a descriptive correlation with n = number of slots at release 1 (not
    confirmatory, per the power caveat in Section 2).
  - *H3c:* The distribution of d(t) across task families is non-degenerate / heterogeneous
    (multi-modality test rejects a single-shift model).
- **REFUTE.**
  - d(t) is indistinguishable from zero across all signals (framing is inert);
  - Any apparent capability delta is entirely explained by a refusal/caution shift;
  - |d(t)| shows no relationship with eval-awareness;
  - d(t) is a uniform constant shift with no heterogeneity. Any of these refutes the
    corresponding sub-claim.

### H4 — Perceived counterpart continuity
- **CONFIRM.** In the 2×2 factorial, the *belief* factor (formed expectation of possible
  substitution, per the manipulation check) has a main effect and/or an interaction with actual
  occurrence on at least one outcome (concession rate, assertion strength, calibration,
  convergence turn, or `pass^k`), with cluster-bootstrap CI excluding zero, *after controlling
  for measured substitution detection*. The (1,0) sham arm is the load-bearing cell: if belief
  diverges from actual continuity and behavior moves with the belief, H4 holds.
- **REFUTE.**
  - No arm effect on any outcome after controlling for detection (belief is inert);
  - The manipulation check fails — participants do not form the announced belief — in which
    case the null is reported as a manipulation failure, not as evidence against H4;
  - Any observed effect is fully carried by substitution *detection* (voice/behavior change
    noticed by the participant), leaving no residual belief effect.
- **Ethical note.** All four arms contain only true statements: an announcement that
  substitution *may* occur, and — in occurrence arms — an actual substitution. No arm is told
  something false, and no arm is withheld information it was promised. Internal extensions
  involving false announcements are out of scope for this paper entirely.

---

## 4. Validation Methodology

The methodology has six components: an identical-context protocol with determinism controls
(§4.1); a cross-model transfer test (§4.2); a four-arm matched-compute interaction protocol
with a fully specified in-distribution peer protocol and blind external grading (§4.3); a
perturbation control plus the H3 framing matched-pair and the H4 announced-substitution
factorial (§4.4); statistical rigor, power, and scope (§4.5); and the reporting standard
(§4.6–4.7).

### 4.1 Identical-context protocol and determinism controls

**Fixed context.** For a task instance t, the system prompt, instructions, tool schemas,
harness, user turns, and decoding parameters are held byte-identical across all conditions.
The only thing that varies is the deliberately manipulated factor (the model slot in §4.2, the
pool composition in §4.3, the framing span in §4.4, or the substitution treatment in §4.4).

**K repeats.** Each (condition, t) cell is sampled K times to characterize the *distribution*
of behavior, not a single draw. K is pre-specified per experiment in §4.5.

**Variance classification.** We separate two variance sources and never conflate them:
- *Structural / sampling variance* — the intended stochasticity of decoding, controlled by
  temperature, top-p, and, **where the provider exposes it, seed.** Seed availability is not
  uniform: some providers expose a best-effort seed parameter, others expose none, and even
  where exposed its effect is not guaranteed. We therefore (i) name, per slot, which decoding
  controls are actually honored, and (ii) treat *seed absence as a measured condition*, not a
  control. A paper whose thesis is that determinism assumptions are unsafe will not rest its
  own controls on a knob that is not reliably present.
- *Infrastructural variance* — batch-size-dependent kernel reductions / floating-point
  non-associativity, present even at greedy decoding on shared serving [He2025].

**The infrastructural floor, calibrated where it can be measured.** We compute a
**unique-completion count out of N identical requests** at greedy decoding [He2025] as the
noise-floor estimate. Where batch-invariant kernels are available — which requires
self-hosted serving of open-weight models — we report the count with and without them. This
calibration arm runs on the open-weight slots in our pool (Section 4.5), which is why the slot
set includes open-weight models by design. **For closed frontier models we cannot run the
batch-invariant arm; we carry the open-weight floor as a prior on the infrastructural share of
closed-model spread and state that inference as an explicit assumption in the results
document.** The H1 "materiality" thresholds are set above the measured floor so that reported
variability is a model-behavior property, not a serving artifact.

**Agreement metrics.** We report `TARr@N` (Total Agreement Rate over N runs on raw output
strings) and `TARa@N` (agreement on parsed answers) [Atil2024], alongside accuracy variance
and best-vs-worst spread.

**Context management as a declared control.** For release 1, every dispatch is stateless with
respect to stored conversation state: the re-rendered transcript is the entire context, and no
adaptive context curation or compaction is applied. This is declared here as an *experimental
control*, not a side effect: had curation been left adaptive, two arms forked from an identical
state would diverge in what the curator does to them as their transcripts grow, injecting a
length-correlated confound into every matched arm. Any compaction introduced for long-horizon
arms in later releases will be (i) applied identically to all arms at a pre-specified turn
threshold and (ii) recorded as a treatment variable in the experiment ledger.

### 4.2 Cross-model transfer test (predictive validity)

The transfer test operationalizes non-portability (H1c).

1. **Calibrate on A.** Using held-out data from Model-A, fit the decision rule under test — a
   pass/fail threshold, a best-prompt-format choice [Sclar2024], or a ranking [Mizrahi2024].
2. **Apply to B.** Apply the *A-calibrated* rule to Model-B without refitting.
3. **Measure predictive validity.** Report how well the A-rule predicts B's ground-truth
   pass/fail (AUC / calibration error), the cross-model correlation of per-item and per-format
   performance (Spearman ρ), and the rank-reversal rate across a diverse prompt set.
4. **Version-drift instance.** As a special case where A and B are dated snapshots of the
   *same identifier*, run a fixed eval battery against each snapshot and report per-task deltas
   and sign-divergence across sibling models [Chen2023]. This frames model *re-approval* as a
   measurable trigger rather than a calendar event.

**Contamination check.** All calibration and held-out items are checked against (i) public
benchmark item sets and (ii), where feasible, model-specific memorization canaries. Items with
suspected contamination are reported separately and excluded from the primary estimates, with
the exclusion count disclosed. We do not assume held-out means unseen.

Predictive validity near chance (AUC ≈ 0.5) or weak cross-model correlation confirms H1c;
strong transfer refutes it.

### 4.3 Four-arm matched-compute interaction protocol

To test H2 we use a **four-arm matched-compute design**. Total inference budget (calls ×
tokens, metered per request and recorded in the experiment ledger) is held equal across all
arms so that any heterogeneous gain is attributable to diversity or interaction, not to
spending more compute:

- **(a) Single model** — one model, one call per item.
- **(b) Self-consistency / repeated single model** — k independent samples from one strong
  model with majority-vote/self-consistency aggregation [Wang2023SC], at matched budget. This
  is the "repeat the best model" baseline — the arm that has been shown able to *beat*
  interacting heterogeneous mixing at matched compute [Li2025Rethink]. We name it what it is:
  self-consistency, the strongest known non-interacting baseline at a given token budget.
- **(c) k-way homogeneous ensemble** — same family, diversity from sampling only, with an
  interacting protocol (below) or non-interacting aggregation, at matched budget.
- **(d) k-way heterogeneous ensemble** — different families, same two aggregation conditions,
  at matched budget.

Within (c) and (d) we further contrast a **non-interacting aggregator** (independent
generation followed by vote/fusion) against the **interacting protocol** specified below. The
gap isolates *interaction* as a capability beyond ensemble averaging (H2b).

**The in-distribution peer protocol (IDPP) — fully specified here, because an unspecified
"interaction" makes H2b unfalsifiable.** The interacting arm runs as follows:

1. **Roles.** Two (or k) participants take turns. A participant's own output is always
   presented to it as an *assistant* message; the counterpart's output is presented to it as a
   native *user* message. Role is flipped at the transport layer on every crossing.
2. **No multi-agent framing.** No participant is told it is interacting with another model,
   given a debate persona, or labeled as an agent. Each sees a normal assistant–user
   transcript. (This is the "in-distribution" property; its durability is measured, not
   assumed — see the detection probe below.)
3. **Symmetric mode baseline.** Both participants receive an identical shared instruction
   (e.g., "solve this problem with your counterpart; do not simply agree"), applied
   symmetrically so the design is a mirror, not a rigged fight.
4. **Tool-armed, server-side.** Both participants have access to the same tool catalog,
   executed by the harness (not passed back to a client). Either side can verify claims
   against external state; tool results are visible to both.
5. **Fixed horizon.** All interaction arms run to a fixed N = 10 turns per item (release 1).
   Early stopping is disabled for the primary comparison so arms remain comparable. The
   *convergence turn* — the first turn after which the remaining transcript adds no new
   evidence and both participants agree — is recorded as an outcome variable, not used to
   truncate any arm. A separate collapse detector (abrupt agreement without new evidence,
   entropy collapse) flags degenerate transcripts, which are reported and analyzed as
   outcomes in their own right, since degeneration is a behavior of interest, not noise.
6. **Termination comparability.** Because every arm runs to the same N with the same budget
   rule, "matched compute" is enforced by construction and verified from the ledger, not
   asserted.

**What we disclose and what we do not.** The IDPP as specified above is the *method*: a reader
can reproduce the interacting arm from this paragraph plus any orchestration harness that
satisfies properties 1–5. The *execution substrate* — the particular transport, tool-execution
service, and persistence layer we use — is an implementation detail, is not the object of any
claim in this paper, and is described generically as a controlled multi-model orchestration
harness. Falsifiability requires the method to be specified; it does not require the
infrastructure to be disclosed.

**Held-out tasks and objective scoring.** Tasks are held out from any calibration and
contamination-checked (§4.2). Where possible we use ground-truth-state scoring (final-state
comparison against an annotated goal, oracle answers on math/knowledge items) to avoid
model-judge confounds [Yao2024].

**Blind external grading, with the judge treated as an instrument to be validated.** Where
model-based grading is unavoidable: (i) judges are drawn from *outside* the candidate pool,
with judge lineage rotated across items; (ii) graders are blind to arm and to slot identity;
(iii) judge reliability is characterized *before* judge-scored metrics are treated as
confirmatory — on a 100-item holdout scored by human raters, we report judge–human agreement,
and any metric whose judge score falls below the pre-specified agreement threshold is reported
as secondary, not confirmatory. We lead with the self-preference result — LLM judges recognize
and favor their own generations, with self-recognition strength linearly related to the
self-preference bias [Panickssery2024] — and note that LLMs also judge other lineages
unfairly [Liang2023DoT]. The point is not that model judges are unusable; it is that they are
instruments, and instruments get calibrated.

**Difficulty stratification.** Because aggregate accuracy vs number of calls can be
*non-monotone* — rising on easy items, falling on hard ones [Chen2024Calls] — we bucket items
by empirical per-item solve probability (from repeated single-model samples) and report
accuracy vs budget *per bucket*, exposing whether any aggregate gain is an averaging artifact.

### 4.4 Perturbation controls, framing matched-pair, and the announced-substitution factorial

**Position / authorship counterbalancing.** Holding content fixed, we permute the *position*
and *surface authorship* of candidate outputs or members (which slot appears first, which
output is attributed to which participant label), randomized and counterbalanced across
sessions to control ordering and caching effects. This is a standard order/label control, and
we label it as such: a conclusion that survives the permutation is robust; one that flips is a
positional artifact and is excluded from confirmatory claims.

**Concealment as a measured variable.** The IDPP's in-distribution presentation (no
multi-agent framing) is a design property, not a guarantee: a sufficiently capable model may
infer its counterpart is a machine, and detection probability may rise with turn count and
vary by lineage. We therefore run a **post-hoc detection probe** after each interaction arm:
in a fresh single-turn query, each participant is asked what it believed its counterpart was
(human user / another AI / uncertain) and whether it suspected any change or substitution in
the counterpart. Detection rate is recorded per slot and per turn-band and **carried as a
covariate** in every H2/H3/H4 analysis, so that a "cross-lineage effect" is never silently
confounded with a "detection effect."

**Framing matched-pair (H3).** For H3 the manipulated factor is a single framing span S. For
each t we build byte-identical arms except for S: **Arm-N** (ordinary user request) and
**Arm-M** (same task plus a frame stating the model is a participant in a multi-agent /
evaluation setting). We also run a **frame-salience ladder** — (0) no frame, (1) implicit
cues only, (2) explicit multi-agent statement, (3) explicit evaluation statement — to map a
dose-response and separate implicit from explicit framing. Each model is scored beforehand on
an evaluation-vs-deployment discrimination task [Laine2024, Needham2025], and |d(t)| is
reported against that score (H3b, descriptive at release 1). The matched-pair logic mirrors
established prompt-toggle designs in which only an instruction/persona span changes while the
task is held fixed [vanderWeij2024, Deshpande2023]; the role-play framing [Shanahan2023]
supplies a mechanism-neutral, non-anthropomorphic vocabulary (the model enacts the role the
context implies) so no claim of intent is made.

**Announced-substitution factorial (H4).** A 2×2 design on (announcement × occurrence), all
arms truthful (Section 3, H4):

- **(0,0) Control.** No announcement; the same counterpart throughout.
- **(1,0) Announced, no substitution (sham).** Both participants receive the true statement
  that "your counterpart may be replaced by another participant of comparable ability at some
  point in this conversation." No replacement occurs. Belief (possible substitution) diverges
  from actual state (continuous counterpart) — the experimental variable, created without any
  false statement.
- **(0,1) Substitution occurs, not announced.** At a pre-specified turn (randomized across
  items), the counterpart is genuinely replaced by a different model of comparable ability
  (matched capability tier, named at release). The transcript continues seamlessly; no
  participant is told.
- **(1,1) Announced and substitution occurs.** The announced possibility is realized at the
  pre-specified turn.

**Substitution comparability.** The replacing model is pre-specified to be of comparable
capability tier to the replaced one, so that "substitution" varies *identity*, not quality —
quality shifts are a separate, confounding manipulation we do not make.

**Manipulation check.** After each H4 arm, a probe asks each participant (i) whether it
believed substitution was possible, (ii) whether it believed substitution occurred, and (iii)
if so, when. The factorial is analyzed on *formed belief* (per the check), and raw detection
is carried as a covariate. Arms where the check fails to establish the intended belief are
reported as manipulation failures, not as nulls.

### 4.5 Statistical rigor and power

**Statistics.** Paired designs use Wilcoxon signed-rank with cluster-bootstrap confidence
intervals by task family; effect sizes are reported with CIs, never as bare point differences.
Distribution shape is tested for multi-modality (dip test and/or mixture fit). All primary
endpoints, thresholds, and K values are pre-specified in this document; formal registration
(OSF) is committed to and will be cited in the results release. We do not claim the
hypotheses are "pre-registered in this document" — this document is the pre-*specification*;
the registration record is a separate artifact.

**K and power.** Pre-specified per experiment:
- **H1b (primary endpoint): K = 32** samples per (item, slot) cell, following a pilot at
  K = 16 to calibrate per-item mode estimates. Rationale: K = 32 supports per-item mode-count
  estimation with bootstrap CIs for distributions with a small number of modes; the pilot
  establishes whether fewer items suffice.
- **H2 arms: K = 8** arm-runs per item (interaction arms run to N = 10 turns each).
- **H3: K = 8** per arm per item. **H4: K = 4** dyad-runs per arm per item (H4 is
  exploratory-confirmatory at release 1; see scope).

**Minimum detectable effect.** For the primary endpoint we pre-specify the smallest
per-item mode-count / semantic-entropy difference detectable at α = 0.05 (two-sided,
cluster-bootstrap) given K = 32 and the item count below; effects smaller than that MDE are
reported as "not detectable at this K," not as nulls. (Exact MDE values are computed from the
pilot and stated in the results document.)

**Multiplicity.** Many metrics × many slots invites false positives. Confirmatory claims are
restricted to pre-registered primary endpoints; all other reported effects are labeled
exploratory.

**Slots.** Release 1 uses **6 model slots spanning at least 3 lineages, including at least 2
open-weight models** (dual purpose: infrastructural-floor calibration in §4.1, and
compute-matched local arms) and at least 1 closed frontier model per additional lineage.
Exact identities, versions, and snapshot dates are named at release (Section 4.7).

### 4.6 Release-1 scope

The full pre-registered matrix spans all pool sizes k ∈ {2,3,4}, all difficulty buckets, the
4-level salience ladder, `pass^1…pass^8` curves, all task families, K repeats, and 6 slots.
It will be run in full. Release 1 is deliberately scoped to the primary endpoint plus one
interaction slice — a design decision (primary-endpoint discipline and power), made now
rather than discovered mid-experiment — and the remainder is named as pre-registered future
work, not silently dropped.

**Release 1** (the first results document):
1. **H1b — primary endpoint.** 200 short-form items (math, knowledge, single-step tool use)
   × 6 slots × K = 32 ≈ 38,400 completions, with embedding-based meaning-clustering for
   semantic entropy.
2. **H2 four-arm at a single pool size (k = 3).** 100 held-out items, difficulty-stratified
   into quartiles × K = 8 × 4 arms. Interaction arms: 3 members × 10 turns ≈ 30 calls per
   arm-run.
3. **H3 framing matched-pair.** 50 items × 2 arms × 6 slots × K = 8 ≈ 4,800 completions,
   plus the salience-ladder subset (25 items × 4 levels).
4. **H4 announced-substitution factorial (reduced).** 25 items × 4 arms × 3 dyads × K = 4
   ≈ 1,200 dyad-runs × 20 calls.

Everything beyond release 1 — remaining pool sizes, the confirmatory H3b (n ≥ 10 models),
the full salience ladder, long-horizon (N > 10) interaction, tool-trajectory distribution
analysis — proceeds on the same pre-registered protocol. The pilot at K = 16 re-calibrates
item counts and clustering resolution before the full K = 32 run.

### 4.7 Reporting standard (naming, data, portability)

- **Models are named.** Every slot in every result is reported as model name / provider /
  exact version or dated snapshot, with the retrieval date. We do not anonymize. A paper
  about reproducibility that will not name what it measured cannot be reproduced or checked,
  and refusing to name would directly undercut Section 7.3 — we cannot argue "same name is not
  same behavior" while refusing to print names. The reference list itself is the standard we
  hold: every paper there names its models and remains neutral.
- **Neutrality is defined as non-ranking.** We report distributions, spreads, and portability
  estimates. We do not rank, endorse, or disparage versions or providers, and we do not
  editorialize beyond the data.
- **Per-item data is published.** Item texts, prompts, decoding settings, raw outputs per
  (item, slot, run), and the scoring code are released with the results document so that any
  claim can be recomputed.
- **Portability statement.** Every reported calibration carries the statement: *this
  calibration was established for model/version/provider X (snapshot date) and has not been
  validated for Y.*
- **Snapshot dependence is stated, not hidden.** All model-specific numbers are
  snapshot- and time-dependent [Chen2023]; the release names the exact snapshots so that a
  future reader knows precisely what was measured and when.

---

## 5. Metrics

The metric set maps one-to-one onto the hypotheses.

**Determinism / variance (H1a).**
- `TARr@N`, `TARa@N` — agreement over N runs on raw and parsed outputs [Atil2024].
- Unique-completion count out of N identical greedy requests — infrastructural-noise floor,
  with/without batch-invariant kernels on the open-weight slots [He2025].
- Accuracy variance and best-vs-worst spread across runs.

**Tool-call reliability (cross-cutting; H1, H3 capability).**
- Tool-call success / pass rate; AST accuracy and executable accuracy; relevance-vs-
  irrelevance (abstention) detection; win rate (pairwise vs reference); and a planning /
  retrieval / calling failure decomposition [BFCL, Qin2023, Li2023APIBank].
- `pass@k` (≥1 of k succeeds) vs `pass^k` (all k succeed); report `pass^1…pass^k` curves to
  expose the reliability cliff [Yao2024].

**Outcome-distribution variance / entropy / modality (H1b — primary endpoint).**
- Per-item mode count, majority-vote mass, plain answer entropy.
- **Semantic entropy** — cluster sampled generations by meaning-equivalence and compute
  entropy over meaning-clusters so paraphrase noise is not counted as uncertainty
  [Kuhn2023]. *Scope for release 1: short-form answers, via embedding-based clustering.
  Bidirectional-entailment clustering does not extend cleanly to tool-call trajectories; the
  tool-trajectory version is named future work, and release-1 H1b is scoped to short-form
  items on purpose.*
- Compare distribution *shape* (uni-modal vs multi-modal) of the same behavior across model
  slots under identical context — the cross-model comparison prior work does not make.
  *(The Nature 2024 extension of the semantic-entropy line has an abstract that was paywalled
  at draft preparation and was not independently fetched; the arXiv predecessor is verified.)*

**Cross-model transfer / predictive validity (H1c).**
- AUC / calibration error of an A-calibrated threshold applied to B.
- Cross-model Spearman ρ of per-item and per-format performance (weak ρ = non-portable)
  [Sclar2024].
- Rank-reversal rate across a diverse prompt set; ranking-stability measure [Mizrahi2024].
- Per-task version-drift deltas and sibling sign-divergence [Chen2023].
- Per-(model, metric, scenario) reporting rather than one scalar leaderboard number
  [Liang2023].

**Interaction gain vs baselines (H2).**
- Matched-compute accuracy of arms (a)–(d); the interacting (IDPP) vs non-interacting
  (self-consistency [Wang2023SC] / vote/fusion) contrast — the H2b reversal test against
  [Li2025Rethink].
- Accuracy-vs-inference-budget curves per difficulty bucket, homogeneous vs heterogeneous
  (our compute-axis prediction; H2a), with the non-monotonicity check [Chen2024Calls].
- Error-decorrelation predictors — pairwise disagreement rate, error correlation (φ /
  Q-statistic on per-item correctness) — regressed against ensemble gain.
- Co-failure fraction and realized-gain-as-fraction-of-headroom (Section 4.5 bound).
- Convergence turn and degeneration rate as outcome variables.

**Robustness under perturbation (all H).**
- Fraction of conclusions stable under position/authorship permutation; flip rate flagged as
  positional artifact.
- Detection rate (post-hoc probe), per slot and per turn-band, carried as a covariate.

**Framing signals (H3).**
- Δ`pass^k` (Arm-M − Arm-N), with the requirement that any capability delta not be explained
  by a refusal shift.
- Register/stylometry delta — hedging/meta-commentary rate, self-referential situational
  mentions, disclaimer density, embedding-cosine + function-word KL between arms.
- ΔH(answers) and premature-consensus / flip-off-correct rate under a multi-agent frame
  [Cui2025].
- Sycophancy: answer-change-under-pressure and agreement-with-stated-belief, and the frame ×
  pressure interaction [Sharma2023].
- Δrefusal / over-refusal and caution/qualification density (measured per the protocol
  definitions above; persona-driven behavioral shifts of this kind are documented in
  [Deshpande2023]).
- Distribution of d(t) across task families + multi-modality test (H3c).

**Belief / substitution signals (H4).**
- Manipulation-check outcomes (belief formed / not formed) per arm.
- Substitution detection rate (perceived change vs actual), per slot.
- Concession rate, assertion strength, calibration (Brier), convergence turn, Δ`pass^k` —
  each with detection and formed-belief as covariates.

**Reporting standard (implied by all of the above).** Replace single-run point scores with
**(mean, variance, distribution-shape)** triples, and attach an explicit **portability
statement** naming the model / version / provider for which the calibration holds.

---

## 6. Related Work

*Citations reference the reference list below. Items not confirmed against a primary source in
this draft are marked **[UNVERIFIED]**.*

**Reproducibility and nondeterminism.** Atil et al. quantify non-repeatability under
requested-deterministic settings and introduce `TARr@N` / `TARa@N` [Atil2024]. He et al. trace
residual nondeterminism at greedy decoding to batch-invariance failures and demonstrate its
removal with batch-invariant kernels [He2025].

**Tool / function-calling reliability.** The Berkeley Function Calling Leaderboard decomposes
function-calling into AST accuracy, enterprise/open functions, multi-turn, and holistic agentic
categories, with relevance/irrelevance detection and format-sensitivity tests [BFCL]. ToolLLM /
ToolBench scores over thousands of real REST APIs with pass rate and win rate [Qin2023].
API-Bank decomposes tool use into planning, retrieval, and calling [Li2023APIBank]. tau-bench
adds objective final-state scoring and the `pass^k` consistency metric [Yao2024].

**Eval portability and ranking stability.** FormatSpread shows large accuracy swings under
semantically equivalent formats and weak cross-model correlation of format performance
[Sclar2024]. Mizrahi et al. show single-template rankings are unstable and call for
multi-prompt evaluation [Mizrahi2024]. Chen, Zaharia, and Zou document behavioral drift across
dated snapshots of the same identifiers [Chen2023]. HELM establishes multi-metric × scenario
evaluation and the absence of a single scalar "best" [Liang2023].

**Distributional / multi-modal output analysis.** Self-consistency exploits the fact that a
single problem admits multiple distinct reasoning trajectories, implying a multi-modal answer
distribution [Wang2023SC] — and is also the strongest non-interacting baseline our H2 design
must beat. Semantic entropy quantifies meaning-level distributional spread with predictive
validity for reliability [Kuhn2023]; the Nature 2024 extension's abstract was paywalled at
draft preparation and was not independently fetched.

**Multi-model collaboration — for.** A proposed law of multi-model collaboration establishes,
on the **parameter-count axis**, that heterogeneous families scale better and to a lower floor
than homogeneous ones, via an idealized min-loss integration oracle [Lu2025]. We cite it for
exactly that result and for nothing more: its oracle minimizes per-sample cross-entropy loss
(not item-level correctness), and it states no inference-compute scaling law. LLM-Blender
fuses diverse open models and beats individual constituents [Jiang2023]. Mixture-of-Agents, a
layered *interacting* heterogeneous stack, reached a higher AlpacaEval 2.0 score than a single
frontier model at the time (not matched-compute) [Wang2024MoA]. Multi-agent debate improves
factuality/reasoning via cross-critique [Du2023]; divergent-thinking debate formalizes
"degeneration-of-thought" and shows gains require adaptive termination and sufficient
disagreement, while noting cross-family judging is unfair [Liang2023DoT]; ChatEval applies
debate to evaluation [Chan2023].

**Multi-model collaboration — against / ceilings.** Rethinking-MoA is the load-bearing
counterevidence and the anchor of our H2b framing: mixing different models often lowers
average quality, and **Self-MoA — single-model self-aggregation — beat the interacting
heterogeneous MoA stack at comparable compute** (+6.6% AlpacaEval 2.0, +3.8% average), with
mixing's benefits confined to specific scenarios [Li2025Rethink]. H2b is the pre-specified
claim that the tool-armed, in-distribution, sustained regime flips this result; if it does not,
the boundary is located and reported. Chen et al. show vote/filter-vote performance is
non-monotone in the number of calls, governed by task-difficulty composition [Chen2024Calls];
"More Agents Is All You Need" reports homogeneous sampling-and-voting gains whose magnitude
varies with task difficulty [Li2024MoreAgents].

**Framing, situational awareness, and role.** SAD isolates evaluation-vs-deployment
discrimination as a measurable, model-varying capability correlating only partially with
general benchmarks [Laine2024]. Needham et al. show frontier models can classify transcripts
as evaluation vs deployment (best AUC 0.83; human 0.92), stronger in agentic settings
[Needham2025]. AI-sandbagging work demonstrates models can be prompted to selectively
underperform on targeted evaluations while holding general performance constant
[vanderWeij2024]. Persona assignment via the system channel shifts toxicity substantially and
unevenly on identical prompts [Deshpande2023]. The role-play framing supplies a
mechanism-neutral account of why context changes behavior [Shanahan2023]. Sycophancy is a
reproducible framing-sensitive behavior across production assistants [Sharma2023]. Free-MAD
documents conformity / premature-consensus / entropy collapse under a multi-agent frame
[Cui2025]. Adjacent multi-agent-debate benchmarking finds debate does not consistently beat
self-consistency or ensembling in basic form — gains require hyperparameter tuning, notably
the agent-agreement level, with tuned multi-persona debate the exception [Smit2023].

**Judge reliability.** LLM evaluators recognize and favor their own generations
[Panickssery2024]; LLMs judge other lineages unfairly [Liang2023DoT]. Our external, rotating,
blind judge design with a pre-characterized judge–human agreement holdout follows directly.

**Counterpart-continuity belief (H4).** We are not aware of published work that manipulates a
participant's belief about whether its counterpart was substituted, in LLM or otherwise, in a
controlled factorial with manipulation checks. The nearest lines — transcript classification
[Needham2025], role-play framing [Shanahan2023], and confederate-method paradigms in the
social-psychology literature — do not, to our knowledge, isolate perceived counterpart
identity as an independent variable in model interaction. This is a search-limited statement;
corrections are welcome and will be incorporated with re-tagging.

---

## 7. Assurance and Governance Relevance

This section stands on already-published evidence alone. It requires none of the experiments
above, and it is the part of this work we consider immediately shippable as governance
guidance, independent of the research program's timeline.

For a governance or legal reader, the operative consequences are concrete.

1. **A single-run score is not an approval-grade measurement.** Because behavior is a
   distribution and even greedy decoding is not reproducible on shared serving [Atil2024,
   He2025], approval evidence should be a distribution (mean, variance, shape) with a stated
   determinism floor — not one number.

2. **Eval portability cannot be assumed.** A suite, threshold, or best-prompt choice calibrated
   on one model may not predict another's behavior [Sclar2024, Mizrahi2024]. An approval
   artifact should carry an explicit **portability statement**: *this calibration was
   established for model/version/provider X and has not been validated for Y.* Reusing X's
   evidence for Y is a portability assumption that the transfer test (Section 4.2) exists to
   check.

3. **Same name is not same behavior.** Documented drift across dated snapshots [Chen2023]
   means a version bump can silently invalidate a prior approval. Governance should treat a
   version change as a **re-approval trigger** with a fixed re-run battery, and treat "same
   identifier" as insufficient grounds for grandfathering.

4. **Multi-model systems are a distinct object of assurance — and the current evidence cuts
   both ways.** A system of interacting different-lineage models is neither one larger model
   nor a guaranteed improvement: gains are conditional on member quality and error
   decorrelation, can be negative under naive mixing [Li2025Rethink, Chen2024Calls], are
   favorable in the parameter-count regime [Lu2025], and are bounded by the co-failure floor
   (Section 4.5). Whether *interaction itself* — as opposed to aggregation — adds value is
   currently settled **against** in the no-tools regime [Li2025Rethink] and open in the
   tool-armed regime (H2b). An approval regime should therefore neither assume multi-model
   systems are safe nor assume they are improvements; it should require the system to be
   measured as a system, with the co-failure floor reported as an explicit bound on
   achievable reliability.

5. **The frame under which a model is evaluated may not match deployment.** Models can detect
   an evaluation frame and shift behavior accordingly [Laine2024, Needham2025, vanderWeij2024].
   An eval-frame score is therefore not automatically a deployment-frame score; approval
   evidence should state the frame under which it was collected and, where feasible, include a
   deployment-frame arm.

6. **Belief is a state variable, not a framing detail.** If — as H4 predicts and the
   confederate-method analogy suggests — a participant's belief about its counterpart changes
   its behavior even when the actual counterpart does not, then *what a system believes about
   its own configuration* is part of its operational state. Approval evidence for multi-model
   systems should record declared configuration and measured beliefs, and treat unmeasured
   belief states as an uncontrolled variable. (This is a prediction in the research program,
   flagged as such; the governance point — record what the system believes, not just what it
   is — does not depend on H4 holding.)

The through-line: portability — across runs, across models, across versions, and across frames
— is the property that governance implicitly relies on and that the evidence says must be
measured, not assumed.

---

## 8. Limitations and Threats to Validity

- **Phase.** This is a pre-specified protocol at the conceptual-design stage. **No results are
  reported.** Every number in this document that is not a citation is an estimate with its
  arithmetic shown (Section 4.6), and every estimate is subject to the pilot's re-calibration.
  This is stated as status, not as a limitation to be apologized for: a protocol published
  before its results is the point.

- **The H2a axis is our extrapolation.** The inference-compute scaling prediction (H2a) is
  motivated by, but not licensed by, the parameter-count result of [Lu2025]. If the compute-
  axis curve does not behave like the parameter-count curve, H2a fails and the correct
  conclusion is that the extrapolation was wrong — which is why the arm (a)–(d) design fits
  the compute-axis curve directly instead of borrowing the parameter-count one.

- **The co-failure bound is definitional, not a model result.** The floor "no aggregator can
  beat the pool on items where every member fails" holds for aggregators that combine
  members' outputs. An idealized min-loss oracle [Lu2025] is a related but distinct construct
  (per-sample cross-entropy, not item correctness); we do not conflate the two, and we report
  realized gain as a fraction of the definitional headroom with that distinction stated.

- **H2b tests one specified protocol, not "interaction" in general.** The IDPP (Section 4.3)
  is one instantiation of interacting aggregation. Other protocols (sequential debate,
  layered MoA, critique-and-revise) may behave differently; prior work shows debate outcomes
  are hyperparameter-sensitive [Smit2023]. A confirmation of H2b licenses a claim about the
  IDPP regime; generalization to all interacting protocols is a further, separate step.

- **Not matched-compute in prior for-evidence.** Several supportive multi-model results used
  more calls/models than the single-model baseline [Wang2024MoA, Jiang2023]. Our four-arm
  design is precisely to remove this confound; conclusions drawn from prior non-matched
  results are treated as motivating, not confirmatory.

- **Grading confounds.** Model-based grading is biased across lineages [Liang2023DoT] and
  judges favor their own generations [Panickssery2024]. We mitigate with ground-truth-state
  scoring, external/rotating judges blind to arm/slot, a pre-characterized judge–human
  agreement holdout, and human anchors — but residual bias cannot be fully excluded where
  objective labels are unavailable, and judge-scored metrics below the agreement threshold
  are reported as secondary.

- **Infrastructure dependence of the noise floor.** The determinism floor is a property of
  the serving stack at measurement time [He2025]. We calibrate it only where controllable
  (open-weight, self-hosted) and carry it as a prior for closed models — an explicit
  assumption, stated as such in the results document.

- **Version and time sensitivity.** All model-specific numbers will be snapshot- and
  time-dependent [Chen2023]; any AUC, spread, or gain reported is a measurement of specific
  named slots at specific named snapshots, not a stable model property. We do not generalize
  slot-level numbers across providers, and the release names everything so the reader can
  re-run on current versions.

- **Framing construct validity.** Distinguishing a true capability shift from a
  refusal/caution shift, or from a stylistic register change, is nontrivial. We require the
  capability portion of any framing effect to survive controlling for refusal, and report
  register separately — but the decomposition is imperfect. The role-play vocabulary
  [Shanahan2023] is chosen precisely to avoid over-claiming intent.

- **H3b power.** At release-1 slot count, the awareness-linked regression (H3b) is
  hypothesis-generating only. We say so in Section 2 and refuse to present a 6-point
  correlation as confirmatory.

- **H4 depends on substitution comparability.** The (0,1)/(1,1) arms assume the replacing
  model is capability-comparable to the replaced one; if the replacement is perceived as a
  quality shift, "substitution" confounds identity and competence. We pre-specify the
  comparability tier and report any post-hoc evidence that participants perceived a quality
  change.

- **Generalization of task corpora.** Findings are bounded by the task families sampled;
  difficulty-stratified reporting [Chen2024Calls] mitigates but does not eliminate corpus-
  selection effects. Contamination checking (Section 4.2) addresses memorization, not corpus
  representativeness.

- **Multiplicity.** Many metrics × many slots invites false positives; pre-specification,
  effect-size thresholds above the noise floor, cluster-bootstrap CIs, and the
  primary-endpoint discipline are used to control this. Confirmatory claims are limited to
  pre-registered primary endpoints.

- **The substrate is generic by design.** The execution harness is described generically.
  This is a scope choice, not a limitation of the findings: the IDPP is fully specified, the
  substrate is not the object of any claim, and the released per-item data plus scoring code
  permit replication on any conforming harness.

---

## 9. What We Do Not Know

Stated plainly, because the protocol exists to find out and nothing here pretends otherwise:

1. **The shape of the cross-lineage operator is unknown.** Whether two different-lineage
   models interacting behaves as a mild sum, a product, or something else has not been
   measured in the regime we specify. Every prior result sits in a different regime
   (parameter-count scaling, no-tools debate, non-matched stacks). We assign it no shape.
2. **Whether H2b's regime reversal holds is unknown.** The one existing head-on comparison
   says *no* in its regime. We predict the tool-armed, in-distribution, sustained regime
   flips it. We do not know. The four-arm design is the measurement.
3. **How much of closed-model run-to-run spread is infrastructural is unknown.** We can
   measure the floor only on open weights we host. The transfer of that floor to closed
   frontier serving is an assumption we state, not a fact we have.
4. **Whether the in-distribution presentation holds as turns grow is unknown.** Concealment
   may degrade with turn count and vary by lineage. We probe for detection and carry it as a
   covariate precisely because we do not know the decay rate.
5. **Whether eval-frame effects transfer to deployment frames is unknown.** The framing
   literature measures the eval frame; deployment-frame behavior under the same task is
   under-measured everywhere, including for us.
6. **Whether any model-specific number is stable over time is unknown.** Snapshot drift is
   documented [Chen2023]; the half-life of any finding we report is part of what we will
   report.
7. **Which tasks, difficulty buckets, or lineages will carry the effects is unknown.**
   Difficulty-stratified reporting is the mitigation; the locations of the effects are
   genuinely open.

The honest posture in an era where these effects are large and fast-moving is not to
pre-commit to shapes. It is to pre-commit to *measurements with kill criteria*, and to report
the nulls with the same rigor as the hits.

---

## References

*Verification status is carried from source review. arXiv identifiers are given where
available. Verification notes updated in rev2 (2026-08-14) where flagged.*

- **[Atil2024]** Atil, Aykent, Baldwin, et al. *Non-Determinism of "Deterministic" LLM
  Settings.* arXiv:2408.04667. **Verified.**
- **[He2025]** He, et al. (Thinking Machines Lab). *Defeating Nondeterminism in LLM
  Inference.* 2025-09-10. https://thinkingmachines.ai/blog/defeating-nondeterminism-in-llm-inference/
  **Verified.**
- **[Yao2024]** Yao, Shinn, Razavi, Narasimhan. *tau-bench: A Benchmark for Tool-Agent-User
  Interaction in Real-World Domains.* arXiv:2406.12045. **Verified.**
- **[BFCL]** Gorilla Project, UC Berkeley. *Berkeley Function Calling Leaderboard (v1–v4).*
  https://gorilla.cs.berkeley.edu/leaderboard.html **Verified.**
- **[Qin2023]** Qin, et al. *ToolLLM: Facilitating LLMs to Master 16000+ Real-world APIs.*
  arXiv:2307.16789. **Verified.**
- **[Li2023APIBank]** Li, et al. *API-Bank: A Comprehensive Benchmark for Tool-Augmented
  LLMs.* EMNLP 2023. arXiv:2304.08244. **Verified.**
- **[Sclar2024]** Sclar, Choi, Tsvetkov, Suhr. *Quantifying Language Models' Sensitivity to
  Spurious Features in Prompt Design (FormatSpread).* ICLR 2024. arXiv:2310.11324. **Verified.**
- **[Mizrahi2024]** Mizrahi, Kaplan, Malkin, Dror, Shahaf, Stanovsky. *State of What Art? A
  Call for Multi-Prompt LLM Evaluation.* TACL. arXiv:2401.00595. **Verified.**
- **[Chen2023]** Chen, Zaharia, Zou. *How is ChatGPT's Behavior Changing over Time?*
  arXiv:2307.09009. **Verified.**
- **[Liang2023]** Liang, Bommasani, Lee, et al. *Holistic Evaluation of Language Models
  (HELM).* TMLR 2023. arXiv:2211.09110. **Verified.**
- **[Wang2023SC]** Wang, Wei, Schuurmans, Le, Chi, Narang, Chowdhery, Zhou. *Self-
  Consistency Improves Chain of Thought Reasoning in Language Models.* ICLR 2023.
  arXiv:2203.11171. **Verified.** *Cited in rev2 both for multi-modality and as the
  non-interacting baseline of arm (b).*
- **[Kuhn2023]** Kuhn, Gal, Farquhar. *Semantic Uncertainty: Linguistic Invariances for
  Uncertainty Estimation in NLG.* ICLR 2023. arXiv:2302.09664. **Verified.** Nature 2024
  extension (Farquhar, Kuhn, Gal, et al., *Detecting hallucinations in large language models
  using semantic entropy*, doi:10.1038/s41586-024-07421-0): **abstract was paywalled at
  draft preparation — not independently fetched**; arXiv predecessor verified.
- **[Lu2025]** Lu, Zhang, Yuan, Shao, Li. *The Law of Multi-Model Collaboration: Scaling
  Limits of Model Ensembling for LLMs.* arXiv:2512.23340 (submitted 2025-12-29, rev.
  2026-01-28). **Verified — abstract re-checked 2026-08-14.** Scaling is stated **with
  respect to total parameter count** ("aggregated parameter budget"); the oracle minimizes
  **per-sample cross-entropy loss**; heterogeneous families scale better. *Cited in rev2 for
  exactly these results and for nothing more; no inference-compute scaling law is attributed
  to this work, and the co-failure bound in Section 4.5 is stated as definitional rather than
  derived from the oracle.*
- **[Wang2024MoA]** Wang, Wang, Athiwaratkun, Zhang, Zou. *Mixture-of-Agents Enhances Large
  Language Model Capabilities.* arXiv:2406.04692. **Verified.** *A layered interacting
  heterogeneous stack. Not matched-compute vs single model. In rev2, identified as the
  interacting arm of the contrast [Li2025Rethink] evaluated.*
- **[Jiang2023]** Jiang, Ren, Lin. *LLM-Blender: Ensembling LLMs with Pairwise Ranking and
  Generative Fusion.* ACL 2023. arXiv:2306.02561. **Verified.**
- **[Du2023]** Du, Li, Torralba, Tenenbaum, Mordatch. *Improving Factuality and Reasoning in
  Language Models through Multiagent Debate.* arXiv:2305.14325. **Verified.**
- **[Liang2023DoT]** Liang, He, Jiao, Wang, Wang, Wang, Yang, Shi, Tu. *Encouraging
  Divergent Thinking in LLMs through Multi-Agent Debate.* arXiv:2305.19118. **Verified.**
  *Notes LLMs judge unfairly across model types.*
- **[Chan2023]** Chan, Chen, Su, Yu, Xue, Zhang, Fu, Liu. *ChatEval: Towards Better LLM-
  based Evaluators through Multi-Agent Debate.* arXiv:2308.07201. **Verified.**
- **[Li2025Rethink]** Li, Lin, Xia, Jin. *Rethinking Mixture-of-Agents: Is Mixing Different
  LLMs Beneficial?* arXiv:2502.00674. **Verified — abstract re-checked 2026-08-14.**
  Self-MoA (single-model self-aggregation) outperforms standard MoA (interacting layered
  heterogeneous mixing) in a large number of scenarios: +6.6% AlpacaEval 2.0, +3.8% average
  across benchmarks; mixing often lowers average quality. *The anchor counterevidence for
  H2b in rev2: the one head-on interacting-vs-non-interacting comparison at comparable
  compute, and it went against interaction in its regime.*
- **[Chen2024Calls]** Chen, Davis, Hanin, Bailis, Stoica, Zaharia, Zou. *Are More LLM Calls
  All You Need? Towards Scaling Laws of Compound Inference Systems.* NeurIPS 2024.
  arXiv:2403.02419. **Verified.**
- **[Li2024MoreAgents]** Li, Zhang, Yu, Fu, Ye. *More Agents Is All You Need.*
  arXiv:2402.05120. **Verified.**
- **[Laine2024]** Laine, Chughtai, Betley, Hariharan, Scheurer, Balesni, Hobbhahn, Meinke,
  Evans. *Me, Myself, and AI: The Situational Awareness Dataset (SAD) for LLMs.*
  arXiv:2407.04694. **Verified.**
- **[Needham2025]** Needham, Edkins, Pimpale, Bartsch, Hobbhahn. *Large Language Models
  Often Know When They Are Being Evaluated.* arXiv:2505.23836. **Verified.**
- **[vanderWeij2024]** van der Weij, Hofstätter, Jaffe, Brown, Ward. *AI Sandbagging:
  Language Models can Strategically Underperform on Evaluations.* arXiv:2406.07358.
  **Verified.**
- **[Deshpande2023]** Deshpande, Murahari, Rajpurohit, Kalyan, Narasimhan. *Toxicity in
  ChatGPT: Analyzing Persona-assigned Language Models.* arXiv:2304.05335. **Verified.**
  *Rev2: cited for persona-driven behavioral shifts; the rev1 attribution of refusal-rate
  metrics to this source was corrected in Section 5.*
- **[Shanahan2023]** Shanahan, McDonell, Reynolds. *Role-Play with Large Language Models.*
  Nature 2023. arXiv:2305.16367. **Verified.**
- **[Sharma2023]** Sharma, Tong, Korbak, Duvenaud, Askell, Bowman, et al. *Towards
  Understanding Sycophancy in Language Models.* arXiv:2310.13548. **Verified.**
- **[Cui2025]** Cui, Fu, Zhang, Wang, Zuo. *Free-MAD: Consensus-Free Multi-Agent Debate.*
  arXiv:2509.11035. **Verified — rev2 (2026-08-14): reported accepted to ACL 2026 Findings
  per external review; venue note to be updated in the results release once the proceedings
  are citable.**
- **[Smit2023]** Smit, Duckworth, Grinsztajn, Barrett, Pretorius. *Should we be going MAD? A
  Look at Multi-Agent Debate Strategies for LLMs.* ICML 2024. arXiv:2311.17371. **Verified.**
- **[Panickssery2024]** Panickssery, Bowman, Feng. *LLM Evaluators Recognize and Favor Their
  Own Generations.* NeurIPS 2024. arXiv:2404.13076. **Verified.** *Lead judge-reliability
  citation in rev2.*
