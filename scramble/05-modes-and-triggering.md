# 05 — Modes and Triggering

## The critical piece is the prompt

Going back to the flow:

```
H -> L -> L2 -> L -> L2 -> L -> L2 -> H
```

The critical piece is the **initiating prompt**. This is **not something that runs non-stop for
everything** — it needs to be a **special trigger.**

## Modes: a shared, symmetric baseline

A "mode" is a **shared system-prompt baseline applied symmetrically to both models** — the same
framing to `L` and `L2`, not one told to attack and one told to defend. That symmetry is what
makes it a *mirror* rather than a rigged fight. The mode is the **steering** — it decides whether
the models converge on truth or just on each other, and it does so while keeping both fully
in-distribution (each is still just an assistant following its system prompt, which is exactly
what it's trained to do — no costume).

Example modes:

| Mode | Baseline given to both |
|------|------------------------|
| **adversarial** | "Fight them to the death and prove they are wrong." |
| **find a solution** | "We have a big problem, and we need a solution — help me find one, but **don't just say yes.**" |
| **agreement** | "It looks like we should agree on this — why wouldn't we agree? Let's make it so we agree." |

Notice `find a solution` bakes the guardrail into the prompt itself: *"don't just say yes"* is the
instruction that keeps in-distribution agreeableness from collapsing into an echo. The mode isn't
decoration — it's the **control knob on the conversation's dynamic.**

## Ambient triggering: light it up when a model gets stuck

You could make this **ambient** rather than purely manual. In a normal `H -> L -> H` conversation,
add an auto-detector: **if `L` responds with a question** — the signal that it's stuck, missing
something, needs input — **light it up** and kick off the `L ↔ L2` loop in **find-a-solution
mode** automatically.

This closes the loop back to where the problem started. The original worst case was `L2` asking
`Q1` and the human relaying it. Ambient triggering flips it: when a *model* gets stuck, instead of
dumping the question back on the human to answer or relay, the system **detects it and fires the
solution.** The human doesn't get handed a question — they get handed a resolved answer, and only
see the loop if they want to. The trigger being *the model getting stuck* is what makes it feel
alive instead of a mode you have to remember to flip.

> This particular auto-detector is a "far off" refinement — but with two strong models fighting
> over the answer, it becomes very tractable: the models themselves resolve the question that a
> naive detector would have struggled to route.

## The stack

- **Mode / prompt** = the steering.
- **Canonical + role inversion** = the channel.
- **Tool injection** = the hands.
