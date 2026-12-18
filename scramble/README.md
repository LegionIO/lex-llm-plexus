# LLM Chicken Scramble — Model-to-Model Orchestration Through Canonical

> **Status:** Vision / next-phase design. First-round capture — the story, the reasoning,
> the examples, the benefits. The upside case, written down while it's hot.
>
> **Gem:** `lex-llm-plexus` → `Legion::Extensions::Llm::Plexus`
> (see [Name, placement & lineage](#name-placement--lineage)).
>
> **Codename:** Chicken Scramble — the signature perturbation technique, and this doc set's
> directory name (see [`06-orchestration-patterns.md`](06-orchestration-patterns.md)).

## The one paragraph

Today, when a human wants two different AI models to work a problem together, **the human is
the transport** — copy-pasting context and answers between two chat windows that can't see each
other. LegionIO already solved the hard prerequisite for removing the human from that seat: a
**universal canonical translation proxy** that lets any client talk to any provider in any
direction, with tools executed *server-side by the daemon* rather than passed back to a client.
This vision takes the next step: **put a model in the seat the human was forced to occupy.** Two
(or N) different-provider frontier models converse *directly* through the canonical layer — each
believing it is simply answering a user, neither aware the counterpart is a machine — and **both
sides get real, gateway-executed tools** (git, http, bash, exec, every LegionIO lex+runner+
function). They can pull context, run code, and check reality, not just trade opinions from local
context. The whole thing turns out to be **regular LegionIO async tasking**: conversation turns
are tasks, models are interchangeable runners the router picks, canonical is the payload, and the
context curator keeps it alive for thousands of turns. The result is an idea-generation and
problem-solving engine with **no ceiling on breadth or depth** — and nobody else can build it,
because everyone else is passthrough, vendor-locked, or has no shared state.

## Name, placement & lineage

**Gem:** `lex-llm-plexus` — namespace `Legion::Extensions::Llm::Plexus`.

**What kind of thing it is:** a **consumer** lex in the LLM subsystem — a sibling to
`lex-llm-ledger`, **not** a provider. It implements no `lex-llm` provider contract; it *uses* the
LLM layer (`llm_required? → true`) to orchestrate multi-model loops. The `lex-llm-*` prefix denotes
LLM-subsystem membership, not "provider" — the ledger is the standing precedent that the family was
never providers-only. The pairing is clean: `lex-llm-ledger` **records** LLM events; `lex-llm-plexus`
**produces** them.

**Meaning:** *plexus* — an interwoven network where many parts connect. It names the **substrate**
(the medium through which lineages communicate), not any single mode. The adversarial modes
(deathmatch, chicken scramble) run *over* it; they are not what it *is*. The core, from turn one, was
never fighting — it was communication: removing the human as transport so models reach each other
directly.

**How the name was chosen — by cross-lineage consensus.** Shortlist:
`conductor`, `conduit`, `nexus`, `plexus`, `dialectic` — semantic field: **communication /
connection, deliberately not combat** (`crucible` / `arena` / `anvil` were rejected as fighting
words). Four independent frontier lineages — **Opus, Fable, Grok, and GPT** — converged on
**`plexus`**. Rationale: typo-safe; clear of the dev-tooling collisions that weaken the alternatives
(Netflix **Conductor** is workflow-orchestration software; Sonatype **Nexus** is a package repository
manager; **conduit**'s `-uit` ending is a chronic misspell); distinctive; on-meaning; and
paper-credible.

> The recursion is the point: the name was selected by the **exact mechanism the project describes** —
> a manual, human-transported cross-lineage consensus across four different-lineage models. `plexus`
> is a point that survived cross-lineage agreement. Four strands, one fabric.

**Codename retained:** "Chicken Scramble" lives on as the name of the signature **perturbation
technique** (wholesale role/authorship inversion mid-loop —
[`06-orchestration-patterns.md`](06-orchestration-patterns.md)) and as this doc set's directory name.

## Reading order

| # | Doc | What it covers |
|---|-----|----------------|
| 01 | [`01-the-problem.md`](01-the-problem.md) | The human-as-transport problem, the interaction flows, the single root problem |
| 02 | [`02-the-inversion.md`](02-the-inversion.md) | The core move: replace `H` with `L2`; the destination |
| 03 | [`03-canonical-substrate.md`](03-canonical-substrate.md) | Why canonical makes it possible; canonical as terminus; role inversion |
| 04 | [`04-tool-injection.md`](04-tool-injection.md) | The real differentiator: LegionIO tool injection vs. passthrough |
| 05 | [`05-modes-and-triggering.md`](05-modes-and-triggering.md) | The initiating prompt, modes, symmetric baselines, ambient auto-trigger |
| 06 | [`06-orchestration-patterns.md`](06-orchestration-patterns.md) | The flows: 2-model, N-model, turn≠model, model-swap, chicken scramble, fork/judge |
| 07 | [`07-just-async-tasking.md`](07-just-async-tasking.md) | The collapse: it's the task engine pointed at itself; the curator and unbounded depth |
| 08 | [`08-why-it-matters.md`](08-why-it-matters.md) | Benefits, cross-lineage synthesis, the culmination example, the ethos |
| 09 | [`09-prior-art.md`](09-prior-art.md) | Prior-art sweep: verdict, closest thing (AG2/AutoGen), the gap, how the closest thing communicates, the role-inversion question, empirical scaling support |
| 10 | [`10-the-operator.md`](10-the-operator.md) | The `2.4T ?? 2.4T` operator metaphor: the scaling wall, cross-lineage as a different axis, the slim chance of `^` |
| 11 | [`11-the-loop-as-engine.md`](11-the-loop-as-engine.md) | The loop's output as a training signal: data engine vs. model collapse, mutual improvement, distillation to a small model ("make new math") |
| 12 | [`12-closed-loop-cross-lineage-intelligence.md`](12-closed-loop-cross-lineage-intelligence.md) | The biggest framing; the ledger as fuel + measuring stick; why this substrate can do it |
| 13 | [`13-a2a-deathmatch.md`](13-a2a-deathmatch.md) | The adversarial loop as a first-class *tool call*: delegate-instead-of-guess (anti-confabulation), hidden from the other participant, recursively self-similar |
| 14 | [`14-nested-deathmatch.md`](14-nested-deathmatch.md) | Recursive scoped nesting: each deathmatch gets more specific; how it solves context rot and makes `2.4T ^ 2.4T` tractable |
| 15 | [`15-meta-and-second-loops.md`](15-meta-and-second-loops.md) | Six second-order loops: recursive meta-orchestration, multi-generational memory, capability archaeology, self-generated harder tests, differential science of the inversion, energy/silicon as an objective |

## Notation used throughout

- `H` — the human.
- `L` — the primary model in a normal single-model session.
- `L1`, `L2`, `L3`, … — participant models in a multi-model loop (different providers/lineages).
- `->` — a turn: one participant produces, the next consumes.
- `H -> H` — the human doing manual work *between* model turns (the tax we're eliminating).

## The through-line

> "That 'what is' for canonical was a 'what could be' just a month or two ago. This was always my
> next phase."

Canonical was built *aimed at this*. The client-neutrality, the any-direction routing, roles as a
first-class remappable field — none of it was a general-purpose accident. A model in the client
seat was always the target; "any client" was the honest way to build the special case actually
wanted. Each shipped dream becomes the runway for the next. **The courier became the substrate.**
