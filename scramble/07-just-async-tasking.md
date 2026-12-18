# 07 — It's Just Regular LegionIO Async Tasking

## The collapse

The whole grand vision — model-to-model, forks, judges, panels, scrambles — reduces to the async
task graph that **LegionIO already is.** The fork-and-judge pattern from the previous doc isn't a
new orchestration system. Look at what it actually maps to:

```
L1 -> L2 -> L1 -> L2
                 \-> L3            (fork)      = parallel fan-out off one completion   (lex-tasker)
        L4: are L2 and L3 the same?  (judge)   = a condition                          (lex-conditioner)
        L4 summarizes                (merge)   = a transform — the :llm engine        (lex-transformer)
        summary -> L1                (feed)    = a task relationship firing the next  (CheckSubtask chain)
```

That is the exact `CheckSubtask → conditioner → transformer → downstream task` flow from the wire
protocol. Which means:

- a **conversation turn among models** is a **task** (the runner is model dispatch; the payload is
  canonical)
- a **fork** is **parallel fan-out** (multiple relationships fire off one completion)
- a **judge** ("are `L2` and `L3` saying the same thing?") is a **conditioner** evaluation
- a **summarize** is a **transformer** — and `lex-transformer` *already has an `:llm` engine*
- **feeding a result back** is **task chaining** (a relationship fires the next task)
- **which model fills a turn** is the **inventory router** picking a lane per request

The exotic part — frontier models arguing in-distribution with real hands, forked and judged and
fed back — **isn't exotic to build, because it's native.** It's regular LegionIO async tasking
with **models in the runner slots**, canonical as the message, and the router choosing who speaks.

> Canonical and the task engine were never two things. This vision is the task engine pointed at
> itself.

## The shared substrate the tasks run on

Because it rides the LegionIO substrate, the participants get more than a channel — they get the
daemon's accumulated state:

- **the conversation store** — shared state, so a joining model isn't blind and nobody re-feeds
  context by hand
- **the knowledge loop (Apollo)** — `rag_context` injects, `knowledge_capture` writes back,
  `drop_and_archive` never throws overflow away, the shared store corroborates across *different*
  providers. The agents reason against a **common, growing ground truth** that outlived every prior
  thread and every prior agent — a fact one learned yesterday, or a third agent learned, is on the
  table.
- **metering / audit / failover** wrapped around every exit, for free.

## The curator: the depth axis

Everything else opens the **breadth** (unbounded orchestrations). The **context curator** opens
the **depth.** It already solved the death that kills long agent sessions — with validated
reductions that climb with conversation length and archival (`drop_and_archive`) so nothing is
lost, just moved to Apollo and made retrievable.

Tune it correctly and two frontier minds don't drown at turn 40 and don't drown at turn 4,000.
They keep going — pulling context with tools, archiving what falls out of the window, drawing it
back when it matters. **This could go back and forth for thousands of turns.**

So both axes are uncapped:

- **breadth** — what you can wire (orthogonal, composable primitives)
- **depth** — how long it can run (the curator)

Nobody has sustained that: two *different* frontier models, in-distribution, with real hands and
shared memory, running against each other for thousands of turns — because nobody had the
transport, the curation, and the execution all in one substrate to keep it alive that long.
