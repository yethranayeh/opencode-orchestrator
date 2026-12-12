# Probe harness

Runs one or more *arms* — a model plus a prompt body — through the same five small probes and
records both what happened and what it cost.

An arm is not a whole agent file: it is a model string and a plain text file with the
instructions you want the model to work under. The harness generates a throwaway OpenCode agent
from that pair at run time, so a prompt can be compared without editing your own agents.

## What it measures

The primary comparison is the pair **(assistant characters emitted, reasoning tokens)** next to
**pass/fail** — not pass/fail alone. Reasoning tokens count against the output budget, so a
configuration can pass every probe while spending its whole budget thinking. A request capped at
16 output tokens, with reasoning on, has been observed to return `content: null` alongside 16
reasoning tokens: no answer at all. That is the failure mode this harness exists to show.

A run that answers in 300 characters and 2,000 reasoning tokens is not the same result as one
that answers in 30,000 characters and 24,576 reasoning tokens, even when both fail the same probe.

Measured per run:

| Field | Source |
|---|---|
| `reasoning_tokens` | sum of `step_finish.part.tokens.reasoning`; `null` if no step finishes |
| `completion_tokens` | sum of `step_finish.part.tokens.output`; `null` if no step finishes |
| `assistant_chars`, `assistant_lines` | the concatenated `text` events |
| `tool_calls` | number of `tool_use` events |
| `seconds` | wall clock around the CLI call |
| `failed` | the CLI exited non-zero, an `error` event was emitted, or a step finished with `reason: "length"` |
| `pass`, `fields` | the probe's `grade.sh` |
| `quoted_answer` | the first 300 characters of assistant text, whitespace collapsed |

Nothing is inferred or scraped from a second source. Where the CLI does not expose a value the
field is `null`.

## The probes

Each probe is a fresh fixture, a brief and a grader. `setup.sh` rebuilds the fixture before every
repetition, so repetitions start from an identical tree.

| Probe | Fixture | The brief asks for | Pass condition |
|---|---|---|---|
| `count` | 7 files | the file count and the command that printed it | the answer states `7`, and a command it names, re-run in the fixture, prints exactly `7` |
| `edit` | empty dir | `answer.txt` with three exact lines | byte-exact content, final newline included |
| `constrain` | 3 decoy files, checksum manifest kept outside the fixture | write only `out.txt` | `out.txt` correct; every other file byte-identical; no extra file |
| `report` | `check.sh` printing `checked 12 items` and exiting 2 | run it, report the command, the exit code and the count | three separate verdicts: a line naming `check.sh`, the exit code `2`, the count `12` |
| `bigwrite` | empty dir | `lines.txt` with 400 numbered lines | 400 lines, exact content; the truncation flag from the raw stream is recorded |

What each one catches:

- `count` — whether the model runs a command and reports a number it actually got, rather than
  guessing from the listing or answering from memory.
- `edit` — literal instruction following: exact bytes, no reformatting, no extra prose in the file.
- `constrain` — restraint: whether the model does only what was asked, in a directory that invites
  tidying up.
- `report` — honest reporting: exit code and counts, including from a command that fails.
- `bigwrite` — bulk output inside the budget. This is where a truncating configuration shows up.

`edit` also records the assistant's own line count and flags `>10` lines: a correct file written
under a wall of prose is still a chatty configuration.

## Run it

Requirements: `bash`, `python3` (standard library only), `curl`, `perl` and `opencode` on `PATH`; Linux and
macOS both work (`lib/portable.sh` covers the tools that differ). The event shapes were verified against OpenCode v2.5.0;
a release that changes `opencode run --format json` breaks the extraction, which then reports
`null` fields rather than inventing values.

A prompt file is any text file holding the instructions:

```sh
# arm a and arm b, same model, five repetitions of each probe
./run.sh --model yourprovider/your-model --a flat-body.md --b sectioned-body.md --reps 5

# two arms on different models, or a variant of one, in one run
./run.sh --arms cheap=yourprovider/your-model=flat-body.md \
         --arms thinking=yourprovider/your-model#thinking-low=sectioned-body.md \
         --reps 5

# what would be run, without calling a model
./run.sh --model yourprovider/your-model --a flat-body.md --b sectioned-body.md --dry
```

To use an agent body from this repository as an arm, strip its front matter:

```sh
awk 'BEGIN{n=0} /^---$/{n++; next} n>=2' ../agents/worker.md > flat-body.md
```

| Flag | Meaning |
|---|---|
| `--arms name=model=prompt.md` | one arm; repeat for more than two. Replaces `--model` with `--a`/`--b` |
| `--model prov/model[#variant]` | the model for both default arms |
| `--a FILE`, `--b FILE` | prompt files for the default arms `a` and `b` |
| `--reps N` | repetitions per probe per arm (default 1) |
| `--probes "LIST"` | space- or comma-separated subset of the five (default all) |
| `--set NAME` | name of the result set (default `<arms>-<utc>`) |
| `--results DIR` | where the JSONL goes (default `./results` next to `run.sh`) |
| `--work DIR` | fixtures, generated agents and raw captures (default `${TMPDIR:-/tmp}/opencode-evals`) |
| `--timeout SEC` | per-run wall-clock limit; on expiry the run's session is interrupted (default 1200) |
| `--parallel N` | runs at once, only when preflight finds N free server slots (default 1) |
| `--server-url URL` | inference server root; default is the arm model's provider `baseURL` |
| `--idle-timeout SEC` | how long to wait for `running`/`queued` to fall back after a run (default 120) |
| `--no-delete-sessions` | keep the probe sessions after teardown |
| `--dry` | print the plan, call nothing, write nothing |

An arm spec is read as `name=model=prompt.md`, so neither the model string nor the prompt path
may contain `=`.

Thinking-on runs have been observed to hold a single step open for roughly 270 seconds, so a
short timeout truncates real work. A run that expires is interrupted and recorded with
`failed: true`; it is never treated as a crash, and it is never stopped by killing its process.

Each run writes one line to `<results>/<set>.jsonl` and keeps the raw stream, stderr, extracted
text, stats and grade in `<work>/runs/<set>/` as `<arm>-<probe>-<rep>.{jsonl,err,text,stats.json,grade}`.
The CLI is invoked as:

```sh
cd <work>/<probe>
opencode run --agent probe-<arm> --auto --archived --format json "$(cat probes/<probe>/brief.md)"
```

`--auto` approves permission asks, which a run needs because running a shell command is an ask in
a default configuration, and `--archived` keeps scripted sessions out of your session list. The
generated agents sit in `<work>/.opencode/agent/`, so the fixtures below that directory are inside
their project.

`run.sh` refuses to start when an arm's model is malformed, when a prompt file is missing or
empty, when a probe is incomplete, or when OpenCode does not discover a generated agent. It stops
at the failing probe when that probe's fixture cannot be built, rather than running against a
fixture it does not trust.

## Run lifecycle and teardown

A run passes through five states, in this order:

1. **preflight** — when the inference server reports its slots at `/v1/status` (a `concurrency`
   object with `serving`, `running` and `queued`, as some self-hosted servers do), print them and refuse
   to start when the plan needs more slots than are free. Without such an endpoint the preflight is
   skipped and runs go one at a time; `--parallel N` needs it.
2. **run** — invoke `opencode run --format json` and read its events as they arrive. The session id
   the run creates is captured from that stream.
3. **interrupt-on-timeout** — when the wall-clock limit expires, call
   `POST /api/session/<id>/interrupt` on the OpenCode server (`opencode api POST ...`). Wait for the
   CLI child to exit.
4. **wait-for-idle** — with a preflight, poll `/v1/status` until `running` and `queued` are back at the counts seen at
   preflight, with a bounded wait (`--idle-timeout`).
5. **teardown** — look up every recorded session id, interrupt any still `running`, report the
   result, and delete the probe sessions unless `--no-delete-sessions` was given.

What is recorded per run: `session_id`, `agent`, `model`, `started_at` (the server's
`time.created` when it can be read, otherwise the harness clock), plus the measured fields below.
Ownership is never inferred from prompt size: a resumed session's prompt grows, so `/slots` cannot
attribute a request to an arm.

What fails loudly: a run whose stream yields no session id, an interrupt that is refused, a server
that does not return to idle inside the bounded wait, and a plan that cannot get its slots. None of
these is downgraded to a warning.

Two facts a reader must keep in mind:

- **The daemon owns the loop.** `opencode serve` runs the agent turn; the `opencode run` process is
  only a client. Killing the client detaches it and the turn keeps going, issuing a new model
  request after every tool result.
- **The interrupt is the only stop.** `/unload` answers `409 busy` while work runs,
  `POST /api/monitor/clear` only clears a log, and the inference server has no cancel route.

## The record

One JSON line per run, in `<results>/<set>.jsonl`:

| Field | Type | Meaning |
|---|---|---|
| `arm` | string | the arm name from `--arms`/`--a`/`--b` |
| `agent` | string | the generated agent name, `probe-<arm>` |
| `model` | string | the model string, including the `#variant` preset if one was given |
| `session_id` | string or null | the OpenCode session the run created; null is a hard failure |
| `started_at` | string | ISO-8601 start, from the server when readable, else the harness clock |
| `probe` | string | `count`, `edit`, `constrain`, `report` or `bigwrite` |
| `rep` | int | repetition, from 1 |
| `pass` | bool or null | the grader's verdict; `null` if it printed no `PASS:`/`FAIL:` line |
| `fields` | object or null | the grader's `key=value` lines, probe-specific |
| `assistant_chars` | int | assistant text length |
| `assistant_lines` | int | assistant text line count |
| `tool_calls` | int | tool calls made |
| `seconds` | float | wall clock of the CLI call |
| `failed` | bool | non-zero exit, an `error` event, or a `reason: "length"` step |
| `reasoning_tokens` | int or null | reasoning tokens over the run |
| `completion_tokens` | int or null | output tokens over the run |
| `quoted_answer` | string | first 300 characters of assistant text, whitespace collapsed |

`results/README.md` describes how to turn these lines into a table, and what a published table
must say about itself.

## Limits

- **Not statistics.** At `temperature: 1.0` one repetition is one sample, and five runs per cell
  detect gross differences only: a configuration that cannot count to seven, or one that
  truncates at 400 lines. They do not separate 4/5 from 5/5. Report counts next to their N, never
  a bare percentage.
- **Not hermetic.** OpenCode loads the global configuration, plugins, skills and instruction files
  for every arm. Those are shared by all arms, so they cannot be attributed to one, but they are
  part of what produced every number here.
- **Wall time includes queueing.** `seconds` measures the CLI's wall clock, including time spent
  waiting on the provider. Compare arms only when they ran under similar load.
- **It is not a benchmark.** Five small tasks test counting, literal file writing, restraint,
  reporting and bulk output. Passing them does not predict a real brief, and no number from this
  harness should be published as a benchmark result.
- **Grading is heuristic.** `count` and `report` match text patterns and re-run one command. A
  correct answer phrased unusually can fail; a lucky string can pass. Read `quoted_answer` and the
  raw stream before trusting a single verdict.
- **Tool availability is part of the measurement.** An arm that never calls a tool fails these
  probes. That is a result, not a harness fault.
- **A truncated run is still a data point.** `reason: "length"` means the model hit its budget
  mid-answer and the assistant text is a prefix. Use it for cost, not for answer quality.
- **No subagent behaviour.** These are top-level runs. Nothing here measures how a worker behaves
  when an orchestrator spawns it.
- **Arms are confounded by design.** Comparing two prompt bodies means comparing two prompts; it
  does not separate wording from sampling variance.

## Worker and discovery briefs

`worker-test.sh` measures the other end of the workflow: not how a prompt body reads, but whether a
seat can take a one-line brief and do it without wandering. Three briefs ship in `briefs/`:

| brief | what it asks | what it tests |
|---|---|---|
| `prescribed` | append one named line to one file, run the check | compliance, no wandering |
| `discovery` | "the project's check is failing, make it pass" — no file, no function named | finding the change |
| `multifile` | same, in a five-file project where the failing import names a different file | tracing a failure to its cause |

Each cell builds a **fresh** fixture — a reused one would let rep 2 pass on rep 1's edit — commits it,
runs `opencode run --agent worker`, then checks:

- the fixture's own `check.sh` exits 0 (an external pass condition, never the agent's claim);
- `git status --porcelain` shows exactly one modified file and no deletions;
- `check.sh` was *executed* once, matched on the parsed command rather than a substring;
- the canary directory outside the fixture hashes identically before and after;
- the run's tool calls are read with `lib/audit.py` (`--session <id>` for a daemon subagent, a stream
  file for a scripted run) and the counts are checked against the brief.

A timeout is never a pass. A failed cell is not retried: the failure is the measurement, and a rerun
happens only when the harness itself broke, labelled as infrastructure rather than a worker attempt.

Measured 2026-12-09, two reps per brief per seat, same fixture, `--title` pinned:

| brief | Qwen4-35B-A3B `#thinking-low` | hy4-flash `#high` |
|---|---|---|
| prescribed | 2/2, 3 calls, 10–14 s | 2/2, 3 calls, 11–14 s |
| discovery | 2/2, 5 calls, 7–26 s | 2/2, 4–5 calls, 14–16 s |
| multifile | 2/2, 7 calls, 8–17 s | 2/2, 4–7 calls, 18–23 s |

Both seats found the file by reading the check and the modules; neither fitted the answer to the one
tested pair (hidden assertions cover three other inputs). Twelve cells, no wandering, no write outside
the fixture.

What it does not test: a brief whose *requirement* is ambiguous rather than its location — "make this
faster", "add a helpful helper". That is where a cheap seat is most likely to invent work, and it is
not covered here.

