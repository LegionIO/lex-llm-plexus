# 01 — The Problem: The Human Is The Transport

## The normal loop

A typical human↔model interaction, ignoring the number of turns:

```
H --help me prompt--> L -> H -> L -> H -> L -> H
```

Along the way `L` makes tool calls, writes plans, lands a git commit, opens a PR. One human, one
model, one thread. Standard.

## The second-opinion loop

The human reaches agreement with `L` and produces a `plan.md`. They don't trust it blind — they
want a second set of eyes from a *different* model, `L2` (a different provider/lineage). So they
open a **fresh thread** with `L2`. And `L2` starts **blind**:

```
H --review this--> L2 --response is trash, missing context--> H --add context, more file reads-->
L2 --starts getting it--> H -> L2 --adversarial feedback on plan.md--> H
```

`L2`'s first pass is trash — **not because it's a worse model, but because it started with no
context.** The human pays a **context-reconstruction tax**: re-feeding files, adding context by
hand, until `L2` "gets it." Then the human **carries `L2`'s feedback back to `L` by copy-paste**:

```
H --copy/paste L2's response--> L -> H -> L
```

So the general shape becomes:

```
H -> L -> H -> L -> H -> H -> L2 -> H -> H -> L -> H
```

The `H -> H` steps are the tell. Those aren't thinking turns — they're the human doing manual
work *between* model turns. **The human is the courier and the integrator**, the only channel
between two models that can't see each other, paying the tax by hand on every crossing.

## The worse case: relaying a question

Sometimes `L2` doesn't produce output — it **asks a clarifying question, `Q1`**, because the
answer lives in `L`'s thread, which `L2` can't see. Now the human isn't a one-way courier for a
finished artifact; they're a **two-way relay for a question**:

```
H -> L2 (emits Q1) -> H -> H (carries Q1) -> L -> H -> H (carries Q1's answer) -> L2
```

The models are effectively trying to **have a conversation with each other**, and the human is
the manual transport for every message between them. Every turn of *their* dialogue costs the
human a round-trip of copy-paste and re-contextualizing.

## The single problem

> **The human is the transport.**

There is no channel between the models, so the human has to be it — manually reconstructing
context and carrying every message across. **Every `H -> H` is the human doing work that only
exists because the two models can't reach each other.**

That is the one problem. Everything in this doc set follows from removing it.
