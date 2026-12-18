# 06 — Orchestration Patterns

> The point of these patterns is **not** that any one of them is the "right" flow. The point is
> that **there is no limit to what you could do.** Each pattern below is a single point sampled
> from an open-ended space. The primitives are orthogonal and freely composable, so the set of
> expressible orchestrations isn't a list — it's a space with no edges.

## The composable primitives

- **who speaks next** — turn order
- **which model fills the turn** — per-turn model assignment
- **what role each message carries** — inversion / scramble
- **what context each participant holds** — one-time injection
- **whether it forks or joins** — the task graph
- **what tools fire in the middle** — execution

Independent knobs compose multiplicatively. Add a knob, and the space grows.

---

## Pattern: the two-model loop

```
H -> L1 -> L2 -> L1 -> L2 -> ... -> H
```

Replace `H` with `L2`; the human sits at the ends. See [`02-the-inversion.md`](02-the-inversion.md).

## Pattern: N models

Once the human is out of the transport seat, **N is free.** Nothing in the machinery cares that
it's two. Canonical + role inversion means the daemon decides who is "assistant" and who is "user"
on every hop, so each participant still sees a normal user→assistant transcript. Adding `L3` isn't
new plumbing — it's one more lane in the route:

```
L1 -> L2 -> L3 -> L2 -> L1 -> L3 -> L2
```

What N>2 unlocks: **panel / tribunal** (a third model arbitrates whether two others' convergence
is real), **diverse-lens** (three lineages, three sets of blind spots, wider idea space), and
**role asymmetry as a choice** (two fighters + one judge; one proposer + two critics).

## Pattern: turn ≠ model (the simplifying decoupling)

For the simple case, keep the turn sequence dumb and linear — `1 -> 2 -> 3 -> 4`, round-robin, no
dynamic-graph policy to design — and **change the underlying model per turn.** A turn is a slot in
the loop; the model is a parameter bound to that slot, and it can change.

Because canonical makes any model a drop-in and inversion hides the swap, the fixed sequence
quietly gives you everything:

- pair loop → turns 1&3 = model A, 2&4 = model B
- judge → turn 4 = a third model arbitrating the first three
- escalation → cheap local model on early turns, frontier model on the hard one
- the scramble (below) → same slot, model swapped underneath

Mechanically it's almost nothing: the turn sequence is the loop, and "which model fills this turn"
is the inventory router picking a lane per iteration — which already exists. **Turn is the stable
unit; model is the variable.**

## Pattern: the model-swap diagnostic

Say you have 2 models over 5 turns and they start **agreeing.** Flip `L2` for `L3` on the next
response, and watch: does the agreement continue, or does `L1` start to question itself and walk
things back?

- If `L1` keeps agreeing with a **fresh** mind that didn't build the consensus → the position is
  robust.
- If `L1` suddenly reconsiders the moment the voice changes → the "agreement" was **momentum with
  that specific interlocutor**, not conviction.

This isolates the variable cleanly (only the counterpart changes; `L1`'s history stays intact). It
could be very, very useful.

### Optional: the one-time swap-in briefing

When you swap `L2` for `L3`, you can inject a **one-time** message to `L3` explaining the
situation — "`L2` was yeeted off this panel and you are stepping into their shoes, without `L1`'s
awareness." It does double duty: it's the **context handoff** (so `L3` steps in seamlessly and
`L1` never notices the ground shifted) **and** the **frame** for the incoming model ("the last one
didn't perform — do better"). It's asymmetric: `L1`'s transcript is untouched; only `L3` is
briefed. You get to control the incoming mind's stance without the rest of the panel ever knowing
the ground shifted.

## Pattern: periodic lineage shake-up

Every N turns, drop a **different lineage** in for a single response — a "shake-up" — then hand
control back. `L1 ↔ L2` run the main loop; every N turns a third lineage (say Grok) takes exactly
**one turn** as a **controlled perturbation**, then the loop resumes:

```
L1 -> L2 -> L1 -> L2 -> [L3: one-turn shake-up] -> L1 -> L2 -> ...  (repeat every N turns)
```

A foreign prior, injected briefly, can dislodge a consensus two lineages have settled into, or
inject an angle neither would reach — **without permanently changing the panel.** It's the
model-swap diagnostic's lighter cousin: instead of replacing a participant, you spike the loop with
an outsider for one beat and watch what it knocks loose.

## Pattern: the chicken scramble

```
L1 -> L2 -> L1 -> L2  ** CHICKEN SCRAMBLE **  -> L1 -> L2
```

At the scramble point, **invert their messages** so they are now arguing the opposite side — and
the stuff the *other* model said, they now think **they** said. Each continues defending the stance
it was just attacking, and neither notices, because neither has special knowledge it's in a loop.
Mechanically it's the same lever as role inversion (author/role is a rewritable canonical field),
just turned up to a wholesale swap.

Under the chaos, the scramble is a **controlled perturbation** — swap the inputs, see if the
output is stable:

- Swap their sides and each keeps defending the new position with equal conviction → the
  disagreement was **positional**, an artifact of who staked what first.
- Swap them and they **re-converge on the same conclusion anyway** — fighting back toward the same
  answer from the opposite chair → that conclusion is **robust**; it survived having its own
  authorship torn away.

It doubles as a deadlock-breaker: forcing each to inhabit the other's argument steelmans both
sides by brute force.

## Pattern: fork and judge (this is where it becomes plain task-graph)

Because of how the LegionIO engine works, you can **fork the conversation:**

```
L1 -> L2 -> L1 -> L2
                 \-> L3          (fork: fan-out on one turn)
        L4 judges: are L2 and L3 saying the same thing? (a condition)
        L4 summarizes            (a transform)
        L2 + L3 summary from L4 -> L1   (chain: the next turn fires)
```

Not because you necessarily *would* wire that specific fork by hand — but because this ends up
turning into **just regular LegionIO async tasking.** Which is the whole point of the next doc.

## Pattern: the A2A-Deathmatch (the loop as a delegatable tool)

The most important pattern is the one where a model, *mid-conversation*, **calls the loop as a
tool.** When a participant hits genuine uncertainty it can delegate to a hidden, role-inverted
adversarial sub-loop that fights to a pressure-tested consensus and returns only the hardened result
— the outer interlocutor never sees it. It **nests**: each delegation scopes *narrower* than its
parent, forming a tree of adversarial sub-processes that keeps the top-level context clean and turns
context management into a delegable process. This is big enough to have its own docs — see
[`13-a2a-deathmatch.md`](13-a2a-deathmatch.md) and [`14-nested-deathmatch.md`](14-nested-deathmatch.md).
