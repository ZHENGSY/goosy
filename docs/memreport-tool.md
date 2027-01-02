# memreport tool: static + observed data-stack budget gate

`tools/memreport.py` combines the compiler's static memory report
(`--memory-json` schema version 2) with opt-in runtime watermark records
(`-DGS_STACK_WATERMARK_JSON=1`, schema version 1) and a declarative budget
plan, producing one machine-readable report and a CI exit code. It uses only
the Python standard library and does not change compiler or runtime behavior.
The underlying schemas are in
[goosy-memory-report-schema.md](goosy-memory-report-schema.md).

## Usage

```sh
# Static proof + budget gate only (no build, no execution):
python3 tools/memreport.py static \
    --goosy build/goosy --src app.goose --budget budget-plan.json \
    --out memreport.json

# Static proof + build with watermark JSON + run + gate:
python3 tools/memreport.py run \
    --goosy build/goosy --src app.goose --budget budget-plan.json \
    --runs 3 --out memreport.json -- arg1 arg2

# Offline re-check of a saved report against a (possibly new) budget:
python3 tools/memreport.py check --report memreport.json --budget budget-plan.json
```

- `--goosy` defaults to `build/goosy` relative to the working directory.
- Machine-readable report goes to `--out` when given, otherwise stdout.
  Diagnostics go to stderr.
- Arguments after `--` are passed to the built program in `run` mode only.
- Exit codes: `0` all checks pass; `1` one or more budget checks fail;
  `2` input/build/build-id/fingerprint/tool error; `3` usage error.

The sample [`samples/68_goosy_memory_budget.goose`](../samples/68_goosy_memory_budget.goose)
with
[`samples/68_goosy_memory_budget.budget.json`](../samples/68_goosy_memory_budget.budget.json)
is a complete passing example:

```sh
python3 tools/memreport.py run --goosy build/goosy \
    --src samples/68_goosy_memory_budget.goose \
    --budget samples/68_goosy_memory_budget.budget.json
```

## `budget-plan.json`, version 1

```json
{
  "version": 1,
  "profile": "host",
  "limits": {
    "dataStackBytes": 131072,
    "nativeStackBytes": 65536,
    "maxConcurrentWorkers": 4,
    "allowUnknown": false,
    "allowUnbounded": false
  },
  "slots": {
    "main": { "maxBytes": 98304 },
    "worker:alpha": { "maxBytes": 32768 }
  },
  "native": {
    "isrNestedBytes": { "value": 0, "origin": "measured" },
    "romUnresolvedBytes": { "value": 0, "origin": "assumed" },
    "safetyMarginBytes": { "value": 4096, "origin": "assumed" }
  }
}
```

Validation is strict: unknown keys, wrong types, negative byte counts,
`maxConcurrentWorkers < 1`, or a `native.*.origin` outside
`measured|assumed|derived` are rejected with exit `2`.

- `limits.dataStackBytes`: budget for the program's data-stack total. In
  `static` mode the reported static `total.boundBytes` must be bounded and
  `<= limit`; in `run` mode the static proof (if bounded) and every observed
  `programPeakLiveMemoryBytes` are checked. If the static total is not
  bounded, `run` mode shows the observed peak and explicitly marks it a run
  observation, not a proof; `static` and offline `check` of a static-only
  report fail rather than accept an unproved total.
- `limits.nativeStackBytes`: **not verifiable in v1** — the check is always
  `fail` with a "not implemented" detail. Native C stack (SU) measurement is
  future work; do not include this key expecting a pass.
- `limits.maxConcurrentWorkers`: passed to `goosy check --max-concurrent-workers N`
  when obtaining the static report; the tool then verifies the returned
  `concurrency` contract matches (`maxConcurrentWorkers == N`, `bounded: true`)
  instead of silently overriding it. It is a report contract, not a runtime
  enforcement.
- `limits.allowUnknown` / `allowUnbounded`: when `false`, any `unknown`
  (respectively `unbounded`) classification anywhere — every stack slot,
  dedicated entry, program summary or `total` — fails its gate. Gate
  `matching` lists slot-level reasons such as `main.stack[1]`,
  `main.dedicated[0]` as well as program/`total` names. Omitting a key applies
  no gate for that class (the check item is omitted).
- `slots.<name>.maxBytes`: keyed by `main` or `worker:<entry>`; the static
  program must be `bounded` with `boundBytes <= maxBytes`. An unknown slot
  name fails the check.
- `native`: recorded verbatim in the validated plan for future native-stack
  accounting; v1 does not apply it to checks (beyond validation).

## Report schema, version 1

```json
{
  "version": 1,
  "tool": "goosy-memreport",
  "mode": "static|run|check",
  "buildId": "<16 hex>",
  "source": "app.goose",
  "static": { "...": "embedded --memory-json schema v2 object" },
  "observed": {
    "runs": 1,
    "threads": [
      { "...": "watermark JSON record (version 1) plus \"run\": 0" }
    ]
  },
  "budget": {
    "plan": { "...": "validated budget plan" },
    "checks": [
      {"item": "limits.dataStackBytes", "status": "pass|fail",
       "proven": 8192, "staticClassification": "bounded",
       "observedPeak": 8192, "limit": 16384, "detail": null}
    ]
  },
  "result": "pass|fail"
}
```

- `observed` is `null` in `static` mode and for static-only reports.
- In `run` mode every record must carry the same `buildId` as the static
  report (a mismatch is exit `2`, not a gate failure). Each record is checked
  against the corresponding static program: region count, `indexed`/`slotId`
  identity, dedicated `regionKind`/`owner`/`slotId`, and for every statically
  `bounded` stack/dedicated entry, observed
  `regionHighWatermarkBytes <= boundBytes`. Worker records are matched to a
  static worker summary; unmatched worker records fail.
- `--runs N` builds once and runs the program `N` times, keeping all records
  (each tagged with its `run` index) and taking the maximum observed peak for
  the data-stack limit check. A single observation is never presented as a
  worst-case bound.

Check item names: `gate.allowUnknown`, `gate.allowUnbounded`,
`slots.<name>.maxBytes`, `limits.dataStackBytes`,
`limits.nativeStackBytes`, `concurrency.maxConcurrentWorkers`,
`observed.bounds.main`, `observed.bounds.workerRecord.<thread>`,
`observed.bounds.total`.

## Tests

`test/test_memreport.py` exercises the tool end to end (passing bounded
sample, unknown/unbounded gates, too-small budgets, concurrency contract,
worker runs, unverifiable native stack, build-id mismatch, malformed
JSON/plans, usage errors) and is run by `tools/sync_check.py`.
