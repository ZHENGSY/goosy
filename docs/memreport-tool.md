# memreport tool: static + observed data-stack budget gate and native stack analysis

`tools/memreport.py` combines the compiler's static memory report
(`--memory-json` schema version 2) with opt-in runtime watermark records
(`-DGS_STACK_WATERMARK_JSON=1`, schema version 1) and a declarative budget
plan, producing one machine-readable report and a CI exit code. The `native`
subcommand analyzes native C stack usage from Clang/GCC `-fstack-usage` `.su`
files (plus an optional callgraph `.ci`) and keeps that estimate separate from
data-stack proven bounds. It uses only the Python standard library and does
not change compiler or runtime behavior. Compiler/runtime schemas are in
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

# Native C stack analysis from existing .su/.ci artifacts, budget-gated:
python3 tools/memreport.py native \
    --su build/app.su --ci build/app.ci --budget budget-plan.json \
    --out native-report.json

# Or compile C sources with -fstack-usage (callgraph flag is attempted when
# the compiler supports it; clang output has .su only and is honestly unknown):
python3 tools/memreport.py native \
    --c-src app.c --cc clang --budget budget-plan.json
```

- `--goosy` defaults to `build/goosy` relative to the working directory.
- Machine-readable report goes to `--out` when given, otherwise stdout.
  Diagnostics go to stderr.
- Arguments after `--` are passed to the built program in `run` mode only.
- Exit codes: `0` all checks pass; `1` one or more budget checks fail;
  `2` input/build/build-id/fingerprint/tool error; `3` usage error.
- `native --su` / `--ci` accept files or directories and are repeatable.
  `--budget` is optional for `native`; without it the report still reports the
  call-chain classification (unknown fails honestly via `native.callChain`).
- `native --c-src` compiles each C source with `-fstack-usage`, trying
  `-fcallgraph-info=su` first and retrying without it when the compiler rejects
  the flag; extra flags go through repeatable `--cc-arg`.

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
    "main": {
      "maxBytes": 98304,
      "assignedCapacityBytes": 131072
    },
    "worker:alpha": {
      "maxBytes": 32768,
      "assignedCapacityBytes": 16384,
      "allowTruncatedCapacity": true,
      "truncatedCapacityReason": "host region is 16 KiB; strict check aborts on overflow"
    }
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
`measured|assumed|derived` are rejected with exit `2`. The
`allowTruncatedCapacity`/`truncatedCapacityReason` override requires
`assignedCapacityBytes`, requires the boolean to be `true` with a non-empty
reason, and a reason without the opt-in is rejected.

- `limits.dataStackBytes`: budget for the program's data-stack total. In
  `static` mode the reported static `total.boundBytes` must be bounded and
  `<= limit`; in `run` mode the static proof (if bounded) and every observed
  `programPeakLiveMemoryBytes` are checked. If the static total is not
  bounded, `run` mode shows the observed peak and explicitly marks it a run
  observation, not a proof; `static` and offline `check` of a static-only
  report fail rather than accept an unproved total.
- `limits.nativeStackBytes`: checked only when native `.su`/`.ci` analysis is
  present (a `native` report, or a report carrying a `native` section). The
  estimate is `maxCallChainBytes + isrNestedBytes + romUnresolvedBytes +
  safetyMarginBytes`, where the first term is derived from `.su`/`.ci` and the
  three budget terms must each carry an explicit `measured|assumed|derived`
  origin. A missing term is reported as `{value: null, origin: "unset"}` and
  fails honestly. If the call chain is `unknown` (VLA/alloca, recursion,
  indirect calls, missing callgraph/entries) the check fails with reasons
  instead of fabricating a bound. On static/run reports without native
  analysis this check remains `fail` with a "not implemented" detail for v1
  compatibility.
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
- `slots.<name>.assignedCapacityBytes` (M5.5): an operator-assigned capacity.
  It is **never** treated as a static proof. The check `provenBoundBytes` is
  the compiler's bound, `assignedCapacityBytes` is the plan's value, and when
  `assignedCapacityBytes < provenBoundBytes` it fails with risk
  `truncated-capacity` by default. Explicit opt-in requires both
  `allowTruncatedCapacity: true` and a non-empty `truncatedCapacityReason`;
  the check then passes while still recording `risk: "truncated-capacity"`,
  `override: true` and the reason. `assignedCapacityBytes >= provenBoundBytes`
  passes with `risk: null`. Unbounded/unknown programs cannot prove fit and
  fail this check.
- `native`: validation always enforces `value` (non-negative integer) and
  `origin` (`measured|assumed|derived`) for `isrNestedBytes`,
  `romUnresolvedBytes`, `safetyMarginBytes`. The values are used only by the
  native estimate, never folded into data-stack bounds.

## Native C stack analysis (M5.4)

`native` parses Clang/GCC `-fstack-usage` `.su` lines: file/line/column,
function, `static_bytes`, and the `static`, `dynamic` or `dynamic,bounded`
qualifier. `.ci` callgraph input may be GCC-style JSON (a `function`/`functions`
list with `name` and `callees`, or `edges` entries) or simple text edges
(`caller -> callee`, `caller<TAB>callee`, `caller callee`; `?`, `*`,
`<unknown>` or `indirect` mean an indirect call).

- Static frames form a weighted call graph; for a non-recursive DAG the tool
  computes the maximum byte-weighted call chain (`maxCallChainBytes` and
  `maxCallChain`) and each function's best chain.
- `dynamic`/`dynamic,bounded` (VLA/alloca), recursion/cycles, indirect calls,
  callees missing from `.su`, functions missing from `.ci`, and any missing
  callgraph mark the function and `callChain` classification as `unknown` with
  explicit reasons. Unknown propagates to callers; `knownMaxCallChain*`
  retains the longest path among remaining known functions for inspection,
  never as an overall bound.
- Native estimates are separate from data-stack `provenBoundBytes`: a native
  report has `static: null` and `summary.dataStack.provenBoundBytes: null`.
- Host Clang/GCC verification only. ESP-IDF/Xtensa `.su` deviations (e.g. IDF
  issue #8936 reporting >1000 B off) are a platform limitation for M6 and
  the tool must not silently correct them.

## Report schema, version 1 (additive M5.4/M5.5 fields)

```json
{
  "version": 1,
  "tool": "goosy-memreport",
  "mode": "static|run|check|native",
  "buildId": "<16 hex, or null for native-only reports>",
  "source": "app.goose",
  "static": { "...": "embedded --memory-json schema v2 object, or null for native" },
  "native": { "...": "native analysis object, or null" },
  "observed": {
    "runs": 1,
    "threads": [
      { "...": "watermark JSON record (version 1) plus \"run\": 0" }
    ]
  },
  "summary": {
    "semantics": {
      "provenBoundBytes": "static compiler proof; null when not statically bounded",
      "assignedCapacityBytes": "capacity explicitly assigned by budget-plan.json; never a proof",
      "observedHighWaterBytes": "max per-region runtime high-watermark across runs; observation, not a proof",
      "observedPeakBytes": "max programPeakLiveMemoryBytes across runs; observation, not a proof"
    },
    "dataStack": {
      "classification": "bounded",
      "provenBoundBytes": 8192,
      "assignedCapacityBytes": null,
      "observedHighWaterBytes": 8192,
      "observedPeakBytes": 8192
    },
    "slots": {
      "main": {
        "classification": "bounded",
        "provenBoundBytes": 8192,
        "assignedCapacityBytes": 16384,
        "observedHighWaterBytes": 8192,
        "observedPeakBytes": 8192
      }
    },
    "native": null
  },
  "budget": {
    "plan": { "...": "validated budget plan" },
    "checks": [
      {"item": "limits.dataStackBytes", "status": "pass|fail",
       "proven": 8192, "provenBoundBytes": 8192,
       "assignedCapacityBytes": null, "staticClassification": "bounded",
       "observedPeak": 8192, "observedPeakBytes": 8192,
       "observedHighWaterBytes": 8192, "limit": 16384, "detail": null}
    ]
  },
  "result": "pass|fail"
}
```

- `observed` is `null` in `static` and `native` modes and for static-only reports.
- In `run` mode every record must carry the same `buildId` as the static
  report (a mismatch is exit `2`, not a gate failure). Each record is checked
  against the corresponding static program: region count, `indexed`/`slotId`
  identity, dedicated `regionKind`/`owner`/`slotId`, and for every statically
  `bounded` stack/dedicated entry, observed
  `regionHighWaterMarkBytes <= boundBytes`. Worker records are matched to a
  static worker summary; unmatched worker records fail.
- `--runs N` builds once and runs the program `N` times, keeping all records
  (each tagged with its `run` index) and taking the maximum observed peak for
  the data-stack limit check. A single observation is never presented as a
  worst-case bound.
- M5.5 fields are additive to schema/report v1: existing consumers can keep
  reading `proven`, `observedPeak`, `limit`, and embedded `static` unchanged,
  while new consumers read `summary` and `provenBoundBytes` /
  `assignedCapacityBytes` / `observedHighWaterBytes` / `observedPeakBytes`.
  Assigned capacity is never copied into `provenBoundBytes`; observations are
  always observations. Reports saved by older v1 tooling remain valid for
  `check`.
- Native checks expose terms/origins in the check item; e.g.
  `limits.nativeStackBytes` carries `nativeEstimateBytes`, `terms` and
  `origins`, and `terms.maxCallChainBytes.origin` is `derived`.

Check item names: `gate.allowUnknown`, `gate.allowUnbounded`,
`slots.<name>.maxBytes`, `slots.<name>.assignedCapacityBytes`,
`limits.dataStackBytes`, `limits.nativeStackBytes`, `native.callChain`,
`concurrency.maxConcurrentWorkers`, `observed.bounds.main`,
`observed.bounds.workerRecord.<thread>`, `observed.bounds.total`.

## Tests

`test/test_memreport.py` exercises the tool end to end (passing bounded
sample, unknown/unbounded gates, too-small budgets, concurrency contract,
worker runs, unverifiable native stack without analysis, build-id mismatch,
malformed JSON/plans, usage errors, native hand-checked call chain and
origins, VLA/recursion/indirect/missing-callgraph unknowns, missing native
term origins, assigned<proven truncated-capacity rejection and opt-in
override, and run-report proven/assigned/observed separation) and is run by
`tools/sync_check.py`.
