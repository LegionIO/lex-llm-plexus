# Changelog

## [0.12.6] - 2026-12-24

### Added
- Accept `tool_choice: none` on Converse to disable native tools for that run and persisted turns. Omitted or `auto` preserves host policy.

## [0.12.5] - 2026-12-23

### Changed
- Record each participant inference at ANY with the generated request ID and conversation ID. Selecting reviewers alone does not emit a model call marker.
- Require `legion-llm` 0.16.86 or later for streamed progress and enforcement of disabled tools even when a provider returns an unsolicited tool call.
- Require LegionIO 1.9.66 for runner registration, task lineage and persisted turn results. Exercise the matching framework extensions in CI.

### Fixed
- Submit broker entries through the host's execution policy when RBAC is loaded. A delivery cannot grant itself a caller identity or roles. Turn continuations retain their registered destinations.
- Forward the host subscription callback through Ingress. A retried turn stays pending until the final attempt and a failed follow-up publication cannot replay a completed turn.

### Added
- Set `extensions.llm.plexus.tool_choice` to `none` to keep a discussion or review focused on the supplied evidence. Every seat uses the native no-tools mode. The default `auto` preserves existing tool behavior.

## [0.12.0] - 2026-12-20

- Report live turns, comparison branches and nested reviews through the
  host’s canonical tool stream. The calling model still receives one result.

## [0.11.1] - 2026-12-20

- Run equivalent comparisons once within one native tool batch. Return the
  original run ID and call ID for duplicates with no additional turn usage.
  Keep changed arguments and independent model replies separate.

## [0.11.0] - 2026-12-20

- Summarize the actual authors, request IDs and word counts of shared and divergent
  turns from dispatch receipts. Keep this information out of participant prompts.
- Allow callers to page through recent synchronous results by full run ID
  in the same conversation. Tasker history still uses the terminal task ID.
- Keep integration test spools in a disposable home directory.

## [0.10.0] - 2026-12-19

- Accept exact model names and SSoT inference lane IDs in conversations,
  scrambles, deathmatches and nested reviewer pairs. Keep named seats and
  existing provider and instance pins. Derive missing seat names from their position.
- Preserve explicit lane IDs through Tasker and verify them against the serving
  route. Point agents to `legion_list_llm_offerings` for model discovery.

## [0.9.2] - 2026-12-19

- Return a failed Legion task with an `invalid_session` error for invalid
  conversation and deathmatch arguments. Keep direct Ruby and MCP validation
  exceptions separate from the task that invoked the model.
- Keep open-ended reviews and reviewer rotation consistent when Tasker
  resumes nested requests. Respect the remaining review depth and explicit
  deathmatch counts.

## [0.9.1] - 2026-12-19

- Make `max_turns` an optional integer on conversations, comparisons and
  deathmatches. The default is zero. Pass zero or `nil` (JSON `null`) for unlimited
  replies, or a positive integer for a fixed run. Replace any configured
  `"until_done"` values in `max_turns` and `deathmatch_turns` with `0`.
- Use the same closing votes for synchronous and persisted Tasker runs.
  Each comparison branch starts voting after the shared opening.
- Carry the turn count accepted by the MCP runner into nested Tasker reviews
  so a quoted integer cannot reappear when a child resumes.

## [0.9.0] - 2026-12-19

- Register Plexus runners through LegionIO tool discovery, including the A2A
  conversation, Chicken Scramble, deathmatch and review tools.
- Let an ordinary chat request a review without first opening a Plexus session.
  Use the host router to select reviewers when the caller has supplied no pair.
- Return reviewer conversations, positions and evidence to callers and share
  review results with subsequent participants, including after a scramble.
- Expose the review tool under the standard `legion-llm_plexus-deathmatch-request`
  name. Use `review_limit` and `review_depth` for optional operator limits.
- Keep the original reviewer order and depth in fixed-length synchronous runs
  when reviews end by vote. Open-ended runs still rotate through
  the supplied pairs.

## [0.8.0] - 2026-12-18

- Preserve the enclosing inference and tool timing when a synchronous reviewer
  runs another tool or ends with an error.
- Accept `review_context` for caller-supplied evidence shared across reviewer
  pairs and both comparison branches. Keep parent transcripts isolated.
- Return reviewer request IDs to the operator and include the request ID and
  stop reason on incomplete responses. Keep those IDs out of peer messages.
- Clarify tool inputs, source selection and how to handle an unavailable source.

## [0.7.1] - 2026-12-18

- Set `incognito: false` on every Plexus inference, including nested reviews.
  The host controls ledger content capture and retention. Each turn still has
  its own conversation ID.

## [0.7.0] - 2026-12-18

- Default synchronous conversations and private reviews to participant-controlled
  completion. Pass a positive turn count to request fixed-length work.
- Remove the question-length check and default ceilings on reply counts,
  evidence, shared observations, review requests and nesting. A reviewer can
  ask a narrower question using the next approved pair in rotation.
- Keep tool permission checks, ancestor-cycle detection and private review
  isolation. Task chains require explicit numeric turn counts.

## [0.6.1] - 2026-12-18

- Preserve completed model replies after a recorded server tool failure. Require
  a matching execution event and keep error details out of shared observations.
- Include review status in the log and return the failure code and turn on a
  failed review receipt so the operator can distinguish it from a split verdict.
- Explain the host's repeated-call guard in the open-ended prompt.

## [0.6.0] - 2026-12-18

- Accept `max_turns: "until_done"` for synchronous conversations, comparisons
  and deathmatches. Each speaker must close the discussion. Fixed counts and
  Tasker retain their existing behavior.
- Give both comparison branches their own reviewer grants and closing votes.
  Record nested reviews and count the shared opening and its reviews once.

## [0.5.1] - 2026-12-18

- Enable Plexus by default when the host loads the extension. Set
  `extensions.llm.plexus.enabled` to `false` to disable it. Conversations
  still run synchronously unless the host opts into task chains.
- Let `legion-llm` apply `llm.max_output_tokens` on each inference. Plexus
  no longer sets or carries its own `max_tokens` limit between turns.

## [0.5.0] - 2026-12-18

- Run conversations, comparisons and private reviews synchronously by default.
  Return the transcript, dispatch receipts and usage in the original runner call.
- Return review evidence directly to the requesting model in the native tool loop.
  Keep the Tasker relationship path available with `task_chains: true`.

## [0.4.0] - Unreleased

- Use ordinary subscription actors. Let host policy authorize runner execution
  and inference independently, with no service roles supplied by Plexus.
- Add an optional Boolean `fleet` to conversations, comparisons, deathmatches and the
  private review tool. Describe the default, choice of route and review handoff in the
  provider-visible tool definition.
- Preserve each requested route through native task continuations and branches. Verify
  actual dispatch receipts and reject unavailable routes. Nested reviews choose their
  own route and resume their callers on the original route.
- Exercise signed Fleet requests and replies with `bin/nested_review --fleet`.

## [0.3.0] - Unreleased

- Run conversations and reviews as LegionIO tasks. Entry runners return the first input.
  Tasker, Conditioner and Transformer deliver each subsequent turn through subscriptions.
- Fork comparison branches with native task multiplication. Persist each branch result
  independently, with the original task IDs and one shared prefix.
- Use the stock inference executor, RBAC, provider inventory and host tool registry.
  Only approved, verified observations are copied into the shared transcript.
- Schedule nested reviews through the same relationships. Resume the requesting seat
  from its recorded task and restrict the advice to that seat's next request.
- Store each public answer once and carry task IDs into later turns. Read a terminal
  branch through the paged `Converse.history` runner.
- Require explicit enablement. Let the host attach Core during extension discovery to
  keep LLM preloading separate from subscription startup.
- Verify native registration, task migrations, API requests and subscriptions through
  Lite and a disposable RabbitMQ node. Keep test fixtures under `spec/` and `bin/`.

## [0.2.0] - Superseded local prototype

- Run bounded two-seat and multi-seat conversations with validated routes, immutable public
  turns, deterministic perspective rendering and optional neutral reviewer labels.
- Swap earlier authorship at a turn boundary, substitute a model for one turn or a seat's
  remaining turns, and compare control and scrambled continuations from one shared prefix.
- Record per-turn request and route evidence apart from the transcript. Reject unrequested
  tools, private content, unpinned models and mismatched replies at the inference boundary.
- Let trusted callers grant a shared local tool catalog. Carry recorded observations across
  seats while keeping the tool exchange inside the acting turn.
- Add bounded private yes/no reviews, callable directly or as a model-initiated tool. Make
  nesting explicit per reviewer pair and count each review once against a shared budget.
  Return the positions to the caller and distinguish disagreement from abstention.
- Exercise the in-process router and executor against offline providers with deterministic
  sprinkler examples. Package the runtime independently of the Git index.

## [0.1.0] - 2026-08-13

- Initial `lex-llm-plexus` scaffold: cross-lineage model-to-model orchestration extension for the
  LegionIO LLM subsystem (codename: Chicken Scramble). Consumer extension (`llm_required? → true`),
  namespace `Legion::Extensions::Llm::Plexus`, sibling to `lex-llm-ledger`. Gem skeleton only — no
  runtime orchestration behavior yet.
