# Subagent wakes: why the lead runs a turn for every idle orchestrator

Read from OpenCode 2.5.1 (the shipped code, the plugin package and the docs) on 2026-12-10.
**Verified** was read in code or docs; **Unverified** is inference.

## The mechanism

**Verified.** The `subagent` tool creates a child session and returns at once. Each time the child
finishes running, its last reply is admitted to the parent as one synthetic message,
`<background-result kind="subagent" sessionID="…" state="…" description="…">`, and the parent is
woken. A child that is idle while its own subagents still run reports `state="running"`. A child that
ends its turn with no text still sends the note, with the body "Subagent completed without a text
response."

So the lead runs one turn per idle cycle of the orchestrator, not one per task, and every
grandchild that finishes wakes the orchestrator, whose next idle cycle wakes the lead. There is no
progress-versus-final distinction in delivery, only in the text.

## What can and cannot change it

| Lever | Status in 2.5.1 |
|---|---|
| A field on the `subagent` tool to stay quiet | none: the input is `agent`, `description`, `prompt`, `model?`, `sessionID?` |
| A config key | none besides `experimental.subagent_depth` |
| A plugin hook before admission | none; `prompt` does not run for synthetic messages, `experimental.idle` cannot veto |
| The `context` hook | can drop or rewrite the note in the lead's next request; the turn still happens |
| The TUI | no slot for messages, so a plugin cannot hide a turn |

Core already admits messages without waking (`session.synthetic({ resume: false })`) and skips the
wake for some Code Mode children, so a quiet option would be small. **Unverified:** that rewriting
`e.messages` in the `context` hook applies to the very request the wake triggered.

## Options, by effect for the effort

1. **Ask upstream** for `notify: "always" | "final" | "never"` on the `subagent` tool (or a config
   default), mapped to `resume: false` and to skipping the wake for `state="running"`. Fixes it for
   everyone; breaks nothing if the default stays `"always"`.
2. **Start the orchestrator as a root session** (a background `opencode run --agent orchestrator`)
   instead of a subagent. One wake per task, but the lead can no longer answer into the orchestrator's
   session: escalations move to task comments only.
3. **A plugin on the `context` hook** that drops `state="running"` notes from the lead's requests.
   Stops the context growth, keeps the turn, and risks a transcript that ends on an assistant message.
4. **Make the wake cheap in the prompts** (shipped): the orchestrator ends a waiting turn with one
   line at most; the lead answers a `state="running"` note with one short line and no tool calls.
   Saves output tokens only; each wake still reads the lead's whole context.

Other harnesses make "no reply needed" a first-class value (a flag that keeps the sender asleep, or
a sentinel reply the client discards). OpenCode has that idea for notifications (`attention.sounds`,
`event.skip`) but not for turns.
