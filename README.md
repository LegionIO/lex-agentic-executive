# lex-agentic-executive

Domain consolidation gem for executive function, goal management, planning, and cognitive control. Bundles 23 source extensions into one loadable unit under `Legion::Extensions::Agentic::Executive`.

## Overview

**Gem**: `lex-agentic-executive`
**Version**: 0.2.31
**Namespace**: `Legion::Extensions::Agentic::Executive`

## Sub-Modules

| Sub-Module | Source Gem | Purpose |
|---|---|---|
| `Executive::Control` | `lex-cognitive-control` | Conflict monitoring, error detection, adaptive control signals |
| `Executive::ExecutiveFunction` | `lex-executive-function` | Miyake three-factor model: updating, flexibility, inhibition |
| `Executive::GoalManagement` | `lex-goal-management` | Hierarchical goal registry — decomposition, priority, lifecycle |
| `Executive::Inhibition` | `lex-inhibition` | Stop-signal model, prepotent response suppression |
| `Executive::Planning` | `lex-planning` | Goal-directed plan management — dependency graphs, replan limit |
| `Executive::Volition` | `lex-volition` | Five drives synthesized into intention stack — maps to `action_selection` tick phase |
| `Executive::WorkingMemory` | `lex-working-memory` | Baddeley & Hitch — capacity-limited buffer, verbal/spatial/episodic channels |
| `Executive::Flexibility` | `lex-cognitive-flexibility` | Cognitive flexibility — task switching, mental set shifting |
| `Executive::FlexibilityTraining` | `lex-cognitive-flexibility-training` | Structured training for cognitive flexibility improvement |
| `Executive::Load` | `lex-cognitive-load` | Sweller three-component model — intrinsic/extraneous/germane load |
| `Executive::LoadBalancing` | `lex-cognitive-load-balancing` | Load distribution across cognitive resources |
| `Executive::Disengagement` | `lex-cognitive-disengagement` | Controlled disengagement from tasks or mental sets |
| `Executive::Triage` | `lex-cognitive-triage` | Priority-based task selection under resource constraints |
| `Executive::Chunking` | `lex-cognitive-chunking` | Information compression into manageable units |
| `Executive::Inertia` | `lex-cognitive-inertia` | Resistance to switching — persistence in current cognitive mode |
| `Executive::Dwell` | `lex-cognitive-dwell` | Sustained focus on a single topic or problem |
| `Executive::Autopilot` | `lex-cognitive-autopilot` | Habitual/automatic processing mode |
| `Executive::DissonanceResolution` | `lex-cognitive-dissonance-resolution` | Resolution strategies for cognitive dissonance |
| `Executive::Compass` | `lex-cognitive-compass` | Goal-direction and navigation toward targets |
| `Executive::DecisionFatigue` | `lex-decision-fatigue` | Decision quality degradation after sustained choices |
| `Executive::DualProcess` | `lex-dual-process` | Kahneman System 1/System 2 routing |
| `Executive::ProspectiveMemory` | `lex-prospective-memory` | Memory for future intentions — reminder management |
| `Executive::CognitiveDebt` | `lex-cognitive-debt` | Accumulated cognitive obligations and deferred processing |

## Private goals

The ordinary goal engine persists synchronously through `legion-cache >= 1.4.10`
without holding its state mutex during cache I/O. Atomic callbacks verify the
current goal object and accepted state; index updates compare prevalidated bytes
and recheck once after a proven conflict. Failed or superseded persistence returns
false. Goal records and their index remain separate writes, so a failed index
write does not imply that its goal record was rolled back. Malformed index bytes
remain intact and use the existing safe recovery warning outside atomic callbacks.
Cache recovery passes the original exception and backtrace to native warning
handling while preserving the existing nil/empty recovery results. Cache 1.4.10
is resolved from RubyGems through the normal Gemfile and CI, without a Cache
source substitution.

GoalBridge reserves creation per legacy intention key within its existing owner.
Unrelated intentions may proceed concurrently; duplicate, failed-creation retry
and recursive-call behavior remain explicit. Goal creation and synchronous cache
writes run outside the application mutex. Only completed mappings enter the cache,
and a newer accepted mapping prevents an older snapshot from overwriting it.

Runners retain their registered operation inventory, with implementation support
on public faculty Helpers and existing domain owners. Both periodic actors remain
local with their original schedules. Declared keyword interfaces accept trailing
metadata; historical positional/default-Hash calls and the existing Volition and
Planning result formats remain compatible.

Compass retains every bearing and its lifetime views. Previously returned bearings
retain mutable confidence, which still participates in subsequent weighted results.
No new retention cap or silent eviction is applied to that domain state.

Local faculty retention uses native settings under `extensions.agentic.executive`.
`disengagement.max_goals` defaults to the existing 100-goal capacity: admission
reclaims oldest explicitly disengaged records and refuses excess intake while
retaining every active goal. `executive_function.max_update_history` is a new
completed-history limit, default 200; updates continue and `update_count` remains
cumulative even when older detail is removed. `inhibition.max_retained_impulses`
is a new retained-input budget, default 200: evaluated inputs can be reclaimed,
pending inputs remain intact, and intake reports non-admission when pending
signals fill the budget. `total_impulses` remains cumulative. All three settings
accept nonnegative integers; zero history does not stop executive updates, and
lowering intake capacity never evicts active goals or pending signals.

Deliberation uses the native JSON generator from `legion-json >= 1.3.0` for stable identity hashes. Existing
compact and pretty JSON identities remain readable only for the exact same
agent, identity and optional generation tuple. Restoring retains the saved scope,
goal IDs, withdrawals, vetoes and replay markers without resetting or rewriting
them. New goals use stable hashes; both historical encodings remain checked when
honoring a withdrawal after compaction.

Pursuit snapshots likewise retain their exact owner scope. The reader binds the
native compact or pretty encoding of that same owner tuple for every dependent
goal ID, fingerprint, attempt, seal, retirement and replay hash. Existing records
remain unchanged; new scopes use native compact JSON. Unknown encodings and
different owners remain invalid. Typed subject readers stay optional and their
host activation requirements remain in place.

`Legion::Extensions::Agentic::Executive::GoalManagement.deliberate` turns independent observations into scoped goals using the existing goal lifecycle. The caller owns the durable snapshot and authorization checks. Deliberation never starts an event listener, writes to the goal cache or dispatches a task.

```ruby
require 'legion/extensions/agentic/executive/goal_management'

signals = %w[review-1 review-2].map do |id|
  { id: id, source: 'human', kind: 'friction', domain: 'release_review', focus: 'rollback' }
end
result = Legion::Extensions::Agentic::Executive::GoalManagement.deliberate(
  agent_id: 'agent-1', identity: 'reader-1', generation: 'relationship-1', signals: signals
)
result[:selected].slice(:kind, :next_action)
# => { kind: 'prevention', next_action: 'isolate_cause' }

# Load the same private snapshot on a later turn.
snapshot = Legion::JSON.load(Legion::JSON.dump(result[:snapshot]))
same = Legion::Extensions::Agentic::Executive::GoalManagement.deliberate(
  agent_id: 'agent-1', identity: 'reader-1', generation: 'relationship-1',
  snapshot: snapshot, domain: 'release_review'
)
same[:selected][:id] == result[:selected][:id] # => true
```

Pass only trusted, ordered facts with stable event IDs. The caller verifies the person and supplies an optional `generation` to distinguish new relationships or projects. A corrupt snapshot or one belonging to a different owner raises `Legion::Extensions::Agentic::Executive::GoalManagement::InvalidSnapshot`. Domain, focus and method use short machine labels. Optional `at` is a Unix timestamp. No free-form transcript is needed.

| Source | Signal | Decision |
|---|---|---|
| Human | `accepted`, `question`, `friction` | Two distinct observations can justify preparing evidence, pursuing an inquiry or preventing rework. |
| Human | `preference` | A standing priority takes effect immediately and supersedes earlier preparation choices in the domain. |
| Verified | `failure`, `skill_gap`, `success` | Two failures with a matching method can justify practice. A verified success retires that method gap while keeping other commitments open. |
| Human | `resolved`, `disconfirmed`, `abandoned`, `revoked` | Target a goal by `goal_id` and optionally `revision`. A domain-wide revocation retires preparation goals only. |
| Human | `rejected` | Ordinary negative feedback retires inferred preparation. Two fresh approvals can qualify it again. Explicit standing priorities remain intact. |
| Human | `rejected` with `veto: true` | Stop all pursuits for exactly this domain and focus, even before a goal exists. Only a newer explicit `preference` for the same pair restores eligibility. |

An optional `preferred_focus` on one accepted or rejected observation restricts inferred preparation to the choice supported by the learning client. Pass `nil` to abstain. Omitting the field uses recent votes. Neither ranking can substitute for two independent approvals. One goal may be active per domain. Equal priorities yield no selection.

Persist `result[:snapshot]` inside the owner's private transaction. `changed` means the snapshot consumed evidence, including an unmatched receipt that must never attach to a future goal. Acknowledge closure only if the specific goal in `result[:goals]` names that event ID in `closed_by`. A completed method check leaves human benefit unproven.

Each snapshot retains up to 16 open goals, 16 recent closures, eight evidence IDs per goal and 256 recent event IDs. The caller provides durable deduplication beyond that window. Abandonment and revocation retain compact withdrawal records beyond closure history. At 128 distinct withdrawals, new inferred goals pause and new standing preferences remain possible.

`result[:vetoes]` lists exact `{ domain:, focus: }` pairs under standing stops for the scoped relationship. Active stops never expire. The snapshot can store 256 such pairs. If all are active, a new pair raises `RangeError` so the caller can report that it could not record the stop.

### Goal settings

Override individual values under `extensions.agentic.executive.goal_management`.
Executive registers [defaults](lib/legion/extensions/agentic/executive/settings.rb) when loaded. Both standalone and hosted clients read the current settings on each review. Partial overrides and reloads preserve sibling extensions and unspecified keys.
For example, this configuration requires three observations and pauses new work when two reviews are waiting.

```json
{
  "extensions": {
    "agentic": {
      "executive": {
        "goal_management": {
          "min_support": 3,
          "max_waiting": 2,
          "base_priority": { "inquiry": 0.7 },
          "prompt": { "max_preferences": 3, "body_bytes": 1200 }
        }
      }
    }
  }
}
```

| Setting | Default | Effect |
|---|---|---|
| `base_priority` | prevention 0.65, skill_gap 0.60, inquiry 0.55, preparation 0.50 | Initial scores for the four goal kinds. Each score must be between 0 and 1. |
| `support_boost`, `explicit_priority` | 0.04, 0.95 | Each additional observation raises the score up to 1. A standing preference takes precedence. Both settings accept 0 to 1. |
| `min_support` | 2 | Require 2 to 8 independent observations for goals without a standing preference. |
| `max_open` | 16 | Pause new inferred goals at 1 to 16 open agenda entries. Existing goals and explicit preferences retain the fixed 16-entry storage capacity. |
| `max_closed` | 16 | Show the latest 1 to 16 closed agenda entries. |
| `max_prior_grades` | 16 | Consider 0 to 16 earlier goal histories after the original work leaves the list. Set to 0 to use only current goals. Changing this limit does not erase feedback. |
| `max_evidence` | 8 | Count and show 2 to 8 evidence IDs per agenda goal, keeping the first ID and most recent observations. Must cover `min_support`. |
| `min_explicit_confidence`, `min_inferred_confidence` | 0.8, 0.7 | Minimum confidence to propose or advance a need or opportunity. Operators can raise each threshold up to 1. |
| `min_inferred_evidence` | 2 | Require 2 to 64 distinct qualifying votes for inferred work. |
| `max_waiting`, `candidate_limit` | 4, 32 | Pause new work at 1 to 16 pending reviews. Offer 1 to 32 candidates at a time. |
| `attempt_limit` | 12 | Allow 3 to 12 attempts across planning, drafting and verification. The original per-stage failure and revision limits still apply. |
| `retry_seconds` | 60 | Positive integer delay after access denial or temporary policy suspension, or when the budget supplies no deadline. A supplied deadline always wins. |
| `stop_words` | [Built-in words](lib/legion/extensions/agentic/executive/settings.rb) | Additional words to ignore when checking new drafts. Each word must be 1 to 64 UTF-8 bytes. The original grounding checks still apply. |

When Memory supplies `support_ids` on an inferred need or opportunity, Executive
checks those IDs against the full `evidence_ids` ledger and offers only the qualifying
votes to Self. An observation can remain in the ledger for withdrawal even if its
confidence is too low to justify new work. Older clients that supply only
`evidence_ids` keep their original behavior.

Invalid settings raise `ArgumentError`. A review applies human decisions against the saved revision, then refreshes priorities.
Stricter confidence or attempt limits withhold the next step while retaining the current goal and receipts.
The scheduler checks a temporarily suspended active step again after `retry_seconds`.
The check consumes no model budget and preserves the current attempt and evidence.
Held, withdrawn and terminal goals wait for their own explicit transitions.
A settings change cannot extend a lease, erase a withdrawal or regrade an already verified draft.

The `max_closed` and `max_evidence` limits affect the returned agenda. Executive retains the original records for duplicate checks.
The 256 recent event IDs, 128 withdrawal markers and 256 stops remain fixed so reducing a budget cannot make old events or denied work eligible again.

### Model request limits

Set these values under `extensions.agentic.executive.goal_management.prompt`.
Each default is also the maximum accepted by the stored record and delivery formats.

| Setting | Range | Effect |
|---|---|---|
| `max_preferences` | 0–6 | Bound the topic and value pairs sent to the model. Direct settings take priority. All bound preferences still participate in withdrawal checks. |
| `title_characters` | 3–160 | Maximum title length in Unicode code points. |
| `body_bytes` | 24–3500 | Maximum UTF-8 body size. The body still needs at least 24 characters. |
| `item_bytes` | 28–4096 | Maximum UTF-8 size of the complete title, newline and body. Each field leaves room for the other field's minimum length. |
| `list_items` | 1–4 | Maximum steps, criteria or review quotes per list. |
| `detail_characters` | 8–320 | Maximum length of the objective, benefit and review reason. |
| `list_item_characters` | 8–240 | Maximum length of each step, criterion and review quote. |

Each request and its response checks use the same field and byte budgets. A saved plan or draft that exceeds a new budget waits intact for a compatible limit. A changed request invalidates an outstanding model response. Its lease still expires at the original deadline.

## Pursuing a private initiative

An optional `subjects:` reader on `Initiative` supplies current system questions
with their exact wonder source, wording and priority. The existing selector may
choose or abstain; source traces supply no human evidence. Typed adoption writes
version two only when selected. A missing reader preserves existing typed state
and withholds work; a successful empty read reconciles removed sources.

Eligible research can receive an optional host `inventory:` reader through
`WorkCycle`. It considers whole descriptions of operations, local calculations
and workflows within existing evidence and time limits, then checks their source
commitments again before forwarding and commit. An unavailable reader leaves
ordinary work available. Lexical matches suggest investigation and confer no
execution authority. The workflow owner separately validates and installs a typed
proposal through its native structured surface. Ordinary draft text retains its
existing text format and screening.

Volition's `form_intentions(include_sources: true)` adds a frozen
`intention_sources` map for accepted active intention IDs. Default formatting,
`current_intention` and `intention_history` remain unchanged. This in-memory stack
provides no durable continuity across restart.

Research receipts retain returned `source_agent` and optional revision or family
only when supplied, alongside source ID and exact SHA-256 content digest. Missing
publisher metadata stays unknown. Native storage may already have shortened a
publisher identifier; these receipts cannot recover it or establish recipient benefit.

`Legion::Extensions::Agentic::Executive::GoalManagement.pursue` turns a continuing need or opportunity into a private work product. For example, someone comparing glazes between firings might benefit from a reusable record sheet. Executive can plan, draft and review that sheet on successive idle ticks.

### Goal execution

`Legion::Extensions::Agentic::Executive::Runners::Goals.advance` is the registered job.
The LegionIO host supplies runner registration and dispatch. Standalone callers
can exercise the runner module with their own local receiver.
The local Tick trigger supplies `tick:`, `started_at:`, `prepare_only:` and
an opaque `operation_id:`. The framework may attach a tracked `task_id:`.
The runner is excluded from HTTP routing, remote subscriptions and model tools.
The host binds `Legion::Extensions::Agentic::Executive::Helpers::GoalRoutes.context`
at boot and calls `GoalRoutes.unbind!(context: callback)` after draining.
An older host cannot clear its replacement. After Runner admission, the callback checks
the wake against the current boot, owner and project, then yields the local
operation and capabilities. Executive loads without GAIA. A standalone call
without a bound operation returns `inactive`.

One wake performs one preparation, approved comparison or leased initiative
step. A later heartbeat cannot make a still-current operation stale. The host
rechecks the selected work inside the store transaction. After the final
lease lookup Executive verifies the policy revision, owner and scheduled
operation again before sending anything to the provider. A stop followed by
a release invalidates the outstanding claim. Executive runs inference outside
the transaction and checks authorization, lease, stage and evidence on return.
Existing local callers can still supply their own
`lock:` for reservation and completion.
The private record retains the operation reference, disposition, time and
assigned task ID when present. Model requests, leases and partner records
stay out of task arguments and results.

Only `prepared`, `checked`, `planned`, `drafted` and `ready` report advancement
to success relationships. A stale wake, deferred attempt, rejected output,
retry or replan carries no success credit. Unexpected exceptions reach Runner.
After a crash, pending work can be reissued. An expired model lease may require
another attempt, so a recorded result does not guarantee a single provider call.

For a tracked `advance`, a stale wake, an empty preparation or a declined
initiative reservation reports `task.skipped`. The nested stage receipt keeps
its original disposition. The idle budget owns the next due time. Provider
timeouts and other failed attempts retain the original failure and reason.
Calls made outside Runner keep the existing symbol statuses.

The `advance` definition opts only `success` and `status` into task persistence
on a host supporting declared outputs. A relationship can require both a
completed task and a saved `ready` result. The earlier `planned` and `drafted`
results keep their distinct status. No question, prompt or draft belongs
in that shared task record.

### Research during a goal

Executive can check an approved reference while planning, query Apollo
while drafting, then ask Plexus to challenge a particular claim. The next
choice receives the question and observations from the earlier checks in
that conversation. The model can stop as soon as it has enough information.

| Stage | When research runs |
|---|---|
| `plan` | The host identifies a currently approved reference and supplies its revision. |
| `work` | A scheduled draft has a scoped grant. A measured technical question can add the corresponding Synapse report. |
| `verify` | The draft needs an independent check or its own Plexus review reported disagreement or an unresolved question. |

Verification starts a fresh conversation with the need, plan and draft.
It can locate earlier sources by reference, without inheriting the writer's
questions, summaries or reviewer messages. When rechecking a disputed
Plexus result, the same reviewers are excluded.

Executive compares each operation and its normalized arguments to earlier
checks on the same goal, including after a retry or restart. A Synapse
report can be read again when the measured evidence changes. Knowledge and Apollo may both return the same
passage. When the source ID and digest match, the writer is instructed
to count one observation and keep both references.

The host passes an optional `research:` callback with the admitted operation.
It resolves the current owner and worker and returns a scoped LegionIO MCP
server. Executive uses GAIA's existing structured reasoning path to select
one advertised name and a question. Executive supplies the arguments. The
model cannot pick an identity, provider or review budget. The job rechecks
the lease, owner and policy between turns and before saving. Without an
authorized server, the ordinary plan, work and verification steps still apply.

| Tool | Evidence used by Executive |
|---|---|
| `legion-knowledge-query-retrieve` | Relevant document passages with source IDs and available revisions. |
| `legion-apollo-knowledge-query_knowledge` | Returned knowledge entries. A broker acknowledgement supplies no evidence. |
| `legion-llm_plexus-deathmatch-request` | A review with automatic reviewer selection and nested tool use disabled. Both sides must fit. Requires the Plexus `tool_choice` setting introduced in [Plexus #2](https://github.com/LegionIO/lex-llm-plexus/pull/2). |
| `legion-synapse-gaia_report-gaia_reflection` | Confirmed workflow successes and failures for the exact runner and function in a technical question supplied by the host. Requires Synapse 0.4.42 or later. |

A technical question can guide a check. It carries no personal preference,
permission or benefit credit. After drafting, Executive keeps call IDs, tool
names, source IDs and content digests with the matching attempt. Raw excerpts
stay in the active conversation. A verified goal can report its references
in `research`. A rejected draft or withdrawn need loses those references.
Restarting between drafting and verification preserves the references without
repeating the lookup.

### Reviewing one goal

On a host with the GAIA owner review routes, take a pursuit ID from
`bundle exec legion gaia mind --json`, then inspect the checks.

```sh
bundle exec legion gaia review "$PURSUIT_ID" --json
bundle exec legion gaia review "$PURSUIT_ID" --stage verify
```

The corresponding requests use `GET /api/gaia/goals/:goal_id/review` or
`GET /api/gaia/goals/:goal_id/review/:stage`. The host supplies the owner and
project. In process, `Initiative#goal_review(goal_id:, reference_revision:)`
returns the reviewed goal and a separate `research_turns` array.

Each turn identifies the stage, attempt, round, action, bounded question
when applicable, result status, measured duration and stage outcome.
When a question copies a full passage from an earlier tool response, the
review cites its round and item. For example, `[source 1.2]` points to
the second item returned in round one. The live tool receives the full query.
`provided_to` records where the observation was sent. It cannot establish
how much weight the model gave it. The summary uses structured findings
such as measured workflow counts, an approved heading, Apollo confidence
or the reviewers' agreement. Source references carry IDs and digests.
The snapshot omits source passages, model rationale and transcripts.

When a required source check blocks work and no current draft remains,
the owner can see the specific failure reason, such as `invalid_citation`.
The permitted `research_calls` records identify the call, stage, attempt,
round, tool, status and outcome. They contain no question, source identifier,
digest, passage or draft. A current tool restriction can remove the call.
Held or withdrawn goals remain unavailable.

The owner can distinguish an empty check, a duplicate, a refused result
and an unavailable tool. Earlier records with only draft references retain
those references and report `legacy`. A held or removed goal yields no
review. A changed reference approval or a disabled tool withholds affected
turns. The ordinary goal report keeps its existing fields.

Configure `extensions.agentic.executive.goal_management.research` to change
the following limits or disable individual tools.

| Setting | Default | Effect |
|---|---|---|
| `enabled` | true | Permit research on eligible scheduled steps. |
| `stages` | `plan`, `work` and `verify` enabled | Disable a phase independently. The host still has to establish a need. |
| `tools` | `knowledge`, `apollo`, `plexus` and `synapse` enabled | Switches combine with host capabilities and current grants. For example, `{"plexus": false}` disables reviews only. |
| `max_rounds` | 3 | Choices per eligible stage attempt, each allowing one call. |
| `max_turns_per_goal` | 36 | Stop admitting research when the goal reaches this many turns across all stages and retries. The snapshot supports up to 128. |
| `max_items` | 4 | Maximum source records per tool response. |
| `question_characters` | 512 | Maximum characters per lookup question. |
| `max_output_tokens` | 4,096 | Output budget for each research choice, including any reasoning charged by the model. Explicit lower settings and route limits still apply. |
| `evidence_bytes` | 65,536 | Combined byte budget for prior check summaries and encoded sources in one attempt. Each item must fit in full. |
| `max_elapsed_seconds` | 45 | Stop admitting research turns after this interval. Active calls keep their own timeouts. |
| `plexus_turns` | 2 | Reviewer turns per Plexus call, with a minimum of two. |

### A requested work product

A reviewed explicit need can carry `deliverable_requirement` with a `format` and zero or more literal `criteria`. The requirement belongs only to that need. Self receives one eligible format for the work. An unrelated request can still choose a different approach. A changed requirement invalidates the previous attempt.

| Requested format | What the worker produces |
| --- | --- |
| `checklist` | An unchecked action and an observable pass condition on every line |
| `comparison` | At least two alternatives, each paired with its distinguishing feature |
| `diagnostic_questions` | One question and the observation needed to answer it per line |
| `draft` | The complete text of the requested draft |

The model proposes the paired items. The host validates their lengths and counts, renders each pair, then adds any required source references. The existing response keeps `title` and `body`. When explicit conditions are present, a successful review must cite distinct, ordered excerpts of that body covering them. A proposed test is not evidence that anyone ran it. Document citations and an independent challenge have their own checks on the same draft.

When the person requests a checklist with per-item sources, the private writer returns a title and an `items` array. Each entry starts with a `source_quote` from the admitted Knowledge lookup. The writer derives one `check` and one observable `pass_condition` from that passage. Executive validates the row and supplies one empty checkbox and its citation. The host verifies the passage again for the reviewer. A peer assessment cannot supply a missing passage.

For both ordinary and cited checklists, Executive removes leading empty boxes such as `[ ]` and `☐` before checking for duplicate actions. It renders one `- [ ]` per action and rejects actions marked complete or crossed out. Symbols inside the action and units such as `[mm]` stay intact.

Executive compares the checklist with its planned steps before attaching citations. Repeated boxes and separators cannot disguise a copy of the plan. Reusing an action with a new, supported pass condition is allowed.

The writer and reviewer distinguish an unknown rule from an unknown value. Both should remain open when the evidence does not establish applicability. A proposed method or a possible cause stays conditional. The reviewer must check any added acceptance condition or attribution against the source. A statement about what a reviewer confirmed requires its own support. These judgments depend on the reviewer, alongside the mechanical checks on literals and excerpts.

For an explicitly requested checklist, the verifier checks each action and its pass condition against the reviewed need, explicit requirements and any authenticated passages. Executive checks literal code, addresses, identifiers and numeric pass conditions separately. Each item can use its own cited passage or the passages approved for the whole document. A generated plan, a reviewer opinion or a lookup question cannot supply a missing fact. The verifier still judges the meaning of prose, including whether a cited bound applies in the stated direction.

When a concrete value is unknown, the checklist can identify the configured value to inspect and the observable result that would satisfy the check. A failed verification uses the existing single replan. Repeated failure blocks release. A read of an earlier unsupported answer withholds its text and verification credit. The owner can retry it explicitly without erasing the saved record on read.

The same evidence rule covers symbolic limits in free-form work, including a checklist selected by Self without a requested format. A tolerance such as `±2 mm`, an inequality, a percentage or a numeric interval needs support from the reviewed need, an explicit condition or an applicable authenticated passage. Numbered headings and ordinary counts remain available. The existing verification step still judges limits expressed only in prose.

If the draft introduces an unsupported limit and the plan itself is clear of unsupported limits, an ordinary work correction keeps the original plan, criteria, evidence and user constraints. The correction asks for the applicable specification and leaves the unknown value open. A second invalid draft blocks the work. Both attempts use the normal budget. Only an admitted draft reaches the reviewer. Source-bound work, required challenges and temporary specialist checks keep their existing verification path.

The reviewer sees the configured total character limit for its reason and a writing target per criterion. Four checks under a 320-character limit allow about 80 characters each. The checks and their quoted excerpts must still be supported. An empty list of criteria cannot proceed to review.

For a checklist selected by Self, the product and plan may use different languages. If a criterion has no direct word match in the body, ordinary verification can associate each plan criterion with a short local ID. The reviewer returns the ID, exact original criterion, a distinct excerpt from the body and an explanation tied to that excerpt. The host checks the order, text and explanation before it accepts the reply. The labels and explanations share the original review budget. When the labels would leave too little room to explain each check, the original verification rules apply.

Checklists with per-item citations use the same verification call to link translated criteria, whether the owner asks to see the passages or only their references. The verifier still has to assess each cited item, satisfy the explicit product conditions and address any independent challenge. The stored verdict retains text quotations and one reason. An earlier unlinked approval keeps its original checks.

### Requests for primary evidence

A supported need or opportunity can carry an `evidence_requirement` from a reviewed human request. Its `source` describes the requested material. Its `references` list contains exact document labels when supplied. A label grants no access. The scoped host authorizes each lookup and validates the current owner and document revision.

For this work, the first research choice must find a primary passage through the available Knowledge tool. The model supplies exact supporting excerpts. Executive checks them against the authorized passages and adds the document label, section when available, and entry ID. A scope of `item` requires one supporting excerpt per nonempty line. A scope of `work` cites the deliverable as a whole. The stored receipt retains the document label and identity, entry ID, revision and content digest. It omits paths and the supporting excerpts.

Alongside each citation the host retains its byte offset, length and SHA-256 digest. At verification it uses the existing `current_source:` callback to recheck the same owner, document revision and bytes. Only the cited excerpts reach that review. A match identifies the source. The independent reviewer still has to check whether it supports the claim.

For an explicit request to show the exact passage beside each check, a compatible host can attach `display: 'verbatim'` to the reviewed `evidence_requirement` with `scope: 'item'`. The choice belongs to that checklist alone and grants no document access. The reviewer checks whether a procedure could meet the source while failing an added condition. Such an unsupported requirement is a reason to reject the work.

For the selected answer only, the host may pass a block to the existing `verify.call(texts:)` callback from `Initiative#source_receipts`. A current grant, the matching Knowledge call for this draft and the exact ordered spans are required. On success the block receives the complete artifact with its passages and any authenticated challenge footer. The host may use it only after the final permission check succeeds. The stored body keeps the references alone. Older labels and whole-work citations never opt in. A changed, missing or oversized passage withholds the whole presentation. No text is clipped. Viewing a checklist earns no helpfulness rating.

When a requested checklist uses `item` scope, the verification response includes one `item_reviews` entry per item in order. Each entry repeats the exact authenticated excerpt in `source_quote` and assesses the `check`, `pass_condition` and any further `implications`. For example, a passage defining a completion record can support a check for that record. Its absence alone cannot establish that repeating an action is safe.

An `unsupported` judgment prevents an overall approval from releasing the work. The normal replan limit applies. An approval with a missing, invented or misplaced excerpt uses the existing invalid-output budget. A reviewer can decline without manufacturing proof. These assessments stay inside the current verification call. Existing receipts, stored verdicts and owner responses keep their format. The model still judges meaning and can make mistakes even when every excerpt matches.

For a verified requested checklist or a product containing a symbolic limit, `Initiative#source_receipts` can also yield `goal_id:`, `spans:` and `verify:` to the owner of the existing source check. Pass the freshly authorized excerpts to `verify.call(texts:)`. A result of `true` supports the literals. A result of `false` identifies unsupported details. A result of `nil` means the submitted passages did not match the saved spans. Only an exact current batch can support a grade or a deliberate retry for unsupported details. Plain work without a limit requests no additional excerpts. The usual receipt return value stays unchanged.

Knowledge can report a filename collision before ranking results. Executive also checks the document and revision identities of every returned match for a selected label, including secondary citations and results beyond the prompt budget. Multiple sections from one document can support a claim. A label mapping to distinct documents or conflicting revisions stops the attempt before the model receives those passages.

If a timeout interrupts drafting or verification calls for a replacement draft, its new attempt must obtain the requested passages under a current grant. Executive allows that Knowledge lookup even when the question is unchanged. The same lookup runs at most once per attempt. Existing limits on research turns, retries and replanning still apply.

Before delivering work the host rechecks `source_receipts(goal_ids:)`. An empty list on a marked goal means the sources are unavailable. An explicit owner retry can replace an older verified draft only when the host confirms that the exact source batch is stale. It cannot override a hold, revive the old draft or refund the spent budget. Unmarked work keeps the existing selection policy and may finish with no tool calls.

### Explicit review requests

A reviewed, explicit need can carry `review_requirement` with `kind: 'independent_challenge'` and the exact proposition in `claim`. This field belongs to the same need as the requested deliverable. It does not authorize an operation. Earlier work without this field keeps its optional research behavior.

The worker first obtains any required primary passages. It then offers the registered `legion-llm_plexus-deathmatch-request` operation for the exact claim, within the existing research limits. The host checks the current scope, the question, the complete transcript and both reviewer seats against the dispatches. The selected model IDs may be identical. The owner’s research review reports `same_model` when the dispatches supplied those IDs. A missing field means the model identities were unavailable.

The drafting turn can use the returned challenge. The independent verifier receives the original need, the draft, the recorded assessment and any authenticated source excerpts. A pass requires an exact excerpt from the draft showing how it addresses the challenge. A review cannot establish that an external test ran, that a system recovered or that the person benefited.

When Executive adds citations, each review quotation must include the writer’s own text. A document label, heading or entry ID by itself cannot satisfy a plan criterion, product condition, challenge or independent check. A quotation may include the reference alongside the relevant text. The reviewer still judges whether the passage supports the assertion.

The host renders the assessment and model information on a separate line such as `[Plexus · disagreement · same model ID]`. The line comes from the authorized review receipt on each read. It stays outside the verifier’s quote collection and counts toward the original delivery budget. Competing Plexus verdict labels and forged footers stop the draft with `invalid_review`. A plain reference to Plexus as the subject of the work remains valid.

If the same work requires current primary sources, Executive includes approved excerpts in the question shared by both Plexus reviewers. It uses the existing claim and access checks, without granting another lookup. The entire question must fit `question_characters`. A long document can contribute a complete passage selected around terms from the claim. When a required source cannot fit, the attempt stops before dispatching a bare challenge.

The writer sees the recorded votes as opinions. Only a passage or complete sentence that matches the supplied material and the corresponding reviewer’s answer can be presented as a quotation. Other positions have unresolved support. The host checks the full question returned by Plexus and retains the original claim question with the source references in the owner’s review.

If an earlier ready draft contains a competing label, the owner sees `review_status: withheld` and the draft cannot earn a new vote. An explicit retry can retire that invalid presentation while its permissions are still current. A document-backed draft also requires the host to reconfirm the identical source batch. Read-only inspection never starts another attempt.

Use the owner’s goal and review views to distinguish a required review from an optional one. An unavailable review stops with `missing_review`. The owner can retry after restoring the grant or budget. A later opt-out or a missing required receipt withholds the reviewed artifact. The worker keeps the current deadline, turn limit and source grant checks throughout.

Standalone `GoalManagement.pursue` has no trusted Plexus receipt boundary. A goal with an explicit `review_requirement` therefore fails closed with `missing_review` instead of releasing a text-only verification; hosted initiatives pass only the confirmation derived from their authorized receipt.

### Following an Executive job

For ordinary goal decomposition, look for `action=gaia_llm_call` with
`source=lex-agentic-executive` and `operation=decompose`. The native
`unknown` event records the chat prompt size in bytes and any available
goal and task IDs. A session that requires a further `ask` receives its
own event. Heuristic decomposition and an absent LLM produce no call event.
GAIA marks the model turns for a research decision and the resulting stage. Follow
`action=tool_call` and `action=tool_observation` by call ID to see which
source returned observations. `action=goal_research` reports admitted bytes
and successful receipts. A provider timeout returns to the existing idle
budget before another request.

At debug level, follow `action=reserve`, `action=inference` and `action=finish`.
An expired lease, a changed request and a revoked owner have distinct reasons.
Provider time covers the model call. The runner reports the full job duration
with `action=advance` and the returned stage. Only an advanced stage earns an
info entry. Warnings flag invalid model output, refused checks and blocked work.
For a release check, `action=measure` counts comparisons. Look for
`action=advance status=checked` to confirm that the host saved a fresh result.

These entries use Legion's logging context. Tool requests identify the
operation and tool. The registered task receipt contains the disposition
and stage, leaving the research conversation in the active call.
All Executive runners use the same logger. Debug output covers decisions such
as control mode changes, task switches and intention selection. The flexibility
timer logs changes in switching cost and stays quiet when the cost is unchanged.
Direct `update_goal_from_task` calls distinguish unmatched, terminal and
unhandled events from a new goal status. The event listener reports only
its own matched deliveries. `decay_urgency` counts intentions whose urgency
actually fell, leaving empty and unchanged passes quiet.

Direct queries and reports emit one lazy debug message with the operation and
a count, a numeric summary or a yes/no result. A lookup can report that it
found a record without logging the search terms, identifiers or returned data.

### Local release checks

`ReleaseCheck.predict(input:, method:)` accepts only `required`, `fixture_fields`,
`contract_fields` and ordered active `stages`. It returns the missing fields for
`fixture_replay` or `contract_diff` without reading observations. The optional
version-two `prediction_inputs` decoder removes occurrence and observation references.
Legacy `measure` documents and receipt identities retain their existing contract.

For an active release review, the host can schedule one private comparison after
it accepts a journal entry linked to the existing goal. The host needs two current
approvals in the same relationship and project. One covers the reference
supporting the goal. The other permits a structured release check. Supplying
a method, document, owner or verdict in job arguments grants no access.

The operator can approve a JSON document with the following shape.

```json
{
  "task": "release_review",
  "focus": "rollback",
  "trials": [
    {
      "required": ["queue"],
      "fixture": { "queue": "jobs" },
      "contract": ["queue_name"],
      "observed": { "queue": "events" }
    }
  ]
}
```

Use the selected `rollback` or `upgrade` direction. Each trial supplies the
reader's required fields, an archived writer fixture, the writer's declared
fields and an independently observed input to the reader. In this example,
replaying the fixture correctly predicts the presence of `queue`. The declared
contract incorrectly predicts that it will be missing.

Executive compares the full set of missing required fields. The check establishes
field presence only. Values, types, runtime compatibility and release safety
require separate verification. Supply 1–64 distinct trials, each with 1–64 fields
per list or flat record. Field names may use letters, digits, dots, underscores
and hyphens, start with a letter or underscore, and contain up to 64 characters.
Repeated field observations or extra verdict fields invalidate the document.

`ReleaseCheck.observation_ids(document:, focus:)` gives the host the same
ordered IDs that the comparison uses. It returns an empty list for an invalid
document. A caller can identify earlier or partially overlapping observations
without running either comparison or awarding credit.

The job runs the preferred method first when one is available, then evaluates
the alternative against the same observations. The host rechecks permissions
and the selected goal before recording fresh evidence. `status: :checked` means
the measurements committed, including any incorrect predictions. Revoking
either approval removes the associated measurements from subsequent choices.
No inference runs on that job.

### Private initiative lifecycle

The host supplies a stable `agent_id`, a SHA-256 `identity` key and a SHA-256 `generation` covering the relationship and project. Keep the optional `domain` fixed within that scope. No private record goes to the ordinary goal cache or task dispatcher.

1. Pass **all current** eligible facts from `Legion::Extensions::Agentic::Memory::PartnerKnowledge.review` to `pursue`, together with the latest snapshot. Only supported needs and opportunities compete. Missing or changed evidence invalidates the associated work and its learning history.
2. Pass the returned `needs` and `history` to `Legion::Extensions::Agentic::Self.choose_initiative` under the same owner. Submit a chosen `selection` to `pursue`. Persist the returned snapshot atomically before starting work.
3. Claim the private `next_step` within the host's budget and build its structured request via `Legion::Extensions::Agentic::Executive::GoalManagement.pursuit_request(step: next_step)`. The host selects an authorized provider. Structured calls have no executable tools. A scoped draft may use the [research conversation](#research-during-a-goal) before writing. Validate the scope and lease again before accepting the result.
4. Submit an `event` containing the step's exact `goal_id`, `attempt_id` and `stage`, a unique event `id`, and either the structured `result` or `error: true` for invalid output. Keep provider timeouts and availability delays in the host scheduler. Each retry receives a new attempt ID and a correction for the failed field or delivery limit. A second invalid response at one stage blocks work. A failed quality check allows one revised plan. The total limit is twelve attempts per pursuit.
5. Render the owner-scoped `goals` projection only. The private snapshot and pending step can contain an unverified draft. A ready artifact requires a separate positive check citing a distinct verbatim excerpt for each criterion. This verifies a property of the text. It does not establish external facts or prove the person benefited.
6. Attach explicit human feedback using `stage: 'feedback'`, the scoped goal ID, an event ID and an `outcome` of `helpful`, `unhelpful`, `resolved`, `cancelled` or `forgotten`. Only the first two grade benefit on a verified draft. Cancelling or forgetting removes that pursuit and its history. The caller also owns erasure of the underlying fact.

For a technically blocked pursuit, an explicit human `outcome: 'retry'` returns the need to Self for a new decision. A changed, relevant preference can also justify another proposal. Neither case starts work directly or refunds the host's budget. A new pursuit receives a new goal ID. Human closures and cancellations remain closed.

Both pending and suspended withdrawal requests pause work on the affected
evidence. During a learning pause the host can pass `select_next: false` to
`Initiative#record_feedback` to complete an authorized removal without selecting
another goal.

Model field lengths count Unicode code points. By default the title can contain 3–160 characters and the body 24–3,500 characters. To fit the answer channel, the body must also fit 3,500 UTF-8 bytes, and the title, one newline and body must fit 4,096 UTF-8 bytes together. Oversized work is returned for revision without clipping the text.

The agenda admits one active pursuit at a time. By default, four outstanding reviews pause new work. At most 16 goals, 32 new candidates and the bounded history of work, checks and benefit reports are retained or offered in one context. `valid_pursuit?` checks restored state against its owner. Durable deduplication and cancellation fences for external operations belong to the host.

An owner report can ask whether the `max_waiting` limit prevented another
supported need from reaching selection.

```ruby
waiting = nil
goals = initiative.goals(on_wait: ->(reason:, **) { waiting = reason })
```

The optional callback receives `:ready_queue_full` once when the review
limit is reached and an unheld candidate remains. A full list alone leaves
`waiting` unset. The callback receives no evidence or identifiers. This
read keeps the usual goal list and starts no selection, job or model call.
The owner can review an existing result before the next selection.

### Independent checks when a specialist is unavailable

After validating the current Mesh and Apollo evidence, the host can mark a
draft or review claim with `verification: :verify_alternative`. The writer
then proposes an alternative that applies only while the usual check is
unavailable. The writer keeps the condition and the alternative on one
line separated by `→`. The reviewer must quote both parts together before
the draft can be shown. The ordinary criteria still apply.
This checks the proposed procedure only. It does not report that anyone
ran it, alter a preference or record a successful external operation.

The host rejects a stale response after a rejoin. Once a draft needs the
extra review, its requirement survives restarts, retries and peer expiry.
Only a flag stays with the pending draft. Approval, replanning, withdrawal
or a blocked review clears it. The stored review format remains unchanged.

### Learning after a goal leaves the list

`Initiative#history` returns a copy of the reviewed attempts, checks and
human ratings available to Self in this scope. A read neither schedules
work nor writes to the snapshot. Each check or rating names its attempt.

Suppose the owner rates a checklist unhelpful. After 15 other closures,
the next goal can displace that checklist. The old draft, plan, tool
results and instructions leave the working list. Self can still consider
the attempted approach, what passed verification and the owner's actual
rating. A blocked attempt with no assessment records only that the approach
was tried. The selected goal's `outcome_ids` link its explanation to the
checks and ratings used in that choice.

The snapshot stores up to 16 earlier histories and 128 total events
including work still on the list. It drops the oldest complete history
when space runs out. A caller with a lower input budget can use
`Helpers::Pursuit.bounded_history(history:, limit:)` to read whole attempts
in order, including delayed ratings. Older snapshots load without this
history. Feedback already discarded by an earlier version cannot be recovered.

A pending or suspended removal withholds the affected history. An explicit
rating can survive a refresh of the same explicit Memory need when its ID
and source fingerprint still match. Changing or removing the need clears
the associated history and its references in later explanations. The owner
can also forget a retained rating using the original goal ID.

### Shaping work for one person

Explicit preference facts are eligible within the same scope when the need and preference share a topic or cue. A reviewed format preference can also apply when its sole source is the same explicit observation as a single need or opportunity. This avoids guessing which of several needs the format was meant for. The host can supply `constraints:` with active, normalized direct settings for this context. Each row carries a scoped SHA-256 `id`, `domain`, `value`, explicit `source` and optional `scope`. The planner, writer and reviewer receive at most six untrusted topic/value pairs. Identifiers remain local. A preference alone cannot create work.

An explicitly supported preference may carry a reviewed `approach` of `checklist`, `draft`, `comparison` or `diagnostic_questions`. A single unambiguous label breaks a tie. Ambiguous or absent labels leave the usual order intact, and the underlying preference still informs private work. Mentioning a format in prose or choosing a broad `structured` format does not establish that the person wants that specific approach.

The local selector receives `preferred_approach` on each matching entry in `needs`, even when the reviewed choice is already first in `options`. An unrelated, conflicting or withdrawn preference leaves the key absent. This label lets the selector preserve a person's choice when considering other available methods. It carries no preference text, changes no confidence score and adds no feedback to history.

Changing a relevant preference invalidates pending drafts and stale ready artifacts. Executive can then select a fresh pursuit for the outstanding need. Removing a cited preference also removes derived text from previously graded work while retaining the actual human assessment. Forgetting the need removes both product and assessment.

The `why` field summarizes the evidence and selection basis. The owner-facing view should expose `constraint_count` and keep `constraint_ids` private to the host. A verified artifact reports `review_basis: 'model_and_text_checks'`. Unicode word and character matches supplement the model verdict and exact quote check. They may reject valid paraphrases or miss a semantic mismatch. They cannot establish factual correctness, permission or user benefit.

## Executive settings

Use the keys below under `extensions.agentic.executive`. The [default settings](lib/legion/extensions/agentic/executive/settings.rb) list each numeric value. Override only the fields you want to change. A running client uses new settings on the next relevant operation. Initial activation, priority and flexibility apply when creating new objects.

| Section | Settings and behavior |
|---|---|
| `goal_management` | `max_goals` and `max_depth` bound admission to the ordinary goal tree. `default_priority`, `priority_boost`, `priority_decay` and `urgency_boost` control scoring. Zero boost disables urgency increases. `highest_priority_limit` sets the default query size. |
| `goal_management` | `priority_thresholds`, `progress_thresholds` and `conflict_thresholds` set the lower bounds of report labels. The high-priority count uses `priority_thresholds.high`. A progress label cannot complete a task. |
| `volition` | `max_intentions` limits new intentions. At capacity, only completed entries can yield a slot. `intention_floor`, `intention_decay`, `max_intention_age`, `reinforcement` and `history_limit` control the existing stack. |
| `volition` | `drive_weights` rank the five drives, and `drive_threshold` gates intention creation. `signal_weights` blend each signal with its complement. `count_scales` must be positive. `gut_strength`, `absorption`, `insight_threshold` and `priority_order` tune urgency and outreach. |
| `working_memory` | `capacity` and `chunk_bonus` set the buffer size. Use `priority_levels`, `decay_rate`, `rehearsal_boost`, `max_age_ticks`, `interference_threshold`, `consolidation_threshold` and `load_levels` to tune retention and reporting. Zero capacity stops new writes. |
| `flexibility` | `max_task_sets`, `max_rules_per_set` and `max_switch_history` limit retained state. `switch_cost_base`, `switch_cost_decay`, `adaptation_alpha`, `flexibility_floor`, `default_flexibility` and `thresholds` control switching. `default_activation`, `activation_step`, `active_threshold` and `perseveration_threshold` govern task sets. |

The private agenda and pursuit settings above operate within the version 1 snapshot format. The ordinary goal tree limit does not change the snapshot size. Retry instructions and the per-stage failure and revision rules stay fixed so saved receipts remain verifiable.

When a gut evaluation includes `reliable`, only an explicit `true` contributes
its signal and arousal to urgency. Independently measured emotional arousal
still applies. Older evaluations without that flag keep their existing weight.

## Local task feedback

Cognition goals ask Mind Growth for priorities using its installed inventory.
Safety reviews require measured outcomes from Mind Growth 0.3.7 or later.
Perception goals pass `dispatch_leaf_goals(prior_results: phase_results)`
to Curiosity. A missing plugin or absent evidence leaves the goal active.

The ordinary goal client can dispatch active leaf goals. MindGrowth runners receive a separate task identity when the host can create one. Executive applies the returned outcome even when the completion event arrives before task assignment. A queued task stays active until its own completion or failure. Local clients such as Volition return their business result directly.

The optional shared goal cache uses `extensions.agentic.executive.goal_cache_ttl`, a positive lifetime in seconds that defaults to 86,400. Private initiative snapshots remain with their caller.

## Actors

- `Executive::ExecutiveFunction::Actor::Recovery` reads executive function statistics every 30 seconds by default. Set `extensions.agentic.executive.executive_function.recovery_seconds` to a positive integer before the host starts the timer. The actor constructor reports an invalid value once at boot and remains inactive for the process lifetime, so validate this setting before starting the host.
- `Executive::Flexibility::Actor::Tick` updates cognitive flexibility every 10 seconds by default. Set `extensions.agentic.executive.flexibility.tick_seconds` to a positive integer before the host starts the timer.

## Installation

```ruby
gem 'lex-agentic-executive'
```

## Development

```bash
bundle install
mkdir -p tmp
bundle exec rspec --format json --out tmp/rspec_results.json --format progress --out tmp/rspec_progress.txt
bundle exec rubocop      # 0 offenses
```

## License

MIT
