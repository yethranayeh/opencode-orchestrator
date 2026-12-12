# OpenCode orchestrator

OpenCode agents that run a task end to end on cheap models, with a strong model, or you, making the decisions.

- **orchestrator** plans the task, writes briefs for its subagents and checks their results. It cannot edit files.
- **worker** makes one scoped change and runs its check.
- **legwork** searches, lists and runs commands, and reports the output. It runs on the cheapest seat, reasoning off.
- **lead** (optional) sits above the orchestrator. It answers the orchestrator's questions and brings you only what is yours to decide.

## Two ways to use it

**You lead.** Install orchestrator, worker and legwork, and talk to the orchestrator as your main chat. It plans, hands the work to worker and legwork, checks the result, and asks you when a decision is open.

**The lead leads.** Install all four and talk to the lead. It hands the task to the orchestrator, answers its questions when the answer follows from the task and the project's conventions, and writes each decision down so you can overturn it. Give the lead your strongest model: it spends its tokens on judgment, while reading, planning and editing happen on cheaper models below it.

A strong model in a general coding agent tends to do the work itself. In one trial, a strong model in OpenCode's Build agent called the orchestrator for a small task, then read the files, wrote a long brief and reran every check as well: $0.13 of the task's $0.15 went to the strong model, $0.017 to the orchestrator that did the work. The lead's prompt keeps the strong model on handing off and judging.

## Install

Requires OpenCode V2. A V1 binary loads these agents but silently ignores their permissions, so the orchestrator could edit files ([docs/install-notes.md](docs/install-notes.md)).

```sh
scripts/install.sh                      # shows what it would do, writes nothing
scripts/install.sh --yes                # orchestrator, worker and legwork
scripts/install.sh --with-lead --yes    # all four
```

The script never overwrites an agent you have changed (`--force` does, after a backup, keeping your `model:` line), never edits `opencode.json`, and never picks models. It ends by running `scripts/check-agents.sh --installed`, which checks the agents as your setup resolves them: their modes, the permission rules that link them, and the model each one runs on.

Then, in `~/.config/opencode/opencode.json`:

- With the lead, let subagents start subagents: `{ "experimental": { "subagent_depth": 2 } }`. Without it the lead cannot reach the orchestrator's subagents.
- For unattended runs, allow edits for the worker and your tracker's command in bash (`"zinn *": "allow"`). `opencode run` rejects permission asks instead of prompting.

## Choose models

Each agent file has a commented `model:` line; an agent without one uses your default model. Pick by what each seat needs, and set its reasoning with a variant (`provider/model#variant`) rather than with words in the prompt:

| Seat | Model | Reasoning |
|---|---|---|
| lead | your strongest | default |
| orchestrator | cheap, good at tool use and splitting work | on |
| worker | cheap coding model | low |
| legwork | the cheapest that follows instructions | off |

[docs/seats.md](docs/seats.md) has an assignment that worked, prices, and notes on running Qwen4-35B-A3B as a seat. [docs/install-notes.md](docs/install-notes.md) covers how models are resolved: `-m`, inheritance, variants, and what does not override a subagent's own `model:`.

## Use

Switch to the orchestrator or the lead and give it a task key. From a script:

```sh
opencode run --agent orchestrator --title "<task key>" "<task key>"
```

Always pass `--title` in scripted runs: without it, OpenCode also sends a title request, and that request can run unbounded on some providers.

None of the agents stage or commit. You review the diff and commit yourself.

## How the work is checked

- A brief holds one job, its goal and why, and one check: the cheapest that fails if the job is wrong.
- The worker runs that check once. The orchestrator compares the diff with the report and runs the task's checks once, at the end. The lead reads the artifacts and re-runs a check only when a report does not add up.
- Reports are at most ten lines, with anything longer in a file, because a turn that hits its output cap is lost whole.
- Open questions go into task comments starting with `Escalation:`, answers into `Decided by lead:`, and the result into `Report:`.

[docs/field-notes.md](docs/field-notes.md) has the failure behind each of these rules, with what was measured.

## Built for Zinn

The agents track their work in [Zinn](https://zinn.sh), a task tracker for people and agents. The orchestrator reads the task with `zinn task view`, claims and moves it, and writes its questions and its final report as task comments. The lead answers in task comments too, so you can read every decision later.

This is only text in the agent files. For another tracker, such as GitHub issues, edit the lines in `orchestrator.md` and `lead.md` that mention the task, its comments and the tracker. Without a tracker, tell them to write questions and reports in the chat.

## Measure a prompt change

`evals/` runs prompt variants through the same small probes and records pass or fail next to what it cost: assistant characters, tool calls, reasoning tokens and truncation. `evals/worker-test.sh` checks that your installed worker can take a one-line brief without wandering. [evals/README.md](evals/README.md) says how to run them. Five runs per cell detect gross differences only; this is not a benchmark.

`scripts/session-cost.py` reads OpenCode's session store (read-only) and prints prompt, output and reasoning tokens per turn: the cost of a fresh dispatch, and how a session's context grows.

## Docs

- [docs/field-notes.md](docs/field-notes.md): what went wrong in real runs, and the rule each failure produced
- [docs/install-notes.md](docs/install-notes.md): V2, required settings, how models are resolved, scripted runs
- [docs/seats.md](docs/seats.md): which model sits where, prices, Qwen4-35B-A3B notes
- [docs/subagent-wakes.md](docs/subagent-wakes.md): why every idle subagent wakes its parent, and the options
