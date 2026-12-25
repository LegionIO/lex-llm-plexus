# lex-llm-plexus

Plexus runs a conversation between two or more models through LegionIO. Each seat sees
its own statements as assistant messages and peers' statements as user messages. All
seats receive the same question and discussion stance.

**By default the runner waits for every participant to finish.** It holds the transcript
in memory and uses Legion's inference executor, registered providers and tool loop.
Direct runs require no task database, RabbitMQ, Tasker, Conditioner or Transformer.

## Run it on a LegionIO host

Add the extension to the host bundle with a path to this checkout. Use Ruby 3.4+.

```ruby
gem 'lex-llm-plexus', path: '../extensions-ai/lex-llm-plexus'
```

Include `lex-llm-plexus` in any extension allowlist and start the host with its configured
LLM providers. Plexus enables synchronous runs by default. An explicit
`extensions.llm.plexus.enabled` setting of `false` still disables the extension.

Use your normal authenticated LegionIO client. The examples below use the local API
and assume the caller has access. If your host enforces RBAC, the caller needs permission
to execute the runner and the `legion:plexus` service needs `use` on `llm/pipeline`.
Plexus supplies no roles with an inference.

The Converse and Deathmatch subscriptions use the host's entry permissions
for broker deliveries. Message fields cannot grant a caller roles. A denied
entry creates no task and sends no inference request.

### Use Plexus from an ordinary chat

The enabled extension registers six non-deferred tools through LegionIO's runner
discovery. A chat can start a review without a prior Plexus session or a list of
reviewers. Chat tools return results synchronously even on a host that enables
Tasker for runner submissions. The host still controls permissions, tool selection
and provider limits.

| Tool | What it does |
| --- | --- |
| `legion-llm_plexus-converse-converse` | Run an A2A conversation with the supplied seats. |
| `legion-llm_plexus-converse-compare` | Run a Chicken Scramble. Supply two seats and `scramble_after`. |
| `legion-llm_plexus-deathmatch-deathmatch` | Ask a specific pair to check a claim. |
| `legion-llm_plexus-deathmatch-request` | Ask for a review with just a question. The host can choose the pair. |
| `legion-llm_plexus-converse-history` | Read a recent result in this chat or a persisted Tasker branch, including a deathmatch. |
| `legion-llm_plexus-turn-advance` | Advance a recorded Tasker child. The task and its original arguments must match. |

After restarting the daemon with this version, call `legion_list_all_tools` with
`{"extension":"plexus"}` or inspect the registry directly.

```sh
curl -fsS 'http://127.0.0.1:4567/api/extensions/tools?extension=lex-llm_plexus' |
  jq '.data.tools[] | {name, deferred}'
```

The registry uses the framework's underscored extension key. The gem and the
extension lifecycle handle both use `lex-llm-plexus`.

### Pick two model seats

Call `legion_list_llm_offerings` with `{"chat_eligible":true}` in a chat on
`legion-llm` 0.16.86 or later. The result groups live offerings by provider,
instance, model, tier and type. Copy a model name for flexible placement or
the full `lane_id` for a specific route. Use `{}` to see all published
offerings allowed by policy, including blocked lanes and their reasons.

For example, replace these sample values with names and IDs from the tool
and call `legion-llm_plexus-converse-compare`.

```json
{
  "seed": "Which approach is more novel, canonical translation or a single routing inventory?",
  "participants": ["sensor:2", "local:fixture:secondary:inference:timer:1"],
  "max_turns": 6,
  "scramble_after": 3
}
```

These forms can be mixed in `participants` and in nested `reviewers` pairs.

| Seat | Routing |
| --- | --- |
| `"timer:1"` | Pin the exact model. SSoT picks an eligible provider and instance on each turn. |
| `"local:fixture:secondary:inference:timer:1"` | Pin the entire inference lane including its tier. |
| `{"id":"judge","model":"timer:1","provider":"fixture","instance":"secondary"}` | Name the seat and optionally constrain the model by provider or instance. |
| `{"id":"judge","lane_id":"local:fixture:secondary:inference:timer:1"}` | Name the seat and pin the lane. Omit other routing fields. |

Seat IDs default to `l1`, `l2`, and so on in speaking order. They must be
unique. Two seats may share a model or instance. Keep tags and prefixes intact.
Use `fleet:true` for Fleet lanes. A stale lane, unavailable model or conflicting
Fleet choice fails without switching to a different model. Check
`dispatches[].route.offering_id` for the actual lane used on each turn.
The inventory tool checks a new chat. Longer prompts or required tools can
change eligibility at execution time.

The HTTP inventory also exposes lane IDs. Its health field describes the
instance, so a healthy listing alone does not guarantee chat eligibility.

```sh
LEGION_URL=http://127.0.0.1:4567
curl -fsS "$LEGION_URL/api/llm/models" |
  jq '.data.offerings[] | select(.type == "inference" and .health.available == true) |
      {lane_id: .offering_id, provider: .provider_family, model, instance: .provider_instance, tier}'
```

### Delegate one engineering review without model tools

Use this option when participants should work only from the supplied
evidence. A route pin selects the model serving that seat. If tools are
available, a participant can still request another discussion with its own
routes. Pass `"tool_choice": "none"` to Converse to disable tools for every
turn in this run, including turns resumed by Tasker. Other conversations
retain their ordinary settings. Omitting the field or selecting `auto`
inherits the host policy. Neither can enable tools the host disabled.

Confirm your host has this release first. Older versions can ignore the
field. Choose two eligible, non-Fleet lane IDs from the running host. For
a local review, verify that both name the intended provider and instances.
Supply a concise brief and the relevant code or tests as evidence.

```json
{
  "runner_class": "Legion::Extensions::Llm::Plexus::Runners::Converse",
  "function": "converse",
  "generate_task": true,
  "check_subtask": false,
  "fleet": false,
  "tool_choice": "none",
  "max_turns": 2,
  "participants": [
    {"id": "engineer", "lane_id": "<first lane_id>"},
    {"id": "reviewer", "lane_id": "<second lane_id>"}
  ],
  "seed": "Propose the smallest repair. Review its failure cases and name a regression test.",
  "review_context": "<bounded evidence with file paths and source revision>"
}
```

Save the edited request outside the repository. For a synchronous run,
check that the running host lists the keyword, then post once and save
the result. Stop if the keyword is missing.

```sh
umask 077
curl -fsS http://127.0.0.1:4567/api/extension_catalog/lex-llm-plexus/runners/converse/functions/converse |
  jq -e '.data.args | any(. == ["key", "tool_choice"])' &&
curl --fail-with-body -sS http://127.0.0.1:4567/api/tasks \
  --json @request.json -o response.json
jq '.data | {task_id, status, success, result: (.result |
  {run_id, status, success, turns, usage, dispatches, error})}' response.json
```

For a finished review, check both success values, the two dispatch routes
and the request IDs. Inspect the transcript in the saved response and test
the proposed change independently. Task status alone cannot recover a
synchronous transcript. When the result contains `continue: true`, follow
the persisted branch through Tasker instead. A turn limit bounds replies.
It leaves provider retries, output size and elapsed time under host policy.

Treat `usage` as the token counts returned with the participant replies.
A single participant can require several model calls when it uses tools.
The last reply can omit earlier rounds. A failed turn can also have a
provider request without a completed dispatch record. For a cost audit,
match request IDs against the host's metering records and account for
any nested runs separately. Missing price data cannot establish a zero
charge.

### Run the three operations

Edit the provider and model names in the [request files](examples) to match your inventory.
From this checkout, run any of these commands against the enabled LegionIO host.

```sh
curl -sS "$LEGION_URL/api/tasks" --json @examples/converse.json
curl -sS "$LEGION_URL/api/tasks" --json @examples/compare.json
curl -sS "$LEGION_URL/api/tasks" --json @examples/deathmatch.json
```

### Ask a question and get the answer

Substitute your own routes below. The two framework switches prevent the outer API call
from creating a task or looking for downstream relationships.

```sh
curl -sS "$LEGION_URL/api/tasks" --json @- <<'JSON'
{
  "runner_class": "Legion::Extensions::Llm::Plexus::Runners::Converse",
  "function": "converse",
  "generate_task": false,
  "check_subtask": false,
  "seed": "Should the sprinkler run when the moisture sensor is unavailable?",
  "participants": [
    { "id": "a", "provider": "ollama", "model": "qwen3:4b" },
    { "id": "b", "provider": "ollama", "model": "llama3.2:3b" }
  ],
  "max_turns": 4,
  "fleet": false
}
JSON
```

With the standard Runner response, `data.result.answer` is the last public answer.
`data.result.transcript` contains the complete dialogue, and `data.result.dispatches` records
the route, request ID, conversation ID, turn number and projection digest for each turn.
A failed dispatch returns the accepted prefix and a structured error. Treat the final
answer as the last participant's position. Participants can disagree.

A synchronous result with `history_available: true` can be read again by the same
caller in the same chat. Pass the full `run_id` to `legion-llm_plexus-converse-history`
and omit `terminal_id`. For example, `offset: 3, limit: 2` reads turns four and five.
A comparison returns the corresponding pages under `control` and `scrambled`.
A single conversation or review returns `branch`. Reading a page makes no model calls.

Native chat history uses the caller scope supplied by `legion-llm`.
Plexus uses the host cache and its configured expiry, subject to the sensitive-data
TTL. It stores the public transcript, dispatches and summary fields. When the cache
or caller scope is unavailable, keep the returned result. An expired or mismatched
run returns `history_unavailable`. Tasker history uses its persisted task IDs.

When a task supplies an invalid turn count, a missing or impossible comparison
boundary, or duplicate seats, Plexus returns `success: false`, `continue: false`
and an `invalid_session` error before starting a model turn. Hosts that map
`task.failed` through `Legion::Runner::Outcome` return HTTP 422. The error
message is in `data.result.error.message`. Direct Ruby calls still raise
`InvalidSessionError` for these inputs.

Plexus sets `incognito: false` on every inference, including nested reviews.
Use the request ID to look up a turn in the host's LLM ledger. Each turn has a
fresh conversation ID so the host cannot replay another seat's history.
The host controls message capture, classification and retention. A review
appears in the caller's result and in subsequent turns of its conversation.

### Use the runners in an initialized Ruby process

With the same instance and model names, the following calls use the host's inventory
directly. They do not make an HTTP round trip to LegionIO.

```ruby
seats = [
  { id: :a, provider: :ollama, model: 'qwen3:4b' },
  { id: :b, provider: :ollama, model: 'llama3.2:3b' }
]

conversation = Legion::Extensions::Llm::Plexus::Runners::Converse.converse(
  seed: 'How should we handle a missing sensor reading?', participants: seats, max_turns: 4
)

comparison = Legion::Extensions::Llm::Plexus::Runners::Converse.compare(
  seed: 'Should the timer or the sensor have the final say?',
  participants: seats, max_turns: 8, scramble_after: 4
)

review = Legion::Extensions::Llm::Plexus::Runners::Deathmatch.deathmatch(
  question: 'The timer reads 12 minutes. Has the ten-minute cutoff passed?',
  participants: seats, max_turns: 2
)
```

| Runner | Synchronous result |
| --- | --- |
| `Converse.converse` | `answer`, `transcript`, `dispatches`, `usage` and any nested reviews |
| `Converse.compare` | `control` and `scrambled` results, `shared_turns` and combined `usage` counting the opening once |
| `Deathmatch.deathmatch` | `outcome`, `positions`, `transcript`, `dispatches`, `request_ids`, `usage` and nested reviews |

The [Converse and Deathmatch subscriptions](lib/legion/extensions/llm/plexus/actors)
also accept normal LEX deliveries. One delivery runs the entire conversation in its
worker by default. Publishing a broker message alone does not return an HTTP result.
Use the API or Ruby entry point above when the caller needs the answer immediately.

## Chicken Scramble

Suppose A favors a timer and B favors a soil sensor. After four replies give B the
timer argument as its own history and A the sensor argument. Compare the new answers
against a control that keeps the original assignment.

```text
                       Shared turns      New speakers
Control                   A B A B     |    A B A B
Scrambled                 A B A B     |    B A B A
```

Equivalent comparisons requested in the same model reply run once. Plexus compares the validated seats, mode, turn
budget, cut, routing and review settings after applying defaults. Each duplicate
returns the same `run_id`, a `duplicate_of` reference to the first tool call
and empty usage. Use the original result for the transcript. A later model
reply or an independent request can repeat the experiment.

Both first continuations see the same input. The opening runs once, then the runner
finishes the control and the scrambled branch in sequence. Two eight-turn branches
with four shared turns use twelve public inferences. If the opening fails, the runner
returns the failed prefix. A later failure in one branch leaves the other result intact.

- `converse` accepts `scramble_after` for a single two-seat run. Omit it for ordinary turns.
- Choose `find_a_solution`, `agreement` or `adversarial` as the shared mode. Panels can use
  `attribution: "labeled"` for neutral reviewer numbers.
- `substitutions: [{ turn: 5, provider: "other", model: "another-model" }]` changes the
  route for one turn while preserving the seat. Add `persist: true` for future turns.
- A transcript index starts at zero. Intervention and receipt turn numbers start at one.
- `turn_authors.shared` lists the opening once. `turn_authors.control` and
  `turn_authors.scrambled` list only the replies after the cut. Each entry gives
  `turn`, `seat`, the actual serving `model`, the Ledger `request_id` and the word count. Hyphenated
  words and contractions count as one. Standalone punctuation does not count.
  Use those receipts for attribution. The comparison does not score reply quality.

### Let the participants finish

The optional `max_turns` argument is an integer. Omit it to use the configured
default, which is `0` for both conversations and deathmatches. Set `0` or pass
`nil` (JSON `null`) to run without a turn cap even when the configured default is finite.
A positive count includes the opening. A fixed deathmatch needs at least two
replies so both reviewers can answer.

Send JSON numbers for fixed counts. Hosts with `legion-mcp` 0.9.4 also accept
a quoted decimal integer at the MCP boundary. Direct Ruby callers pass integers.

In an unlimited run each model signals a final position
with `[[DONE]]` on the last line. A reply without that marker clears the votes.
The speakers can finish in disagreement. Every seat must close before the run
returns `completion: "all_done"`. The transcript retains the markers.

For example, this call shares four turns, then lets each branch end independently.

```ruby
comparison = Legion::Extensions::Llm::Plexus::Runners::Converse.compare(
  seed: 'Which claims about this design survive a comparison with prior work?',
  participants: seats, mode: :adversarial, scramble_after: 4,
  max_turns: 0, reviewers: [seats.reverse, seats], fleet: false
)
```

Closing votes start over at the split. Both branches inherit the opening receipts
and can initiate their own reviews. The comparison counts the shared work once.
Open-ended runs can keep using inference until everyone closes or a dispatch fails.
The same closing rule applies to synchronous runs and persisted Tasker turns.

## Shared reviews

Call `legion-llm_plexus-deathmatch-request` from an ordinary chat or any participant's
turn. Only the question is required.

```json
{
  "question": "The valve closes after ten minutes. At twelve minutes should it be closed?",
  "fleet": false
}
```

Without a supplied pair, Plexus asks the LegionIO router for two eligible targets.
It prefers separate targets and uses two seats on the same target if only one
qualifies. Each dispatch pins the selected provider, instance and model. To specify
the pair directly, use `deathmatch` with `participants`. For a sequence of reviews,
supply `reviewers` as a pair or ordered list of pairs on the parent call.

Each review starts with its own question. Include the facts needed to check it.
Use `review_context` to share evidence with all participants and nested reviewers.
For example, `"Watering started at 10:00. The timer reads 10:12."` supplies both
readings to each pair.

A synchronous review returns its question, accepted replies, positions and outcome
in the requesting tool call. Subsequent speakers see the review with the turn that
requested it. Shared opening reviews appear on both sides of a scramble and count
once toward combined usage. The caller can inspect `reviews`, including nested
transcripts, routes, usage and request IDs. Use `request_ids` in reply order to
match `llm_message_inference_requests.request_ref`. An interrupted review reports
the completed prefix and an unresolved outcome. When available, `error.request_id`
and `error.stop_reason` identify the failed request.

An open-ended conversation's `request` reviews also close by vote, including
when Tasker resumes them. An explicit `deathmatch` can set its own turn count.
Open-ended runs rotate through an explicit list of pairs. Fixed runs consume
the list in order, even when a child review closes by vote. Repeating a question
already under review stops that cycle. The host controls tool execution.
`observation_tools` selects additional verified results to share. Review evidence
is shared automatically. Plexus omits provider thinking blocks, signatures and
raw tool arguments from the transcript.

## Direct and Fleet routing

The optional `fleet` Boolean selects where inference runs. Both routes wait for completion
in synchronous mode.

| Choice | Behavior |
| --- | --- |
| Omitted or `false` | Call an eligible provider directly, including local and cloud endpoints. |
| `true` | Queue the inference for shared Fleet workers and wait for the correlated response. Requires working Fleet transport and a matching offering. |

Both modes honor the supplied provider, model and instance pins. Fleet requests fail if
Fleet is unavailable. A nested review can choose its own route. The original caller keeps
its route. Use `dispatches[].route.dispatch_path` to check which path served a public turn.

## Settings

Plexus leaves the output limit to `legion-llm`. Each inference uses the host's
`llm.max_output_tokens` for routing, and the selected provider's output ceiling
can lower the limit at dispatch. This applies to direct calls, Fleet and reviews.
The former Plexus `max_tokens` setting has no effect.

Set these conversation controls under `extensions.llm.plexus`.

| Setting | Default |
| --- | --- |
| `enabled` | `true` |
| `task_chains` | `false` |
| `max_turns` / `deathmatch_turns` | `0` (unlimited) |
| `temperature` | 0 |
| `attribution` / `default_mode` | `merged` / `find_a_solution` |
| `observation_tools` | empty |
| `turn_limit` / `deathmatch_turn_limit` | unset, optional ceilings for explicit counts |
| `tool_choice` | `auto` lets the host offer tools. `none` disables tools for each participant, including nested reviews. |
| `review_limit` / `review_depth` | unset |
| `observation_chars` / `deathmatch_evidence_chars` | unset |

If you set review ceilings on a 0.8.x host, rename `private_review_limit` to
`review_limit` and `private_review_depth` to `review_depth` before starting 0.9.0.

Plexus does not impose a question length or truncate evidence by default.
The host owns tool execution, timeouts, repeated-call handling, context windows
and provider limits. An open-ended call can continue to incur inference costs
as long as the participants keep working.

## Live tool progress

With `stream: true`, the host reports each turn as it starts and when it
finishes. A comparison runs the shared turns once, then reports control and
scrambled turns separately. Nested reviews include their depth. For example,

```text
Plexus · shared · turn 1/6 started
Plexus · review depth 1 · turn 1/2 started
Plexus · review depth 1 · turn 1/2 completed by gemma-4-31b-it
```

Messages, Responses and Chat Completions receive the same status. An
open-ended run shows the current turn without a total. Status never enters
the participants' histories or the evidence. The runner returns one tool
result to the requesting model after the run finishes. Clients should allow
for the duration of a model call between updates.

## Optional persisted task chains

Set `task_chains: true` to persist each turn through Tasker. That path needs
Legion Data, transport, `lex-lex`, Tasker, Conditioner and Transformer, with compatible
task metadata and result persistence. Use LegionIO 1.9.66 or newer, Lex 0.3.7,
Tasker 0.4.1, Conditioner 0.4.0 and Transformer 0.4.0 or compatible later releases.
Each completed Turn stores its result on the child task. The initial job can
return its result directly without storing a second copy.

In this mode **omit** the two `false` task switches from the synchronous API example.
The submission returns an initial task ID and run ID. Tasker checks each relationship,
Conditioner checks `args.continue`, and Transformer projects `args.next_turn` into a Turn
task or two comparison siblings. A review request in a Turn task returns an acknowledgment. A
later Turn task resumes the original speaker with the evidence.

Verify the host function IDs after registration.

```sql
SELECT r.name AS runner, f.name AS function_name, f.id
FROM functions AS f
JOIN runners AS r ON r.id = f.runner_id
JOIN extensions AS e ON e.id = r.extension_id
WHERE e.name = 'llm_plexus';
```

For each of `converse.converse`, `converse.compare`, `deathmatch.deathmatch` and `turn.advance`,
create one relationship to `turn.advance` using `POST /api/relationships`. Supply the
[relationship attributes](config/turn_relationship.json) plus numeric `trigger_id` and
`action_id`. The conditions are a JSON string, and the transformation is a JSONPath string.

Find each terminal task under the root `master_id`. Its result has `continue: false`.
Use `Converse.history(run_id:, terminal_id:, offset: 0, limit: 8)` to read a page of
conversation or review turns. Retain the task records while a run or its history is needed.
Review results include the accepted messages and evidence.

## License

MIT.
