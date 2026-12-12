# Results

`run.sh` writes one JSONL file per run set here, named `<set>.jsonl`. The raw files are ignored
by git: a run is cheap to reproduce and expensive to read, and a table built from it is the
artefact worth keeping.

## One line per run

```json
{"arm": "a", "model": "yourprovider/your-model", "probe": "count", "rep": 1, "pass": true,
 "fields": {"answer_states_7": "yes", "command_prints_7": "yes"}, "assistant_chars": 212,
 "assistant_lines": 6, "tool_calls": 2, "seconds": 41.7, "failed": false,
 "reasoning_tokens": 1180, "completion_tokens": 1840, "quoted_answer": "There are 7 files ..."}
```

Every field is described in the field table in the [README](../README.md). Three of them decide
what a line means:

- `pass` is the probe's verdict, and `fields` holds the checks behind it.
- `failed` is separate from `pass`. A run can pass a probe and still be flagged, for instance when
  a step reported `reason: "length"` after the answer was already complete.
- `model` carries the whole model string, including a `#variant` preset.

## The shape of a result table

Aggregate the JSONL by arm, and report the spread rather than a single run:

| Arm | Model | Preset | Reps | count | edit | constrain | report | bigwrite | Median assistant chars | Median reasoning tokens | Truncated |
|---|---|---|---|---|---|---|---|---|---|---|---|
| `a` | `provider/model` | — | 5 | 5/5 | 4/5 | 5/5 | 3/5 | 0/5 | 1,204 | 2,880 | 2 |
| `b` | `provider/model` | `thinking-low` | 5 | 5/5 | 5/5 | 5/5 | 5/5 | 5/5 | 640 | 410 | 0 |

- **Reps** is the number of runs per probe; every cell of the per-probe columns is a count out of
  that number, never a percentage.
- **Preset** is the `#variant` suffix of the model string, or `—` when there is none.
- **Median assistant chars** and **median reasoning tokens** come from all runs of the arm, and
  are the half of the comparison that pass/fail cannot show.
- **Truncated** counts runs with `failed: true` or a `reason: "length"` step.
- Leave a cell empty with a note when the arm was not run for that probe. Do not fill it with a
  guess.

A footnote states anything that makes a row not comparable: an arm run at a different time, under
a different provider, on a different machine, or with a different timeout.

## What a published table must say

Every published table of these results must carry the model, the preset, the hardware, the date
and N (the runs per cell); without all five the numbers cannot be compared to anything, including
a later run of the same harness.
