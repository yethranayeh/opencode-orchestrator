# Field notes: why the prompts say what they say

These notes come from running the four agents on real work between 2026-12-08 and 2026-12-11:
orchestrator, worker and legwork on small models (Qwen4-35B-A3B on a self-hosted server, later
`hy4-flash` and `deepseek-v4.1-flash` through OpenCode Go), the lead on a strong hosted model.
Each section names the failure, what was measured, and the prompt rule it produced. **Measured**
means observed in a run; **Unverified** is inference and should be read as a question.

N is small throughout: one long task, a few dozen probe runs. Treat the numbers as magnitudes.

## 1. The same check ran at three levels

**What happened.** One task migrated ~1,900 lines of hand-written CSS to utility classes across
four surfaces. The task listed a build, a dead-selector tool (~5 min), 30 browser cases, a
computed-style digest (~2.5 min per capture, four captures per comparison) and 48 screenshots. The
worker ran its check, the orchestrator re-ran the task's verification ("do not trust a report"),
and the lead ran it again. **Measured:** the first surface took five escalations and most of a
working day. All five were the instruments disagreeing with themselves, not a migration error:
re-shooting the same build gave 33 of 48 screenshot pairs a non-zero diff, and five theme variables
that appear only when referenced changed all 10,911 computed-style pairs with no visible change.

**The rule.** Each level verifies a different thing: the worker its brief, the orchestrator the
task, the lead the user's ask. The worker runs the brief's one check. The orchestrator reads the
diff against the report and runs the task's checks once, at the end. The lead reads artifacts
and re-runs a check only when the report contradicts itself or the diff. A second run of a
deterministic check finds nothing new, and a second run of a noisy one adds noise.

The rule to keep re-running checks, as an exception, comes from the same run: the worker reported
a case count it had made up, and it was caught only because someone re-ran the command. So a
re-run stays allowed when it is cheap (under a minute) and the report does not add up.

## 2. Briefs carried every check the task listed

**What happened.** "At most one check to run" sat in the orchestrator's prompt, but briefs
carried five to eight checks. The strongest model in the system wrote them, from the task's list.

**The rule.** The one-check rule is written on both desks: the orchestrator picks "the cheapest
check that fails if the job is wrong", and the lead's dispatch names the task and the phase, not a
check list. Check cost is part of the brief, with tiers: under a minute runs freely, one to five
minutes at most once per brief, over five minutes (or over 10 MB of output) once per task at the
end. A check with no known cost counts as slow.

## 3. A check that fails on unchanged code

**What happened.** Instrument tolerance (a 0.049 px endpoint, a 1e-4 transform scale) was escalated
once per surface, four times, because nothing told the agents a check could be broken before the
change.

**The rule.** The orchestrator runs the task's cheap checks once on the unchanged tree before the
first brief; a check that already fails is escalated as a fault in the check. A question of the
same kind as one already answered on the task is decided by that answer, not escalated again.

## 4. "With counts" invites a made-up count

**What happened.** Asked for "the check results with counts", the worker counted 30 browser cases
four ways in four commands, because no command printed the number, and one of the counts was made up.

**The rule.** A count comes from the output of one command that prints it. Legwork writes `unknown`
and names the command that would answer; the worker writes `no count printed`.

## 5. A turn that hits its output cap is lost whole

**What happened.** Two worker sessions died on output truncation: the brief asked for "a short
chat reply plus a full report file", the reply grew by one narrated line per command, and the
second session died before writing anything. To the orchestrator it looked like an agent that
vanished, not one that failed. **Measured:** agent turns carried `max_completion_tokens: 32768`,
reasoning included; several turns in one batch reached that ceiling with no tool call and no answer.

**The rule.** Each prompt states the mechanism once: the turn has a cap, reasoning counts toward
it, and a capped turn is lost. Reports are at most ten lines, and anything longer goes in a file
whose path the report names. Large files are read in slices. Ten lines is a starting value from
one run, not a measured optimum. **Unverified:** whether a prompt-level bound alone prevents
truncation; a client-side output limit per seat is the backstop.

A seat's published output maximum (65,536 or 384,000 tokens) is therefore not a reason to pick it.
No legitimate turn in this workflow needs tens of thousands of tokens of output.

## 6. A subagent handed several jobs stops returning facts

**What happened.** Legwork briefs that asked three questions came back as reasoning about all
three and facts about none, worst on a seat with reasoning off.

**The rule.** One brief, one job. Legwork does the first job and lists the rest as
`not done: <job>`, with the split the orchestrator should make. The orchestrator briefs each
remainder separately.

## 7. Phases: continue the session, split only at a durable checkpoint

**Measured 2026-12-11**, from the session store (`scripts/session-cost.py`): a fresh dispatch
paid 18,971–20,460 prompt tokens before its first brief (instructions, project guides, brief).
Inside one session the prompt grew from 20,083 to 47,325 tokens over 7 turns of a read-heavy brief.

**The rule.** The OpenCode subagent tool accepts a session id, so the lead can send phase B to the
session that finished phase A: one turn instead of a cold start, and every phase is accepted before
the next starts. Split into a fresh session only when the boundary is durable (a `Report:` comment
and a commit B can be briefed from) and one of: the session has done roughly eight briefs of work,
the next phase is irreversible or touches live data, or A decides whether B happens.
**Unverified:** "eight briefs" is an estimate, and whether a long session actually degrades was
inferred from context growth, not compared.

## 8. A relaunched subagent collides with the one still running

**What happened.** A cancelled orchestrator session still held a live claim on its task. The next
dispatch reasoned its way to `zinn task claim --force`, because nothing covered a claim conflict.

**The rule.** A cancelled, interrupted or timed-out subagent is an escalation, not a retry. A live
claim held by someone else is not the orchestrator's to take, unless the lead's dispatch names the
holder as a cancelled session of the same task. The lead prefers continuing the old session over
starting a new one.

## 9. Every idle cycle wakes the parent

**Verified on OpenCode 2.5.1** (see `subagent-wakes.md`): each time a subagent goes idle, its last
message is delivered to the parent and the parent runs a full turn. An orchestrator that writes
"waiting for the worker" wakes the lead with it.

**The rule.** The orchestrator ends a waiting turn with one line at most; the lead answers a
`state="running"` note with one short line and no tool calls.

## 10. Measure the request before blaming the seat

Two afternoons were lost to settings that looked like guards and never reached the server:

- **The session title.** Every `opencode run` without `--title` also starts a title request, and
  on that setup the request carried no output limit; the server filled in the rest of the context
  window (about a million tokens). A looping title request looked exactly like an agent looping on a
  small brief. Pass `--title` in scripted runs and the request does not exist (verified: zero
  title requests with the flag, one without).
- **Reasoning effort.** The preset nested `reasoning_effort` under `chat_template_kwargs`, which
  the model's own encoder never read. Sent at the top level of the request body, `off` cut
  reasoning on a one-command probe from 76–560 tokens to 54.

When a bound does not hold, read the request the client actually sent (most self-hosted servers
log it) before deciding whose bug it is.

## 11. Prompt wording that measured badly

- **Suppression clauses.** On a Qwen3-Coder reviewer seat, removing one sentence ("If the diff looks
  clean, return an empty findings array. Do not manufacture findings.") moved it from 0/10 to 10/10
  reporting. Write the wanted output as a checkable standard; keep prohibitions for real boundaries.
- **Sectioned bodies.** A `#Objective#/#Steps#/#Output#/#Stop#` worker body passed the same 15
  probes as the flat one on Qwen4-35B-A3B and spent 2–4× the reasoning tokens (30 runs, 2026-12-09).
  The prompts here stay flat. That measurement does not transfer to other seats; re-run
  `evals/run.sh` before choosing a format for a different model.

## What the runs said to keep

The orchestrator's never-edit rule with its edit deny; "if a subagent cannot be launched, do not do
its work" (it held under its one real test); never two workers on one file; one retry, then
escalate; the worker's "if the brief is wrong, stop and say so"; the lead's "do not read the code
first"; never stage or commit; and the `Escalation:` / `Report:` / `Decided by lead:` comments,
which left every decision reconstructable.
