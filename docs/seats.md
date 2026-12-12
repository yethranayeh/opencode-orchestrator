# Seats: which model sits where

A seat is an agent plus the model and reasoning level it runs on. The prompts do not depend on a
particular model. This page records what was run and measured. Marks: **Official** (model card or
provider documentation), **Measured** (a run or a published benchmark, setting named),
**Inference** (a reading of the evidence).

## What each seat needs

| Seat | Needs | Reasoning |
|---|---|---|
| lead | judgment: reading diffs, deciding escalations | your strongest model, default effort |
| orchestrator | splitting work into briefs, reading reports critically | on (high) |
| worker | one scoped edit and one check | low |
| legwork | running commands and quoting output exactly | off |

Effort goes in the model variant (`provider/model#variant`), not in emphasis in the prompt text.
Anthropic's published harness measurements found "be extra careful" boosters added about 11% cost
for no accuracy gain; nothing here measured the same on these seats.

## One assignment that worked (2026-12-11)

| Seat | Model | Why |
|---|---|---|
| lead | strong hosted model | judgment only; reading and editing happen below it |
| orchestrator | `opencode-go/deepseek-v4.1-flash#high` | splits briefs and reads reports; replaced Qwen4-35B-A3B here on 2026-12-09 |
| worker | `opencode-go/hy4-flash#high` | cheap, follows a one-job brief |
| legwork | `opencode-go/hy4-flash#none` | no reasoning budget: run the command, report what it printed |

Before that, orchestrator, worker and legwork ran on Qwen4-35B-A3B on a self-hosted server (two
servers, six slots). They moved off it when the servers were overloaded; a picker script sent each
dispatch to a free local slot or to `hy4-flash`, which is what the orchestrator's model-picking hook
is for.

### Prices (OpenCode Go catalogue, read 2026-12-11)

| | `hy4-flash` | `deepseek-v4.1-flash` |
|---|---|---|
| Input, per million tokens | 0.07 | 0.15 |
| Output, per million tokens | 0.281 | 0.6 |
| Cached read, per million tokens | 0.003 | 0.003 |
| Max output per response | 65,536 | 384,000 |
| Effort levels | `none`, `high` | `low`, `high`, `max` |

So `hy4-flash` buys about 2.14× the tokens per unit of the same subscription allowance. The
catalogue names no currency, and price says nothing about quality. A legwork dispatch's cold start
(~20k prompt tokens, `field-notes.md` section 7) costs about 0.0014 at the `hy4-flash` input price,
which is why routing fact finding to legwork is cheap. Current figures:

```sh
curl -s https://opencode.ai/inference/go/v1/models | python3 -c '
import json,sys
for m in json.load(sys.stdin)["data"]:
    c=(m.get("cost") or {}).get("text") or {}
    i=c.get("input") or {}; o=c.get("output") or {}
    print(m["id"], i.get("price"), (i.get("cache") or {}).get("read"), o.get("price"))'
```

### Worker test (2026-12-09, `evals/worker-test.sh`, two reps per cell)

| brief | Qwen4-35B-A3B `#thinking-low` | `hy4-flash#high` |
|---|---|---|
| prescribed (append one named line) | 2/2, 3 calls, 10–14 s | 2/2, 3 calls, 11–14 s |
| discovery (make the failing check pass, nothing named) | 2/2, 5 calls, 7–26 s | 2/2, 4–5 calls, 14–16 s |
| multifile (the failing import names another file) | 2/2, 7 calls, 8–17 s | 2/2, 4–7 calls, 18–23 s |

Both seats found the file by reading the check and the modules, and neither fitted the answer to the
one tested pair (hidden assertions cover other inputs). Not tested: a brief whose requirement is
ambiguous ("make this faster"), where a cheap seat is most likely to invent work.

## Qwen4-35B-A3B as a seat

- One post-trained checkpoint; thinking is a request-time switch, `reasoning_effort` at
  xhigh / high / low / off, with `preserve_thinking` on by default. "thinking", "instruct" and
  similar labels are presets over that switch plus sampling. **Official**
- Sampling from the card: thinking 1.0 / top_p 0.95 / top_k 20 / presence 0; non-thinking 0.7 / 0.80 /
  20 / presence 1.5. Presence penalty is the card's lever against repetition, at some cost in quality.
  **Official**
- Lower effort is faster per turn but not always per task, because of retries. **Official**
- Verbose: ranked 16th of 16 in its 4B–40B open-weights class for output tokens per task (205k
  against an 86k median, at xhigh, read 2026-12-09). **Measured**
- `reasoning_effort: off` did not switch thinking off: one `#plain` turn recorded 90,610
  reasoning tokens. **Measured**
- A small client cap fails silently: a 5,000-token cap on a thinking request returned empty content
  with `finish_reason: length`; a 14,000 cap finished at 8,406. Set the cap at the model's budget and
  bound work from outside (one job per brief, a wall clock). **Measured**
- The context window is 1,048,576 tokens, but sparse attention reads about 2,048 tokens per query.
  Put the objective and the output contract at the front of a prompt, never in a tail. **Official**
  (the placement advice is **Inference**)
- A rule restated just before the task was broken in 1.7% of 1,138 paired runs, against 32.8% at the
  start of a long history (measured on other models, not on Qwen4). **Measured**
- Harness reports say the `qwen4` parser drops a second system message and tool calls written
  inside the thinking stream: keep one system message. Single sessions, not repeated. **Anecdote**

| Seat | reasoning_effort | sampling | client output cap |
|---|---|---|---|
| orchestrator | high | thinking | 32k–64k |
| worker | low | thinking | 32k |
| legwork | off | non-thinking | 16k |

The effort assignment and caps are **Inference**; xhigh was the measured-verbose setting, and no
seat here needed it.
