# 03 — Canonical: The Substrate

## What canonical is (recap)

Canonical is the single provider-and-client-neutral representation every request and response is
forced through exactly once — the pivot of LegionIO's hub-and-spoke translation proxy. A request
enters in some client dialect (OpenAI Chat, OpenAI Responses, Anthropic Messages), is parsed
**once** into `Canonical::Request`, routed and executed, then rendered **once** back into whatever
dialect the caller asked for. Each client has one translator (dialect ↔ canonical); each provider
has one translator (canonical ↔ wire). N client translators + M provider translators serve all
N×M combinations. It's a concrete set of immutable `Data.define` types (owned by `lex-llm`), a
once-per-edge translation discipline, and a pinned contract enforced by cops and the matrix
harness.

The everyday statement of its power: *"a Claude Code session can be served by an OpenAI Responses
backend — or the reverse — and never know the difference."*

## The inversion: the client seat becomes a model

This vision **inverts the client.** Normally the client is a human's tool (Codex, Claude Code).
Here the client seat is a **model**. `L2` speaking `/v1/responses` drives `L` speaking whatever
`L` speaks, in any direction — and **neither knows the counterpart is a machine, nor its native
format.** That's the same "never know the difference" guarantee, pointed at a new place.

## Canonical stops being a waystation and becomes the terminus

Today the flow is:

```
codex -> /v1/responses -> canonical -> lex-llm provider format
```

Canonical is the *middle*; you always render back down to a client dialect at the edge, because a
client is waiting. In model-to-model mode **there is no client waiting.** It goes:

```
L -> canonical -> L2 -> canonical -> L
```

You **never translate out to a "client" type.** The client-render step doesn't get replaced — it
**evaporates.** Canonical is no longer the interlingua *between* a client and a provider; it's the
medium the two models *live in*. Both ends are providers, and canonical is what both ends speak.

## Role inversion on every pass

This is the piece that isn't there today but is easily done with enough dreaming — and it's what
lets both models stay fully in-distribution.

- `L` produces a turn. To `L`, that turn is its **assistant** output.
- Before it reaches `L2`, **flip it**: to `L2` it arrives as a **user** message.
- `L2` answers as **assistant**.
- Before that returns to `L`, **flip again**: `L2`'s assistant response becomes `L`'s **user**
  message.
- Every crossing, `assistant ↔ user` swaps at the canonical layer.

The consequence: **neither model needs special knowledge.** You never prompt "you are talking to
another AI." Each one only ever sees a normal transcript where a user spoke and it, the assistant,
replies. Both stay fully **in-distribution** — genuine assistant behavior, not a role-play persona
bolted on. So `L` sends to `L2` and to `L2` it's just a user message; `L2` responds as the
assistant, and we flip it before sending to `L` so `L2`'s response is `L`'s user message.

## Why it's tractable

The machinery is already half-there. **Role is a first-class canonical field** (`Message::ROLES =
system | user | assistant | tool`), normalized on `from_hash`, rendered on the way out. The
inversion is a role transform on the canonical `Message` between the two renders — provider-
agnostic, both directions, no per-model special-casing. That's *why* it's canonical that makes it
clean: the roles were laid down remappable from the start, for exactly this.

## The stack this unlocks

- **In-distribution both sides** (role inversion) — you get each model's real self, not a costume.
- **Any-to-any** (canonical as terminus) — not one vendor's walled A2A.
- **Real hands both sides** — see [`04-tool-injection.md`](04-tool-injection.md).
- **Shared ground** — the knowledge loop; see [`07-just-async-tasking.md`](07-just-async-tasking.md).
