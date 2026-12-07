# OpenCode orchestrator

OpenCode agents that run a task end to end on cheap models, with a strong model, or you, making the decisions.

- **orchestrator** plans the task, writes briefs for its subagents and checks their results. It cannot edit files.
- **worker** makes one scoped change and runs its check.
- **legwork** searches, lists and runs commands, and reports the output.
- **lead** (optional) sits above the orchestrator. It answers the orchestrator's questions and brings you only what is yours to decide.

## Two ways to use it

**You lead.** Install orchestrator, worker and legwork, and talk to the orchestrator as your main chat. It plans, hands the work to worker and legwork, checks the result, and asks you when a decision is open.

**The lead leads.** Install all four, and talk to the lead instead. It hands the task to the orchestrator, answers its questions when the answer follows from the task and the project's conventions, and writes each decision down so you can overturn it. You hear from it when the work is done or when something needs you. Give the lead your strongest model: it spends its tokens on judgment, such as reviewing the diff, while the reading, planning and editing happen on cheaper models below it.

## Why a lead agent

A strong model can hand a task to the orchestrator from any agent, but it doesn't always let go. In one trial, GLM 5.3 ran in OpenCode's default Build agent and called the orchestrator for a small task. Build's instructions make it a coder, so GLM also read the files, claimed the task, wrote a long brief, fixed a blank line and reran every check itself. The task cost $0.15: $0.13 for GLM and $0.017 for the orchestrator, which did the actual work. The lead agent's instructions keep the strong model on its job: hand off, judge the result, and ask you only what is yours to decide.

This is one trial, not a benchmark. The lead's own savings have not been measured yet.

## Built for Zinn

The agents track their work in [Zinn](https://zinn.sh), a task tracker for people and agents. The orchestrator reads the task with `zinn task view`, claims and moves it, and writes its questions and its final report as task comments. The lead answers in task comments too, so you can read every decision later.

This is only text in the agent files. To use another tracker, such as GitHub issues, edit the lines in `orchestrator.md` and `lead.md` that mention the task, its comments and the tracker. Without a tracker, tell them to write questions and reports in the chat instead.

## Install

Copy the agents into your OpenCode agents folder. To lead yourself:

```sh
mkdir -p ~/.config/opencode/agents
cp agents/orchestrator.md agents/worker.md agents/legwork.md ~/.config/opencode/agents/
```

To have the lead lead, copy `agents/lead.md` too.

Then let subagents start subagents of their own, in `~/.config/opencode/opencode.json`. The lead needs this for the orchestrator's subagents, and it does no harm without the lead:

```json
{ "experimental": { "subagent_depth": 2 } }
```

This setting is experimental in OpenCode, so a later release may rename or remove it.

## Choose models

Each file has a commented `model` line. Uncomment it and pick a model from your own providers. An agent without one uses your default model. Fast, cheap models suit orchestrator, worker and legwork. Your strongest model suits the lead.

## Use

Switch to the orchestrator or the lead in OpenCode and give it a task key, or start it from a script with `opencode run --agent orchestrator "<task key>"`.

None of the agents stage or commit. You review the diff and commit yourself.
