# lex-agentic-executive

`Legion::Extensions::Agentic::Executive` coordinates planning, goals, working
memory, intentions and task switching. See the [module list](README.md#sub-modules)
and [registered defaults](lib/legion/extensions/agentic/executive/settings.rb).

## Goals and selection

- Keep ordinary goal management separate from [private initiatives](README.md#pursuing-a-private-initiative).
  The host owns the relationship and project scope, knowledge, selector, budget
  and persisted context for `Legion::Extensions::Agentic::Executive::GoalManagement::Initiative`.
- Offer the selector supported, unheld needs. Validate a selection against the
  same owner, evidence and allowed approach before adopting it. Preferences
  can constrain a supported need, but cannot create one.
- Reserve an attempt before dispatch. Check the lease, generation, epoch,
  selected step and request again before applying its result. Keep private
  content out of task arguments.
- Preserve terminal goals and reclaim completed intentions when capacity
  falls. Volition forms intentions during action selection.

## Actors

`Legion::Extensions::Agentic::Executive::Flexibility::Actor::Tick` calls
`update_cognitive_flexibility` every 10 seconds by default. The host discovers
the singular `Actor` namespace. Set `extensions.agentic.executive.flexibility.tick_seconds`
to a positive integer before starting the timer.

`Legion::Extensions::Agentic::Executive::ExecutiveFunction::Actor::Recovery`
collects executive function statistics every 30 seconds.

## Configuration

Use the native settings helper under `extensions.agentic.executive`.
[Goal settings](README.md#goal-settings) cover evidence, selection and work
limits. [Executive settings](README.md#executive-settings) cover the shared
goal cache, intention stack, memory buffer and task switching.
