# 02 — The Inversion: Replace `H` With `L2`

## The core move

Take the mediated flow:

```
H -> L -> H -> L -> H -> H -> L2 -> H -> H -> L -> H
```

and make it:

```
H -> L -> L2 -> L -> L2 -> L -> L2 -> H
```

**Not** by having the models argue in a shared file or any other hack. Take the normal flow —

```
H --help me prompt--> L -> H -> L -> H -> L -> H
```

— and **just replace `H` with `L2`**:

```
L2 --prompt--> L -> L2 -> L -> L2
```

`L2` stops being a thing the human carries messages to and becomes a **peer that drives `L`
directly** — reviewing, asking questions, giving adversarial feedback, iterating. The same work
the human was doing, but the model does it and talks *straight* to `L`. The human drops to the
**endpoints only**:

```
H -> L2 -> L -> L2 -> L -> ... -> H
```

## What this dissolves

The single problem — human-as-transport — **dissolves**, because the wire is now the daemon, not
the person. Every `H -> H` step (context reconstruction, message shuttling) disappears. The human
kicks it off and receives the result; the middle runs itself.

## Why this isn't "just another agent framework"

Sub-agents exist. Vendor agent-to-agent messaging exists. Plenty of frameworks do adversarial or
agent-to-agent direct talking. But two things separate this:

1. **They're not vendor-locked.** Existing vendor A2A only works within one stack (e.g. one
   vendor's model + that vendor's cloud). This is **any model to any model**, cross-provider —
   because canonical (see [`03-canonical-substrate.md`](03-canonical-substrate.md)).
2. **They give the agents real hands.** If you want two agents to figure out the best path, what
   do they typically have? **Only their local context** — two isolated windows trading messages,
   converging on nothing but what's already in their two heads. What makes *this* powerful is that
   the agents can **actually pull and grab more context** — because of LegionIO tool injection
   (see [`04-tool-injection.md`](04-tool-injection.md)).

## The destination

**Legion becomes the transport, so `L2` takes the seat `H` was forced to occupy.** Autonomous
model-to-model collaboration with the daemon as the medium — `L2` as a first-class driver/reviewer
of `L`, cross-provider, with the human at the ends. Canonical is the thing that makes it possible
in every direction; tool injection is the thing that makes it powerful.
