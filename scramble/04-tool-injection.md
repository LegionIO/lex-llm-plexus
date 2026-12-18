# 04 — Tool Injection: The Real Differentiator

## The one that matters

If you want two agents to figure out the best path, what do they typically have? **Their local
context.** Two isolated windows trading messages. Even adversarially, even with a direct channel,
they can only converge on what's already in their two heads. That's the ceiling of every "two
agents talking" system.

What makes *this* actually powerful is not the channel. **It's the tool execution.**

## Passthrough vs. injection

99% of AI/LLM frameworks do **passthrough** tools: the client declares the tools, the model emits
a tool call, and the framework hands that call **back to the client** to execute. The framework is
a relay; the client is the hands.

Now kill the human and put `L2` in the client seat. **Passthrough gives you nothing** — there is
no client harness on the other end, so the tool set is **empty**. Every passthrough-based A2A or
adversarial framework is **dead on arrival** for model-to-model, because neither model brought
hands.

LegionIO inverts it. The **execution proxy** means client passthrough is empty *and it doesn't
matter* — the daemon **injects its own catalog** and runs the tools **server-side, mid-
conversation.** The agents won't get client-passthrough tools (that's empty), but they *will* get
**LegionIO tools**: every `lex + runner + function`.

- `git`, `http`, `bash`, `exec`
- the special runtimes (`ruby`, `python`, `pip`)
- `legion_list_all_tools` to discover the rest of the catalog
- every extension's runners/functions, executed by the daemon and dropped back into **both sides'**
  history in their own dialect

## What this unlocks

Because the tools run server-side and both sides see the results, **either agent can go pull and
grab more context itself**: read the repo, run `git log`, hit an endpoint, execute code, check
reality. They are no longer confined to local context, and they are not begging a human for file
reads.

That's the difference between:

- **two windows converging on what they already knew**, and
- **two agents that can independently investigate and acquire whatever they're missing.**

The knowledge substrate matters because the tools **feed** it — but the tools are the engine.
**Injection, not passthrough, is the whole difference.**

## Both sides, shared set — the load-bearing property

The critical, more-important property (and the thing hardest to find prior art for): **BOTH sides
of the conversation make tool calls that the gateway actually executes, over a shared tool set** —
not one orchestrator agent with tools while the other just talks, and not passthrough. This is
what turns a debate into an investigation: they don't argue about what the code says, either one
runs the tool and both see the result. They can **settle disagreements against reality** instead
of trading opinions.
