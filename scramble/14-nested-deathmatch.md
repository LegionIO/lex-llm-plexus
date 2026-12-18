# 14 — The Nested Deathmatch (Scope Tightens At Every Descent)

## The deathmatch does NOT inherit the outer conversation

The key refinement: when a model calls `A2A-Deathmatch`, the spawned loop does **not** receive the
entire outer conversation. **It only receives the precise, narrowed question the parent decided to
delegate** — just the prompt `L1` gave it, not the full `L1` v `L2` transcript.

## Worked example: Claude vs Codex

- Outer `L1 ↔ L2` are fighting about overall superiority — `L1` likes Claude, `L2` likes Codex — and
  have reached the **sub-topic of tool use.**
- `L2` lands a strong point about which one does tools better.
- `L1` doesn't know what to say → it calls `A2A-Deathmatch` with a **tightly scoped prompt**:
  *"Given this specific claim about tool-calling reliability and latency under X conditions, which
  side is stronger and why? Pressure-test it."*
- `L1a` and `L1b` only ever see **that scoped prompt** + whatever tools they need. They **never** see
  the larger Claude-vs-Codex framing or the full prior debate.

## The nesting continues — each level more specific

- If `L1a` gets stuck on one narrow technical point inside that scoped question, **it can itself call
  a deathmatch.**
- `L1a1` vs `L1a2` receive an **even narrower** prompt.
- Each level is **more specific than the one above it.** The idea is that each nested deathmatch gets
  more specific.

You end up with a **tree of adversarial sub-processes whose scope tightens at every descent.** The
outer conversation stays clean; the intermediate models only ever reason about the exact uncertainty
delegated to them; and **every level still runs the full role-inverted, tool-armed,
hidden-from-parent machinery.**

## Strong properties

- **Context stays manageable** — you never dump the entire outer history into the leaves.
- **Calling the tool forces the parent to articulate a precise question** — itself useful pressure
  against vague uncertainty.
- **Extremely high-signal, narrowly-focused adversarial trajectories** — ideal for capability
  archaeology and distillation.
- **Recurses as deep as the uncertainty requires**, each level more surgical than the last.

The policy knobs (how much context to pass, max depth, which models at each level) are configurable,
but the **default philosophy is clear: delegate only the exact point of uncertainty, and let the
nested deathmatch be more specific than its parent.**

## This is how you make `2.4T ^ 2.4T` tractable — and how context rot becomes a non-issue

Two payoffs, and they're the same mechanism.

**Context rot solved.** Without nested deathmatch, when a model needs to resolve uncertainty it pulls
tools **directly into its own context** — fifteen web fetches, a pile of code-search results, long
logs, conflicting sources — all landing in the same window it's trying to reason in. Context rot is
almost inevitable; the model's working memory gets polluted by the *investigation process.* With
nested deathmatch, the investigation is **pushed down:**

- The parent only **formulates a precise question and calls the tool.**
- The nested agents do the **messy retrieval and tool calls.**
- They fight under pressure, scramble if needed, and **surface only a hardened consensus** (or a
  clear disagreement report).
- The parent's context receives the **clean result, not the intermediate sludge.**

The top-level conversation stays **surgically clean** even while deep, tool-heavy investigation
happens underneath. The agent won't go make 15 web-fetch calls polluting its own context and *then*
decide what to say — it delegates that mess downward. Context rot becomes a **lower-level problem
that is contained and resolved before it ever reaches the models driving the outer dialogue.**

**`2.4T ?? 2.4T` made tractable.** You are no longer asking two giant models to keep everything in one
shared, increasingly-polluted context. You let them **recursively spawn focused adversarial
sub-processes that absorb the context cost and return only the pressure-tested signal.** The
**effective reasoning depth grows without the top-level context window growing with it.** Nesting
turns context management from a **hard ceiling into a hierarchical, delegable process** — a real
architectural advantage, and one of the concrete mechanisms that makes the operator ambition in
[`10-the-operator.md`](10-the-operator.md) achievable. *That's how you do `2.4T ^ 2.4T`.*
