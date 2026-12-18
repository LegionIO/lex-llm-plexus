# 13 — The A2A-Deathmatch (The Adversarial Loop As A Tool)

## The move: surface the loop as a tool call

Not hierarchical sub-agents — that's too physical, too standard, not enough meta. The **meta**
version: make the adversarial model-to-model loop **itself a first-class tool** — a function call
available through LegionIO, callable *by a model mid-conversation*, and **hidden from the other
participant.**

Call it `A2A-Deathmatch` (or `internal_adversarial_consensus`).

## How it fires

When `L1` is in the outer conversation with `L2` and hits **genuine uncertainty** — it isn't sure,
and the only options it *feels* it has are "give an answer" or "say nothing" — instead of guessing or
filling the silence, it emits the tool call. The tool:

- **Spawns a hidden, fully role-inverted adversarial loop** — `L1a ↔ L1b` (or multiple variants) —
  that fight **the same way `L1` v `L2` fight.**
- Runs the **same machinery** already built: role flips so neither sub-agent knows it's talking to
  another model, shared server-side tools, optional scramble, optional model-swap, curator for
  length.
- **Waits for a pressure-tested consensus** (or a clear disagreement report).
- **Surfaces only the hardened result** (and optionally the key decision traces) back to `L1`.
- `L1` then sends its answer to `L2`. **`L2` never sees any of it** — from `L2`'s perspective, `L1`
  simply took a little longer and produced a stronger answer.

## Why it matters — the "delegate" option (anti-confabulation)

This is the load-bearing benefit. **Right now models guess — they make things up — because the only
options they feel they have are "answer" or "admit I don't know," and guessing feels better than
saying nothing.** The deathmatch adds a **third, high-status option: "delegate this to an internal
adversarial process."**

Given a real alternative to confabulation, a model that *can* delegate its uncertainty **will
delegate rather than guess.** That's a direct, structural attack on hallucination: you stop the model
from making shit up by giving it somewhere better to put the uncertainty than a guess.

## The other things it does

1. **A real alternative to confabulation** (above) — the third option.
2. **It's recursively the same primitive.** The outer `L1↔L2` loop and the inner `L1a↔L1b` deathmatch
   are the *same mechanism.* The system is self-similar.
3. **It generates denser, higher-quality data.** Every time a model *chooses* to call the deathmatch,
   you get another full adversarial trajectory to mine for capability archaeology, distillation, or
   further mutual improvement (see [`11-the-loop-as-engine.md`](11-the-loop-as-engine.md),
   [`15-meta-and-second-loops.md`](15-meta-and-second-loops.md)).
4. **It sounds correctly insane — and that's a feature.** A model can, mid-conversation, quietly spin
   up its own private multi-model deathmatch, wait for consensus, and continue speaking as if nothing
   happened. More use cases, more data.

## Why it's almost natural on the substrate

The tool is **just another server-side injected function** ([`04-tool-injection.md`](04-tool-injection.md))
that launches a short-lived **task-graph instance of the same multi-model orchestration engine**
([`07-just-async-tasking.md`](07-just-async-tasking.md)), with the appropriate role-inversion and
isolation so the outer interlocutor stays unaware. It turns the adversarial loop from something that
only happens at the top level into a **capability any participating model can invoke when it needs to
stop guessing.**

> The recursion — where each delegated deathmatch scopes *narrower* than its parent — is
> [`14-nested-deathmatch.md`](14-nested-deathmatch.md).
