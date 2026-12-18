# lex-llm-plexus

Plexus is a LegionIO extension for conversations between model seats. Each seat sees its own
answers as assistant messages and the other seats' answers as user messages. The operator
can change which seat owns the opening argument while keeping the recorded answers intact.

**0.4.0 is local development work.** The offline examples verify task delivery and what the
providers see. Measuring whether different models improve each other's answers requires a
separate experiment with independent scoring.

## Chicken Scramble

Suppose A favors a timer and B favors a soil sensor. After four turns let B inherit the
timer argument and A inherit the sensor argument. The control keeps the original assignment.

```text
                       Shared turns      New speakers
Control                   A B A B     |    A B A B
Scrambled                 A B A B     |    B A B A
```

Both first continuations see the same messages. A answers in the control, B in the scramble.
Only the opening changes apparent authorship. Each later answer belongs to its actual producer.
The opening ran once, so these two eight-turn branches use twelve inference tasks.

## How the tasks run

```text
Converse.converse     ┐
Converse.compare      ├─→ CheckSubtask → Conditioner → Transformer → Turn.advance
Deathmatch.deathmatch ┘        ↑                                         │
                               └──────────── task result ────────────────┘
```

- LegionIO discovers Plexus under `Legion::Extensions::Llm::Plexus` and attaches
  `Extensions::Core` in the extension's own load phase. The three [subscription actors](lib/legion/extensions/llm/plexus/actors)
  hand deliveries to Ingress. Entry actors accept an existing task ID or generate one.
- [Converse](lib/legion/extensions/llm/plexus/runners/converse.rb) and
  [Deathmatch](lib/legion/extensions/llm/plexus/runners/deathmatch.rb) validate inputs and
  return the initial turn arguments. **A successful entry result means the run was submitted.**
  Calling an entry method directly in Ruby only produces that result.
- [Turn.advance](lib/legion/extensions/llm/plexus/runners/turn.rb) checks the child against
  its persisted task and makes one stock `Legion::LLM::Inference::Executor` call. The native
  tool loop may make several provider requests inside that inference.
- The task result stores the accepted public turn and its route receipt. The next input
  carries ordered task IDs. Earlier answers are read from Legion Data under the same master,
  run and branch. Retain task records for the duration of a run and any later history reads.
- When `continue` is true, Transformer selects `args.next_turn`. An array at the cut creates
  one `task.multiplied` record and two sibling branches. A successful terminal turn sets
  `continue` to false and Conditioner skips the last edge. Failed turns stop at `task.failed`.

## Run the offline examples

From a checkout with Ruby 3.4+ and the matching bundle, run any of the following.

```sh
bundle exec ruby bin/chicken_scramble --turns 8 --after 4
bundle exec ruby bin/grounded_review wet
bundle exec ruby bin/grounded_review dry
bundle exec ruby bin/nested_review
bundle exec ruby bin/nested_review --fleet
```

The examples use Lite transport, a migrated SQLite database, the real registration and
task actors, and scripted inventory providers. No credentials or model server are needed.
The [nested example](bin/nested_review) shows the two private reviews, their request and
resume tasks, and the exact public message delivered to the peer. With `--fleet`, the
first speaker requests a review on shared workers. A reviewer asks a narrower question
using direct calls. The example exercises signed Fleet messages and correlated replies
over the in-process transport with scripted providers.

### Test RabbitMQ discovery and delivery

With `rabbitmq-server` and `epmd` on the local PATH, run these in separate processes.

```sh
bundle exec ruby bin/verify_amqp
bundle exec ruby bin/verify_amqp --disabled
```

The verifier creates a disposable loopback broker and private database under `tmp/`.
It uses LegionIO discovery and pooled Bunny consumers, publishes a native `LexRegister`
message, and submits the relationships, comparison, nested review and history requests
through the stock Rack API. The nested review also verifies four signed Fleet messages
and matching replies. The disabled case checks that discovery installs no Plexus consumers.
The verifier uses a fixture Rack principal, local request and reply subscriptions, and
scripted providers. It verifies Fleet signatures with a temporary key. Payload encryption,
external authentication and live model calls are outside this check.

## Host requirements

The host needs Legion Data, transport, LLM inventory, `lex-lex`, `lex-tasker`, `lex-conditioner`
and `lex-transformer`. Include `lex-llm-plexus` in the host's extension selection. The test
uses an explicit custom role profile. Set `extensions.llm.plexus.enabled` to `true` to allow
work, or explicitly to `false` to skip discovery. Keep remote delivery enabled for the three
subscriptions.

The host authorizes submissions and broker deliveries. Plexus uses ordinary subscriptions
and identifies inference calls as the `legion:plexus` service without supplying any roles.
Host policy must allow those calls to use `llm/pipeline`. Task identities are retained
for attribution. Conversation arguments cannot grant access. The offline fixtures use
isolated test permissions for otherwise unauthenticated deliveries. Keep those grants
confined to the disposable test process.

### Provision the native relationships

First verify that `lex-lex` has registered the functions. IDs belong to the host database.

```sql
SELECT r.name AS runner, f.name AS function_name, f.id
FROM functions AS f
JOIN runners AS r ON r.id = f.runner_id
JOIN extensions AS e ON e.id = r.extension_id
WHERE e.name = 'llm_plexus';
```

For each row below, use [the relationship attributes](config/turn_relationship.json) plus
the numeric `trigger_id` and `action_id` from the catalog. Create each edge once with
`POST /api/relationships`. Existing edges can be inspected with `GET /api/relationships`.
The conditions field is a JSON string. The transformation is a plain JSONPath expression.

| Trigger function | Action function |
| --- | --- |
| `converse.converse` | `turn.advance` |
| `converse.compare` | `turn.advance` |
| `deathmatch.deathmatch` | `turn.advance` |
| `turn.advance` | `turn.advance` |

No relationship is needed for `converse.history` or the review request tool. Without
the entry relationship, the root task completes with zero model calls.

### Submit a comparison

Send this body to `POST /api/tasks`, replacing the example routes with inventory entries.

```json
{
  "runner_class": "Legion::Extensions::Llm::Plexus::Runners::Converse",
  "function": "compare",
  "args": {
    "seed": "How should watering respond to an unavailable sensor?",
    "participants": [
      { "id": "a", "provider": "local_a", "model": "model-a", "instance": "first" },
      { "id": "b", "provider": "local_b", "model": "model-b", "instance": "second" }
    ],
    "max_turns": 8,
    "scramble_after": 4
  }
}
```

Save `data.task_id` and `data.result.run_id`. Find the terminal Turn tasks under the root
`master_id`. Their decoded results have `continue: false`, a `branch`, a `session_id`,
`usage` for accepted inferences, and ordered `turn_task_ids`. The two branches
can finish independently. Count shared task IDs once when comparing aggregate usage.
Use the host metering records for billing, including rejected attempts and tool rounds.

Read a public branch by posting another task with its terminal task ID and the original run ID.

```json
{
  "runner_class": "Legion::Extensions::Llm::Plexus::Runners::Converse",
  "function": "history",
  "args": { "run_id": "replace-with-run-id", "terminal_id": 42, "offset": 0, "limit": 8 }
}
```

`data.result.branch.transcript` and `data.result.branch.dispatches` contain the selected page. Indices and
offsets start at zero. Receipts and interventions count turns from one. Each receipt records
its task ID, actual route, request and conversation IDs, and a SHA-256 digest of the seat's
view before host or provider formatting. A missing predecessor, mismatched run ID or private
review cannot be read as public history.

## Choosing direct or Fleet execution

`converse`, `compare`, `deathmatch` and the private review tool accept the same optional
Boolean `fleet`. The [function definitions](lib/legion/extensions/llm/plexus/helpers/inputs.rb)
explain the choice in the JSON Schema the model receives.

| Choice | When to use it | What happens |
| --- | --- | --- |
| Omitted or `false` | Someone is waiting for the answer | The host calls an eligible provider directly, including local or cloud endpoints. |
| `true` | The work can wait for shared capacity | The host queues each inference on Fleet. A compatible worker must serve the selected model. |

Both paths keep the configured provider, model and optional instance pins. A Fleet request
needs dispatch enabled and a matching exact offering. An unavailable route fails the turn.
The `dispatch_path` on each public route receipt records how the model was reached.

For example, a participant can call `internal_adversarial_consensus` with just a question
for a live review, or send the following arguments when queueing is acceptable.

```json
{
  "question": "The timer reads 12 minutes and the limit is 10. Has the cutoff passed?",
  "fleet": true
}
```

The reviewers only receive the question. Include the facts needed to answer it. The tool
acknowledges the request with `status: requested` and the chosen `fleet` value. End the
turn and wait for the review. When it completes, the requesting seat resumes with the
positions and evidence. Both paths use ordinary Tasker continuations. The flag controls
where inference runs. Each nested review chooses independently, and the caller keeps
its own route when it resumes.

## Conversation and review controls

- For a single conversation, use `converse`. Omit `scramble_after` for ordinary turn-taking.
  A scramble requires two seats. Panels can use `attribution: "labeled"` for neutral reviewer
  numbers. The available modes are `find_a_solution`, `agreement` and `adversarial`.
- A seat requires a unique ID, provider and explicit model. An instance pin is optional.
  To substitute a model on turn five, pass `substitutions: [{turn: 5, provider: "guest", model: "other"}]`
  to `converse`. Add `persist: true` for later turns of the same seat.
- LegionIO owns the tool registry and execution policy. `observation_tools` controls which
  successful, verified tool outputs Plexus copies into the shared transcript. It grants no
  execution permissions. Host tools may still be available to any participant, including
  private reviewers. Model-authored text can repeat information the model saw.
- For a standalone review, use `Runners::Deathmatch` with function `deathmatch`, a `question`
  and two `participants`. The final positions give agreement, disagreement or unresolved.
  Agreement by itself provides no independent verification.
- Pass `reviewers` to `converse` or `deathmatch` as a pair of seats or an ordered list of
  pairs. A verified `internal_adversarial_consensus` request starts a narrower review on
  the same task chain. The original seat resumes with bounded evidence. Its provisional
  reply and the private exchange stay out of public history. The host's task records still
  contain questions and intermediate results, so restrict access and retention accordingly.

| Setting under `extensions.llm.plexus` | Default |
| --- | --- |
| `enabled` | `false` |
| `max_turns` / `turn_limit` | 10 / 80 per branch |
| `max_tokens` / `temperature` | 1024 / 0 |
| `attribution` / `default_mode` | `merged` / `find_a_solution` |
| `observation_tools` / `observation_chars` | empty / 2048 per observation |
| `deathmatch_turns` / `deathmatch_turn_limit` | 4 / 12 |
| `private_review_limit` / `private_review_depth` | 2 reviews / 2 levels |
| `private_question_chars` / `deathmatch_evidence_chars` | 1024 / 240 per position |

Host limits on task depth, payloads and model context also apply. Each inference receives
the full projected conversation. Task references reduce transport volume only.

## Development and compatibility

Plexus subscriptions load on the local LegionIO 1.9.55 checkout. The full integration
suite exercises Tasker, Conditioner and Transformer 0.4.0 on their matching LegionIO
revision `ca58b86668d0e8fe65741909727249d2a95d8add`. The chain requires the host to
preserve task metadata and results. A clean checkout in the monorepo can prepare that
test dependency without switching the sibling checkout.

```sh
mkdir -p tmp .ci-dependencies
mkdir .ci-dependencies/legionio
git -C ../../LegionIO archive ca58b86668d0e8fe65741909727249d2a95d8add lib legionio.gemspec | tar -x -C .ci-dependencies/legionio
bundle lock --local
bundle check
bundle exec rspec --format json --out tmp/rspec_results.json --format progress --out tmp/rspec_progress.txt
bundle exec rubocop -A
```

The local setup commands assume the other dependencies are cached. The Gemfile prefers a prepared `.ci-dependencies/<gem>` directory, then companion checkouts.
The packaged gem contains the extension and relationship template. Its dependency declarations
contain no local paths.

Two upstream integration details remain on the tested revision. The host batch expects
`LexRegister#opts`, which the tested transport lacks. Verify registration before provisioning.
The pooled Lite startup also closed some consumer channels before activation. The Lite
fixtures activate stock subscriptions on one thread. The RabbitMQ verifier exercises the
real host pool. Neither path patches the host.

## License

MIT.
