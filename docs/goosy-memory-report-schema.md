# Goosy memory report and watermark schema

This document defines the compile-time memory report (`--memory-report`,
`--memory-report=verbose`, `--memory-json`, optional
`--max-concurrent-workers=N`) and the opt-in runtime watermark observation
(`-DGS_STACK_WATERMARK=1`, `-DGS_STACK_WATERMARK_JSON=1`, or the equivalent
`--mem-profile[=text|json]` CLI sugar) including its snapshot/reset APIs and
region identity metadata. The static analysis is a conservative proof report;
the runtime watermark is a one-run observation and is never a worst-case
proof. The budget-gate workflow built on top of both is documented in
[memreport-tool.md](memreport-tool.md).

## 1. Classification values

Every static stack slot, dedicated-stack entry, program summary, and overall
total has one of three strict classifications:

| Value | Meaning |
|---|---|
| `bounded` | The analysis has statically proven a finite byte bound for every contributor. Fixed-size values and arrays with a statically known capacity (`T[..k]`) are bounded; the text report shows `<= <size>`. |
| `unknown` | The analysis cannot prove a bound from the available input, runtime, or contract information. Examples: variable-length arrays `T[]` whose length is input-dependent, limited arrays with construction-time/runtime capacity `T[..]`, bytes temporaries (including `thread_spawn` packet temporaries), and unclassified stack uses. |
| `unbounded` | The language construct explicitly permits growth with no static upper bound unless some analysis proves one. Examples: growable arrays `T[>..]`, shrinkable/growable arrays `T[>..<]`, resizable-valued tails, and reusable-pool freelists. |

Merge rules are conservative and honest:

- A slot with multiple recorded uses is `bounded` only if every use is
  `bounded`, with the maximum of the bounded capacities (sequential reuse of
  the same slot never adds bounds). It is `unbounded` if any use is
  `unbounded`; otherwise it is `unknown` if any use is `unknown`.
- Reasons from every non-`bounded` contributor are retained (deduplicated).
- A program summary is `bounded` only if every indexed stack and dedicated
  stack is `bounded`. Its `boundBytes` is the sum of the distinct absolute
  indexed slots plus dedicated slots, each slot's bound being the maximum over
  sequential uses and simultaneous call-offset slots being separate slots.
  If a slot-sum or combined sum would exceed `INT64_MAX` (or any addend is
  negative), the sum is never wrapped: the summary is reported `unknown`
  (`boundBytes: null`) with an explicit overflow reason
  (`"stack bound sum exceeds 64-bit range"` or
  `"dedicated stack bound sum exceeds 64-bit range"`).
- `workers[i].boundBytes` is the per-instance bound for **one single worker
  instance** of entry `workers[i].name` (its indexed block plus its dedicated
  argument/global-copy stacks), never the sum over all instances of that
  entry. `workers[i].stacks` are the indexed slots `0 .. dataStacks-1` of that
  thread program; `workers[i].dedicatedEntries` are its dedicated stacks.

### Overall `total` rule and the concurrency contract

`total` combines main and all workers:

1. Non-bounded contributors propagate first: if main or any worker is
   `unbounded` (or `unknown`), `total` is `unbounded` (or `unknown`) and
   `boundBytes` is `null`, with all non-bounded reasons retained.
2. Otherwise (main and every worker summary is `bounded`):
   - If `workers` is empty or no worker holds a region (`workerregions == 0`),
     `total` is `bounded` with `main.boundBytes` — no concurrency multiplication
     is needed.
   - Otherwise, if `--max-concurrent-workers=N` (`N >= 1`) was **not** supplied,
     `total` is `unknown` with `boundBytes: null` and a reason explaining that
     `GS_STACK_BUDGET` caps `hardware_threads()` only, not `thread_spawn`.
   - Otherwise `total` is `main.boundBytes + N * max(workers[i].boundBytes)`,
     computed with checked 64-bit arithmetic. If the multiplication or addition
     would overflow 64 bits, `total` is `unknown` with `boundBytes: null` and
     reason `"combined worker bound exceeds 64-bit range"`.

**Why `threadCap` never multiplies worker bounds.** `threadCap` (and `CapOf` in
text output) derives from `GS_STACK_BUDGET / (GS_STACK_RESERVE + GS_STACK_GAP)`.
The runtime applies that cap only to `gs_thread_cap` / `hardware_threads()`
(pool sizing for `par for` and similar pool users). Explicit `thread_spawn`
calls check only thread-id space (`gs_numthreads == INT64_MAX`), so a program
can spawn arbitrarily more concurrent OS threads than `threadCap` while address
space remains. `threadCap` describes reservation-budget pool sizing; only the
explicit caller contract `--max-concurrent-workers=N` is used in `total` worker
multiplication, and the report never labels a total bounded on the assumption
that callers obey a concurrency limit the language does not enforce.

**Practical consequence of spawn packets today.** `EmitThreadSpawn`
(`codegen_builtins.h`) builds spawn arguments and copied global images through
a `BytesTemp` slot (`bytes temporary; capacity not statically proved`,
`unknown`), plus growable global/queue byte images where present. Any `main`
that directly reaches `thread_spawn` therefore currently has
`main.classification` of at least `unknown` (often `unbounded` when the slot
also merges growable uses), so program `total` stays `unknown`/`unbounded` even
with `--max-concurrent-workers=N`. `concurrency` still records the supplied
contract faithfully, and `TotalOf`'s bounded-worker multiplication rule is
unit-tested directly in `test/compiler_memreport.cpp`. Narrowing fixed spawn
packet sizes statically is an item of precision-narrowing future work.

Dedicated global and worker-argument/global stacks are classified from their
value type and labelled in reasons (`"dedicated global stack: ..."`,
`"dedicated worker argument stack: ..."`, `"dedicated worker global stack: ..."`).
Call-chain slots are placed at the caller's call-offset plus the callee's slot
index, so simultaneously live callee stacks add while sequential reuse maps to
the same slot and merges. Recursive cycles share the cycle's base offset.

## 2. Static JSON schema, version 2

`--memory-json` prints one JSON object on **stdout**. It replaces version 1,
whose two-state `unknown` value and lack of dedicated-stack/unit fields are not
compatible with the three-state semantics. `--memory-report` and `--stacks`
write human-readable text to stderr, so combining them with `--memory-json`
still leaves stdout pure JSON.

All byte quantities are non-negative integers in **bytes**; the top-level
`byteUnit` is always `"bytes"`. In text output the same quantities are
formatted with exact K/M/G/T divisions when divisible by 1024.

Example (shape; values depend on the program and flags):

```json
{
  "version": 2,
  "buildId": "0123456789abcdef",
  "byteUnit": "bytes",
  "configuration": {
    "stackReserveBytes": 2147483648,
    "guardGapBytes": 1048576,
    "budgetBytes": 35184372088832,
    "regionsInBudget": 16376,
    "maxStacks": 1024
  },
  "main": {
    "dataStacks": 1,
    "dedicatedStacks": 0,
    "regions": 1,
    "classification": "bounded",
    "boundBytes": 8192,
    "reasons": [],
    "dedicated": {"classification": "bounded", "boundBytes": 0, "reasons": []},
    "dedicatedEntries": [],
    "stacks": [
      {
        "index": 0,
        "slotId": "indexed:0",
        "kind": "indexed",
        "owner": "main",
        "classification": "bounded",
        "boundBytes": 8192,
        "reason": null,
        "contributors": [
          {"function": "main", "line": 7, "classification": "bounded",
           "boundBytes": 8192, "reason": null}
        ],
        "contributorsTruncated": false
      }
    ]
  },
  "workers": [
    {
      "name": "worker",
      "dataStacks": 1,
      "dedicatedStacks": 1,
      "regions": 2,
      "classification": "bounded",
      "boundBytes": 20480,
      "reasons": [],
      "dedicated": {"classification": "bounded", "boundBytes": 4096, "reasons": []},
      "dedicatedEntries": [
        {
          "index": 1,
          "slot": 0,
          "slotId": "dedicated:0",
          "kind": "worker_global_copy",
          "owner": "buffer",
          "classification": "bounded",
          "boundBytes": 4096,
          "reason": null,
          "contributors": [
            {"function": "worker", "line": 3, "classification": "bounded",
             "boundBytes": 4096, "reason": null}
          ],
          "contributorsTruncated": false
        }
      ],
      "stacks": [
        {
          "index": 0,
          "slotId": "indexed:0",
          "kind": "indexed",
          "owner": "worker",
          "classification": "bounded",
          "boundBytes": 16384,
          "reason": null,
          "contributors": [
            {"function": "worker", "line": 12, "classification": "bounded",
             "boundBytes": 16384, "reason": null}
          ],
          "contributorsTruncated": false
        }
      ]
    }
  ],
  "threadCap": {"workers": 16375, "bounded": true, "reason": null},
  "concurrency": {
    "maxConcurrentWorkers": null,
    "bounded": false,
    "source": null,
    "reason": "workers hold data stack regions without an explicit concurrency bound"
  },
  "total": {
    "classification": "unknown",
    "boundBytes": null,
    "reasons": [
      "concurrent worker count is not bounded by the program (GS_STACK_BUDGET caps hardware_threads() only, not thread_spawn; pass --max-concurrent-workers=N for an explicit concurrency bound)"
    ]
  },
  "excludes": [
    "native C stack",
    "extern/FFI C heap allocations",
    "worker global-instance heap copy (gs_gl) and spawn packet heap",
    "guard pages and per-region alignment pad bytes"
  ],
  "note": "bounded = statically proven finite bound; unknown = analysis cannot prove a bound from available input/runtime/contract information; unbounded = the construct permits growth with no static upper bound. Runtime watermark observations are not worst-case proofs. Scope is data stacks only (see excludes); workers[i].boundBytes bounds one worker instance's data stacks, while total multiplies worker bounds only with --max-concurrent-workers=N."
}
```

Note: in the JSON example `main` is shown `bounded` purely to illustrate the
schema fields alongside a non-bounded `total`. For a real program whose `main`
directly reaches `thread_spawn`, `main.classification` is currently `unknown`
or `unbounded` (spawn-packet temporary slot, see §1), and `total` then carries
those reasons too. The static `TotalOf` worker-multiplication path itself is
covered directly by `test/compiler_memreport.cpp`.

### Field semantics and null rules

All fields listed above are present in the current version 2 output:

- `version`: integer schema version (`2`).
- `buildId`: 16 lowercase hexadecimal characters, a stable FNV-1a fingerprint
  of the generated program C (head + extern prototypes + prototypes + code),
  excluding observation-only lines (lines mentioning `gs_wm_` or `GS_WM_`).
  It is independent of `--mem-profile`,
  `-DGS_STACK_WATERMARK*`, `--memory-report` and `--max-concurrent-workers`
  (code layout is unchanged by observation switches), and changes whenever
  the generated program C changes. Watermark builds embed the same value as
  `GS_WM_BUILD_ID`, so static and runtime records can be matched and a stale
  observation rejected. It is a correlation fingerprint, not a security hash.
- `byteUnit`: `"bytes"`.
- `configuration`: the assumed runtime configuration. `stackReserveBytes` is
  `GS_STACK_RESERVE`, `guardGapBytes` is `GS_STACK_GAP`, `budgetBytes` is
  `GS_STACK_BUDGET`, `regionsInBudget` is `floor(budget / (reserve + gap))`,
  and `maxStacks` is `GS_MAX_STACKS`.
- Program objects (`main`, each entry of `workers`): `name` is present on
  workers only and is the worker entry's function name (sorted alphabetically
  across distinct `thread_fn` entries). `dataStacks` is the number of indexed
  stack slots in that thread program's static block; `dedicatedStacks` is the
  number of dedicated stacks outside it; `regions` is their sum (and equals
  the number of entries in a runtime watermark record's `regions` array for
  that thread program). `classification` is `bounded`/`unknown`/`unbounded`.
  `boundBytes` is a non-negative integer iff `classification == "bounded"`,
  and `null` otherwise (never `0` as a stand-in for unknown). `reasons` is an
  array of strings: empty when bounded; otherwise every retained non-bounded
  reason. `dedicated` is the aggregate `{classification, boundBytes, reasons}`
  for the dedicated group (bounded `0`, `reasons: []` when there are none).
  `stacks` is ordered by slot index (`0 .. dataStacks-1`), each
  `{index, slotId, kind, owner, classification, boundBytes, reason,
  contributors, contributorsTruncated}` with `reason: null` when bounded or
  empty. `slotId` is `"indexed:<index>"`; `kind` is `"indexed"`; `owner` is
  the thread program owner (`"main"` or the worker entry name).
- `contributors` (on both `stacks` entries and `dedicatedEntries`): array of
  the recorded uses of that slot/program value, in first-seen order:
  `{function, line, classification, boundBytes, reason}`. `function` is the
  qualified function name (`pkg.fn`, or `"global-initializers"` for a
  dedicated global stack), `line` is the source line (0 if unknown).
  Identical `(function, line, classification, boundBytes, reason)` tuples are
  deduplicated. At most 32 entries are listed; if further distinct uses were
  dropped, `contributorsTruncated` is `true`.
- `dedicatedEntries` (in both `main` and `workers[i]`): ordered list of
  `{index, slot, slotId, kind, owner, classification, boundBytes, reason,
  contributors, contributorsTruncated}` for dedicated stacks:
  - `slot` is the 0-based position within that thread program's dedicated
    group (`0 .. dedicatedStacks-1`); `slotId` is `"dedicated:<slot>"`.
  - `index` is `dataStacks + slot`, which is **both** the runtime registry
    region index in that thread program's watermark `regions` array and the
    position after the indexed slots. Matching runtime regions have
    `"kind": "dedicated"` (while `stacks[i].index` matches
    `"kind": "indexed"`).
  - `kind` is the fine region kind shared with runtime watermark
    `regionKind`: `"global_dedicated"` (global stack in the main program),
    `"worker_arg"` (dedicated worker argument stack),
    `"worker_global_copy"` (dedicated worker global-copy stack) or
    `"pool_freelist"` (dedicated reusable-pool freelist stack). `owner` is the
    global/pool variable name or the worker entry name.
  - `classification`, `boundBytes`, `reason` follow the same per-entry rules as
    `stacks` (`reason` non-null for non-bounded entries here).
- `workers`: array in sorted entry-name order; may be empty.
- `threadCap`: `{workers, bounded, reason}` describing the
  `GS_STACK_BUDGET`-derived `hardware_threads()` cap (`workers` integer or
  `null`, `bounded` bool whether a finite reservation-ratio cap exists, `reason`
  string when `bounded` is false, e.g. `"no workers"`, `"no worker holds a
  region"`). As stated in §1, this is **not** an enforced cap on
  `thread_spawn` and is not used to compute `total`.
- `concurrency`: `{maxConcurrentWorkers, bounded, source, reason}` for the
  explicit `--max-concurrent-workers` contract:
  - With `--max-concurrent-workers N` (`N >= 1`): `maxConcurrentWorkers` is `N`,
    `bounded` is `true`, `source` is `"--max-concurrent-workers"`, `reason` is
    `null`.
  - Without it: `maxConcurrentWorkers` is `null`, `bounded` is `false`,
    `source` is `null`, and `reason` is `"workers hold data stack regions
    without an explicit concurrency bound"` when `workerregions > 0`, else
    `"no worker holds a region"`.
- `total`: overall `{classification, boundBytes, reasons}` per §1.
- `excludes`: array of strings listing what the data-stack bound and watermark
  numbers do **not** cover (native C stack including native locals, extern/FFI
  C heap allocations, worker `gs_gl` global-instance heap copy and spawn
  packet heap buffers, guard pages and alignment pad bytes).
- `note`: the fixed explanatory sentence shown (prefixed by `"Note: "`) at the
  end of the text report.

Consumer rules:

- A consumer must reject unknown `version` values and must not interpret
  `null` `boundBytes` as zero.
- Within `version: 2`, **consumers must ignore unknown fields** (forward-compatible
  additive fields). Fields documented above are always emitted by this
  compiler's version 2 report; a consumer reading an older or stripped version 2
  producer that lacks the newer additive fields (`dedicatedEntries`,
  `concurrency`, `excludes`) should treat them as optional unless it explicitly
  requires them.
- The text report carries the same classifications and reasons (plus
  `dedicated slot` lines and a `Concurrency contract:` line), but its exact
  whitespace/formatting is not a machine interface; use `--memory-json` for
  tooling. `--memory-report=verbose` additionally prints per-slot contributor
  lines (`from <function>[:<line>] ...`) and dedicated region identity
  (`regionKind <kind>, owner <owner>`); plain `--memory-report` output is
  unchanged.

### Compatibility policy

- The JSON `version` is a major schema version. Adding fields is allowed within
  the same version only if existing fields keep their meaning and consumers are
  documented to ignore unknown fields; removing/renaming a field or changing a
  classification value, null rule, unit, or field meaning increments `version`.
  (`dedicatedEntries`, `concurrency`, and `excludes` were added under this
  additive rule; `buildId`, `slotId`, `kind`, `owner`, `contributors` and
  `contributorsTruncated` were later added the same way within version 2.)
- Version 2 is intentionally a breaking bump from version 1: the old combined
  `"unknown"` classification is replaced by strict `unknown`/`unbounded`, the
  `dedicated` object and `byteUnit` are added, and the note text changed.
- The runtime watermark JSON line has its own independent `"version": 1` and
  follows the same additive rule (`recordType`, `kind`, `currentBytes` are
  additive fields; consumers must ignore unknown fields).
- `--memory-report`/`--memory-json` do not change generated C or the ABI.
- `--mem-profile` and `--mem-profile=json` are CLI sugar for
  `-DGS_STACK_WATERMARK=1` and `-DGS_STACK_WATERMARK_JSON=1`; `=text` is the
  same as no value. Other values are rejected with exit status `1`. The `-D`
  macros remain the semantic entry point (`-DGS_WM_NO_EXIT_REPORT=1` is only
  expressible via `-D`).
- When watermark observation is off, generated C and headers are
  byte-identical to builds before these features existed;
  `test/expected/memory_baseline.json` records SHA-256 baselines for default C
  and header output, checked by `tools/sync_check.py`.
- `--max-concurrent-workers N` takes a positive decimal integer `>= 1` fitting
  in `int64_t`; missing, zero, negative, non-numeric, trailing-junk, or
  out-of-range values exit with status `1` and an error on stderr.
- `--memory-json` conflicts with `--claims-json`/`--hir-json` (exit `1`) because
  both write JSON to stdout. With `--memory-report` or `--stacks`, `--memory-json`
  still writes pure JSON on stdout (the other reports go to stderr).

## 3. Runtime watermark metric definitions and invariants

`GS_STACK_WATERMARK=1` (text reports at thread-program end) and
`GS_STACK_WATERMARK_JSON=1` (JSON reports at thread-program end; also sets
`GS_STACK_WATERMARK` hooks) make generated stack-top bumps/restores and
cached-top writebacks — plus worker thunk argument/global-copy initializers —
call `gs_wm_touch`, and call `gs_wm_register` after each `gs_stack_block` /
`gs_stack_init`. Both are opt-in for program code: when both defines are off,
generated C has no hook calls and is byte-identical to builds without the
feature, and `ExportHeader` emits no watermark prototypes. In single-file C
output, the `runtime_memstats.h` implementation is only compiled into the
translation unit when watermark is on. In `--emit-runtime` separate runtime
objects, `runtime_memstats.h` is compiled unconditionally so one runtime
object links with either kind of program; default generated program C still
never references watermark symbols.

Definitions, for region `r` (one data stack descriptor within one thread
program) and time `t`:

- `U_r(t) = max(0, top_r(t) - base_r)`, where `base_r` is the region's top
  when it was registered (the alignment pad is excluded).
- `region_high_watermark(r)` is the historical maximum of `U_r(t)` while that
  region/thread program lives. It persists across sequential scope reuse of
  the same stack descriptor in one thread program, and resets when a new
  thread program (new worker or restarted main program) registers its regions.
- `M(t)` (`liveNowBytes` / `live_now`) is the sum of `U_r(t)` over all
  currently live regions of all currently active thread programs. A worker
  contributes from registration until it leaves; its remaining live
  contribution is removed on normal exit or contained abort, so a finished
  worker never remains in later `M(t)` and never double-subtracts on restore
  (worker restores zero its `gs_wm_thread_total` before `gs_wm_leave`).
- `program_peak_live_memory = max_t M(t)` (`programPeakLiveMemoryBytes`,
  `M_peak`) is the maximum simultaneous live data-stack bytes since the
  current main program instance started (or the last `gs_wm_reset_peak()`).
  It is a runtime observation across the actually executed path, not `max_t`
  over all possible inputs or a static worst-case bound.

Concurrency and data-structure invariants:

- Per-thread `base`/`high`/`cur` arrays, registry count `gs_wm_n`, block size
  `gs_wm_blockn`, and thread live subtotal `gs_wm_thread_total` are TLS.
  Region kinds in watermark JSON use `gs_wm_blockn`, captured at the thread
  program's first `gs_wm_register` (called immediately after
  `gs_stack_block`, before dedicated stacks are initialized), so
  `index < gs_wm_blockn` is `"indexed"` and the rest are `"dedicated"`.
- Global `M(t)` and `M_peak` are **lock-free atomics** (no mutex):
  `__atomic_*` with `__ATOMIC_SEQ_CST` on GCC/Clang, and MSVC
  `Interlocked*` intrinsics (`_InterlockedExchangeAdd64`,
  `_InterlockedCompareExchange64`) on Windows/MSVC. Atomic fetch-add defines
  a total order on the sequence of `M(t)` values; each positive-delta producer
  feeds the post-add `M(t)` value it observed into an atomic-max CAS loop on
  `M_peak`. Every record value of the fetch-add sequence is therefore seen by
  at least one producer and survives in `M_peak`, so `M_peak` equals the exact
  `max_t M(t)` over atomic order without a lock.
- `gs_wm_touch` finds a region's watermark slot in **O(1) expected time** via
  a per-thread open-addressing hash table from `gs_regions[i].stack` to index
  `i` (power-of-two capacity, load factor kept `<= 1/2`, rebuilt only inside
  `gs_wm_register` when new regions register, never on the touch hot path).
  A linear scan over `gs_regions` is a fallback only for a stack not present
  in the hash table; touches for pointers that are not registered regions are
  ignored without side effects.
- Cleanup: `gs_wm_leave()` removes `gs_wm_thread_total` from global `M(t)`
  atomically (once), frees all TLS arrays/hash storage, and resets TLS flags
  and counters. It is **idempotent** (safe to call twice or after another
  cleanup path already called it). The header wraps `gs_release_regions()` in
  a macro so worker teardown — normal return or contained-abort longjmp
  cleanup — runs `gs_wm_leave()` automatically even if the worker never
  reaches its generated end report. The first `gs_wm_register` on the main
  thread resets global `M(t)` and `M_peak` to zero, giving a restarted main
  program instance fresh program-level counters.
- Region identity: generated code registers indexed blocks with
  `gs_wm_register_meta("indexed", <program owner>)` and dedicated stacks with
  their fine kind and owner (`global_dedicated`/`pool_freelist` with the
  variable name, `worker_arg`/`worker_global_copy` with worker/global name).
  Legacy `gs_wm_register()` callers get coarse kinds (`indexed` before the
  block boundary, `dedicated` after) and `owner: null`. The runtime stores
  these per-region pointers in TLS arrays and reports `kind` (coarse
  `indexed`/`dedicated`), `regionKind` (fine) and `owner`.
- Totals `M(t)`/`M_peak` use saturating 64-bit arithmetic: an addition that
  would overflow pins the total at `INT64_MAX`/`INT64_MIN` and sets the sticky
  `overflowed` flag (emitted in JSON) instead of wrapping around.
- Profiling and watermark observation never enforce a limit and never change
  failure behavior.

## 4. Runtime watermark output and C APIs

### Text end-of-program report (`-DGS_STACK_WATERMARK=1`)

As each thread program ends normally, stderr receives (unchanged legacy format):

```
goose stack watermark: <thread>: program_peak_live_memory <N> bytes, live_now <M> bytes across thread programs
goose stack watermark: <thread>: stack <i>: region_high_watermark <H> bytes
```

`<thread>` is `main` or `worker <id>`. `live_now` and
`program_peak_live_memory` are the global `M(t)` and `M_peak` snapshot at that
point; each `region_high_watermark` line is that thread program's own region.

### Machine-readable JSON end-of-program line (`-DGS_STACK_WATERMARK_JSON=1`)

Each normally ending thread program writes one line on stderr prefixed with
`goose stack watermark json: `. The whole line (prefix, JSON, newline) is
emitted in a **single `fprintf(stderr, ...)` call**, so concurrent worker lines
cannot interleave at the application level:

```
goose stack watermark json: {"version":1,"buildId":"0123456789abcdef","recordType":"exit","thread":"main","threadId":-1,"overflowed":false,"liveNowBytes":4,"programPeakLiveMemoryBytes":8196,"regions":[{"index":0,"slotId":"indexed:0","kind":"indexed","regionKind":"indexed","owner":"main","currentBytes":0,"regionHighWatermarkBytes":8192},{"index":1,"slotId":"dedicated:0","kind":"dedicated","regionKind":"global_dedicated","owner":"buf","currentBytes":4,"regionHighWatermarkBytes":4}]}
```

(Compact single-line JSON with no spaces after colons; `regions` indices are
contiguous `0 .. gs_wm_n-1` without gaps. In this example `dataStacks == 1`, so
region `0` is `"indexed"` and region `1` is `"dedicated"`.)

Fields (watermark JSON `"version": 1`):

- `version`: `1`.
- `buildId`: the compiled program's `buildId` (from `GS_WM_BUILD_ID`), matching
  `--memory-json` for the same source/build; empty string if no build id was
  supplied.
- `recordType`: `"exit"` for end-of-thread-program reports, `"snapshot"` for
  on-demand snapshots (`gs_wm_snapshot_json`, `gs_wm_snapshot_json_buf`,
  `gs_wm_snapshot_stream`).
- `thread`: `"main"` or `"worker <id>"`; `threadId`: `-1` for main, otherwise
  the worker's numeric id (`0, 1, ...`).
- `overflowed`: `true` when a saturating total addition hit 64-bit range; the
  numeric totals are then pinned at `INT64_MAX`/`INT64_MIN` and must not be
  treated as exact.
- `liveNowBytes`: global `M(t)` snapshot in bytes (across all live thread
  programs at that instant, not just this thread's `regions` sum).
- `programPeakLiveMemoryBytes`: global `M_peak` snapshot in bytes.
- `regions`: array in this thread program's registry order (contiguous
  `index` `0 .. n-1`) of `{index, slotId, kind, regionKind, owner,
  currentBytes, regionHighWatermarkBytes}`:
  - `slotId` is `"indexed:<index>"` for `kind == "indexed"` or
    `"dedicated:<index - dataStacks>"` for `kind == "dedicated"`.
  - `kind` is the coarse `"indexed"` / `"dedicated"`;
    `regionKind` is the fine kind (`indexed`, `global_dedicated`,
    `worker_arg`, `worker_global_copy`, `pool_freelist`, or legacy
    `dedicated`); `owner` is the program/worker/global name or `null`.
  - `currentBytes` is `U_r(t)` at the snapshot instant
    (`<= regionHighWatermarkBytes`).

The `"exit"` record is emitted at normal thread-program end (worker thunk
end after the worker body returns, and main in generated `main` before
`gs_rt_stop()`, or in library mode inside `goose_exit()` before
`gs_rt_stop()`). An aborted contained worker removes its contribution and
frees its watermark state through the `gs_release_regions` release hook, but
does not emit an end-of-program record because its generated end path is
skipped by `longjmp`.

### Snapshot and peak-reset C APIs

These entry points are declared in `runtime_memstats_api.h` (and also emitted
in the generated export header alongside `goose_init`/`goose_exit` when
watermark is enabled via `GS_STACK_WATERMARK=1` or `GS_STACK_WATERMARK_JSON=1`,
where `<stddef.h>` is included for `size_t`):

| API | Behavior |
|---|---|
| `size_t gs_wm_snapshot_json_buf(char *buf, size_t cap)` | Builds the current thread program's compact JSON snapshot object (no prefix, no newline) with `"recordType":"snapshot"` and returns its **full byte length excluding NUL**. Call with `(NULL, 0)` to query the exact size, then allocate `need + 1`. Whenever `buf != NULL && cap > 0`, writes `min(len, cap - 1)` bytes and **always NUL-terminates** at `buf[n]` (truncating safely if `cap` is small, including `cap == 1` writing only `buf[0] = 0`). `buf == NULL` is safe for any `cap`. Never mutates high-water marks, `M(t)`, or `M_peak`. Valid even after `gs_wm_leave()` (reports current global `M(t)` and `"regions":[]`). |
| `void gs_wm_snapshot_json(void)` | Emits one complete stderr line `goose stack watermark json: {...}\n` with `"recordType":"snapshot"` in a single `fprintf`. Non-destructive: leaves registration, high-water marks, `M(t)` and `M_peak` unchanged. |
| `void gs_wm_snapshot_report(void)` | Emits the human-readable text report on stderr without prefix changes (same lines as the end-of-program text report). Non-destructive. |
| `void gs_wm_reset_peak(void)` | Lowers `M_peak` to the current `M(t)` using a CAS loop that only decreases `M_peak` when it is still higher than the sampled `M(t)` — never raising it and never overwriting a concurrent higher rise. Subsequent `M_peak` measures peaks after this point. |
| `void gs_wm_snapshot_stream(gs_wm_emit_fn emit, void *ctx)` | Streams the same snapshot JSON object as `gs_wm_snapshot_json_buf` (no prefix, no NUL, `"recordType":"snapshot"`) through `emit(chunk, size, ctx)` in multiple chunks of at most 192 bytes from a fixed stack buffer — no allocation sized to the whole record, suitable for MCU/long-running hosts. Concatenating all chunks equals the buffer API output exactly. A `NULL` `emit` is a no-op. |
| `void gs_wm_reset_high(void)` | Re-baselines every high-water mark of the calling thread's regions to their current usage and lowers `M_peak` to the current live total (same CAS-lowering rule as `gs_wm_reset_peak`); live `currentBytes` and `M(t)` are untouched. Useful after a warm-up phase so later growth is measured from the reset point. |
| `void gs_wm_report_exit(int json, int suppress)` | Internal entry used by generated thread-program ends: emits the text/JSON exit record unless `suppress` is non-zero. The generated code passes `GS_WM_NO_EXIT_REPORT`, which a host can define to `1` with `-DGS_WM_NO_EXIT_REPORT=1` to suppress automatic exit reports while keeping `gs_wm_leave()` and host-driven snapshot APIs. |

All of these are safe to call on any thread for that thread's own watermark
state and the shared atomics. `gs_wm_set_build_id(const char *id)` stores the
build-id string used by subsequent JSON records (generated code calls it with
`GS_WM_BUILD_ID`; `gs_wm_register_meta(kind, owner)` registers newly
initialized regions with their fine kind/owner and is called by generated
code).

### Lifecycle in `--header` library builds

- `goose_init(argc, argv)` initializes globals and runs user `fn main`, then
  returns. **It does not emit a watermark report and does not call
  `gs_wm_leave()`** — earlier code that released watermark state at the end of
  `goose_init` blinded all subsequent `export fn` calls from the host. The main
  thread program's TLS registration and high-water marks stay open, so later
  `export fn` calls continue to be observed and accumulate into `M_peak` and
  per-region high-water marks.
- Between `goose_init` and `goose_exit`, the host may call any of the snapshot
  APIs and `gs_wm_reset_peak()` freely (e.g. per-request or per-phase peak
  measurement).
- `goose_exit()` emits the final main-thread watermark report (JSON when
  `GS_STACK_WATERMARK_JSON=1`, text when `GS_STACK_WATERMARK=1` alone) unless
  the program was built with `-DGS_WM_NO_EXIT_REPORT=1`, and then
  calls `gs_wm_leave()` **before** `gs_rt_stop()` releases the data-stack
  regions. Both `goose_init` and `goose_exit` are guarded by
  `gs_program_initialized` (repeated calls in the same state are no-ops). A
  subsequent `goose_init` starts a fresh main program instance with fresh
  globals, fresh TLS watermark state, and `M(t)`/`M_peak` reset to zero on first
  registration.

## 5. Static/runtime cross-validation and limits

For each thread program's runtime record, `len(record["regions"]) == prog["regions"]`,
`record["regions"][i].index == i`, `kind == "indexed"` for `i < prog.dataStacks`,
and `kind == "dedicated"` at every `dedicatedEntries[j].index` (which equals
`dataStacks + j`). Every statically `bounded` `stacks` entry and every
statically `bounded` `dedicatedEntries` entry must satisfy observed
`regionHighWatermarkBytes <= boundBytes` on its corresponding runtime region
of that thread program.

For a statically bounded main program with no workers whose `total` is
`bounded`, `programPeakLiveMemoryBytes <= total.boundBytes` must also hold on
every record. For multi-worker programs (each worker having its own indexed
block starting at `0`), the regression suite checks that every observed
worker `"exit"` record matches at least one static worker summary in region
count, per-index `kind`, and all statically `bounded` slot bounds, and — when
bounds are distinct — checks the exact observed per-worker high-water values
against the static per-instance bounds.

These inequalities are enforced by `test/run_tests.py` (`memory_report` tasks,
fixtures, and `watermark_library_host`), `tools/sync_check.py`,
`test/runtime/runtime_memstats.c`, and `test/compiler_memreport.cpp` (which
also tests `TotalOf` worker arithmetic, missing-concurrency `unknown`
results, and 64-bit overflow branches).

Watermarks can be lower than static bounds (untaken branches, smaller than
capacity lengths, unexecuted loops), and an `unknown` or `unbounded` static
entry with a small observed high-water in one run is **not** proved bounded.
Neither static bounds nor watermarks cover native C stack, FFI heap, `gs_gl`
copies or spawn packet heap buffers (see `excludes`).

## 6. Regression guards and the budget tool

- `test/expected/memory_baseline.json` records SHA-256 hashes of default
  generated C (and the library header) for representative memory fixtures;
  `tools/sync_check.py` regenerates and compares them, so a new opt-in flag
  that changes default output fails the check.
- `test/run_tests.py`'s `memory_report` task checks static/runtime cross
  validation, `buildId` agreement (including stability across observation
  switches and change under program edits), region identity/`contributors`,
  verbose reporting, `--mem-profile` equivalence and
  `GS_WM_NO_EXIT_REPORT`.
- `test/runtime/runtime_memstats.c` and
  `test/runtime/watermark_library_host.c` cover streaming, `reset_high`,
  saturation/`overflowed`, metadata registration and library lifecycle.
- `test/compiler_memreport.cpp` covers summary arithmetic and contributor
  merge/truncation.
- `test/test_memreport.py` (run by `tools/sync_check.py`) covers the
  `tools/memreport.py` gate contracts; see [memreport-tool.md](memreport-tool.md).
