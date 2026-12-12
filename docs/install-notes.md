# Install notes

Collected 2026-12-08 to 2026-12-11 while installing these agents on a Linux server (OpenCode
2.4.6), a Windows desktop (2.4.5) and a Mac (2.5.1). `scripts/install.sh` and
`scripts/check-agents.sh --installed` exist because of the first section.

## A V1 binary drops every permission without a word

The agent files use the V2 frontmatter (`permissions:` as a list of action, resource and effect).
A V1-line binary (1.19.0 was found left over in `~/.opencode/bin` on one machine) accepts the files,
lists the agents with the right modes, and ignores the whole `permissions` block: the orchestrator
can edit and the worker can start subagents. No warning, exit code 0.

This repository is V2-only. `check-agents.sh` refuses a V1 binary, and in `--installed` mode checks
the rules your setup actually resolves, so it catches this as well as a global rule that overrides an
agent's own. Check which `opencode` is first on `PATH` on every machine.

V2 still reads the older `permission:` map form and resolves it to the same rules, but marks it
deprecated, so the files here keep the list form.

## Settings the agents need

- **`experimental.subagent_depth: 2`** in `opencode.json` when you use the lead. The default is 1,
  and the lead's orchestrator then fails with `Subagent depth limit reached (1)`.
- **Edits for the worker in unattended runs.** With a global `"*": "ask"`, the worker asks before
  every edit, and `opencode run` rejects asks instead of prompting. Allow edits for the worker, or run
  with `--auto`.
- **Your tracker's command in the bash rules** (for Zinn, `"zinn *": "allow"`), or every claim and
  comment waits on a prompt.
- **A denied rule rejects the whole command line.** A deny such as `"rm *": "deny"` aborts an
  unrelated chained command that contains it. An agent that "does nothing" may be hitting this.

## Choosing models

The `model:` line in an agent file is a default, not a lock. What reaches what:

| Wish | How | Verified |
|---|---|---|
| Every agent on its configured model | `model:` in each file | yes |
| Another model for the top-level agent, one run | `opencode run --agent <id> -m provider/model` | yes |
| A reasoning level per seat | a variant: `provider/model#variant` in the file or in `-m` | yes |
| A subagent follows the parent's model | leave its `model:` unset; it inherits the session's model, at any depth | yes, two depths |
| Override a subagent that has its own `model:` from above | not through config or `-m`: its own line wins | yes |
| Pass a model per dispatch | the subagent tool's optional `model` input | reported on 2.5.1 (tool schema, and a live setup that picks a model per dispatch); absent on 2.4.6 |
| Per-project model for a file-defined agent | project `opencode.json` → `agents.<id>.model` | no: frontmatter wins over project config for file agents; it works for built-in agents |

The orchestrator prompt passes a model on a dispatch only when the project's instructions say how to
choose one, for example a script that picks a free seat. Without such instructions each agent's own
configuration decides, which keeps billing predictable.

For a second choice per seat without editing files, copy the agent under another name
(`orchestrator-flash.md`, same prompt, another `model:`) and allow it in the parent's permissions.

## Reasoning effort is a variant

Set each seat's reasoning in the provider config as variants, and point the agent at one. For an
OpenAI-compatible self-hosted server, sampling and `reasoning_effort` go in the variant, and fields
the server reads at the top level of the request go under `body`:

```json
"variants": {
  "thinking-low": { "maxTokens": 32768, "temperature": 1.0, "topP": 0.95, "topK": 20,
                    "body": { "reasoning_effort": "low" } },
  "plain":        { "maxTokens": 16384, "temperature": 0.7, "topP": 0.8, "topK": 20,
                    "presence_penalty": 1.5, "body": { "reasoning_effort": "off" } }
}
```

Check that a field arrives: one setup nested `reasoning_effort` where the server never read it (see
`field-notes.md`, section 10). Hosted providers usually expose effort as named variants already
(`#none`, `#low`, `#high`).

## Scripted runs

Pass `--title` to every `opencode run`. Without it the run also sends a title request, which on
one setup carried no output limit (`field-notes.md`, section 10). Add `--archived` to keep scripted
sessions out of your session list.

An `opencode run` process is only a client: the turn runs in the OpenCode service. Killing the
client does not stop the turn; `opencode api POST /api/session/<id>/interrupt` does. The scripts in
`evals/` stop runs that way.
