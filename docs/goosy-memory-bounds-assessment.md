# Memory bound analysis and OOM handling — assessment

**Author:** Simon Zheng

**Status:** Phase 1 (compile-time memory report: `--memory-report[=verbose]` /
`--memory-json` schema version 2) and Phase 2 (opt-in runtime watermarks:
`-DGS_STACK_WATERMARK=1` text or `-DGS_STACK_WATERMARK_JSON=1` JSON, or
`--mem-profile[=json]`) are implemented as opt-in tooling, together with the
M-MEM-2 budget workflow (`tools/memreport.py`, `docs/memreport-tool.md`); Phase
3 (enforcement/bounded mode) remains Proposed / research. The default memory model, default code generation, ABI,
and failure semantics are unchanged. Classification is strict three-state:
`bounded` (statically proven finite bound), `unknown` (analysis cannot prove a
bound from available input/runtime/contract information), and `unbounded`
(the construct permits growth with no static upper bound). See
[`goosy-memory-report-schema.md`](goosy-memory-report-schema.md) for schema
v2 field/unit/null rules, compatibility policy, and exact `M(t)` /
`region_high_watermark` / `program_peak_live_memory` definitions.

Related: [`goosy-design-boundaries.md`](goosy-design-boundaries.md) (domain
boundaries), [`goosy-roadmap.md`](goosy-roadmap.md) (admission rules and
invariants), [`goose_spec.md`](goose_spec.md) §1.2/§1.3/§10.3/§10.4,
[`implementation.md`](implementation.md) (data-stack runtime), and
[`goosy-memory-report-schema.md`](goosy-memory-report-schema.md).

## 1. The three bounds must be kept separate

| Bound | Question | Current status |
|---|---|---|
| **Structural bound** | How many independent data stacks can be live at once? | **Statically computed** from lifetime/reuse (`N`, `--stacks`, `GS_MAX_STACKS`; exceeding `GS_MAX_STACKS` is a compile error). |
| **Capacity bound** | How many bytes can each data stack grow to? | **Not generally provable.** Fixed and limited arrays (`T[..N]`) have compile-time capacities; growable arrays depend on input, loops, recursion, and dynamic control flow. |
| **Resource bound** | In one concrete run, how much physical memory can all stacks commit together? | **Runtime/platform dependent.** Address space is reserved per stack (default 2 GB, `--stack-reserve`, max 2^48 bytes); pages commit on demand; OS commit policy, concurrency, and actual inputs decide the peak. |

Goose's large virtual reservations are not committed physical memory. They
also are **not** a promise of bounded memory: when a guard page is reached or
the OS refuses a commit, the program aborts (the Windows commit-refusal path
reports out of memory). There is no recoverable allocation failure, and
`abortfree` does not cover running out of memory or stack. `trim_memory()` can
return unused complete pages after a peak, but it is not a quota or graceful
degradation mechanism. `GS_STACK_BUDGET` is a planning budget for the thread
cap derived from address space, not an enforced physical-memory limit.

The upstream Goose author has stated that the language relies on large address
space reservations and is **not meant to be bounded**; Goosy's invariants
(no heap, no default runtime checks, no ABI change) preserve that model.

## 2. Why a general static peak estimate is hard

- **Input dependence.** `for x in input { result.push(...); }` has a finite
  bound only if the input or element growth is bounded. With unbounded input,
  the code can be fixed while no finite bound exists.
- **Path correlation.** Summing each stack's maximum over all execution paths
  yields a safe conservative upper bound, not the exact peak: different
  stacks may peak on different paths or at different times.
- **Runtime-state dependence.** Mutable values, call results, concurrency, and
  runtime-selected worker counts change the set of live stacks.
- **Undecidability.** Exact resource bounds for arbitrary programs are not
  decidable in general; a useful implementation must be a conservative,
  explicitly partial analysis that reports `unknown`/`unbounded` with reasons
  rather than a false guarantee.
- **Observation vs. peak.** A per-stack historical high-water sum
  `sum_i max_t(top_i(t) - base_i)` can exceed the simultaneous peak. The
  actual instantaneous total is `M(t) = sum_i (top_i(t) - base_i)` (including
  every thread program's stacks), and the peak is `max_t M(t)`.

## 3. What can be computed today, and what a useful layer could add

A memory-budget layer should **not** allocate memory or change the core memory
model. It should answer: how many virtual regions exist, what can commit, what
drives the peak, which inputs make a bound disappear, and whether a program is
provably bounded under stated conditions.

### Phase 1 (implemented, opt-in): compile-time memory report

The compiler report (no codegen/ABI change) now uses strict three states:

- **bounded** with a constant capacity (fixed-size values and statically
  capacity-limited `T[..k]` arrays), with the maximum retained over sequential
  reuse of one slot and separate slot bounds summed for simultaneously live
  call-offset stacks;
- **unknown** where the analysis cannot prove a bound from available
  input/runtime/contract information (variable-length `T[]`, runtime-capacity
  `T[..]`, bytes temporaries, unclassified uses);
- **unbounded** where the construct permits growth with no static upper bound
  (growable `T[>..]`/`T[>..<]`, resizable values, reusable-pool freelists).

It reuses existing stack assignment data and constant/low-level stack slot
types. The value is honest explicitness: `unknown` or `unbounded` is not a
claim that the program will run out of memory, and `unknown` is distinct from a
construct that explicitly permits unbounded growth. Schema version 2, byte
units, null rules, compatibility policy, and per-stack/dedicated/total merge
rules are in [`goosy-memory-report-schema.md`](goosy-memory-report-schema.md).
Example output shape:

```text
Memory Analysis
===============
Data stacks:
  Stack 0: unbounded (growable array driven by unrestricted input)
  Stack 1: <= 16 MB
  Stack 2: <= 4 MB
Native stack: <= 2 MB
Static data: 256 KB
Total: Unbounded
```

No new syntax is required. The report is opt-in tooling and tests can pin its
classification.

### Phase 2 (implemented, opt-in): runtime watermark/peak observation

Reuse the existing bump pointers to record per-region
`region_high_watermark` and the simultaneous total
`M(t)`/`program_peak_live_memory = max_t M(t)` across active thread programs.
`M(t)` sums `U_r(t) = max(0, top_r(t) - base_r)` over currently live regions;
a finished worker (normal exit or contained abort) is removed from `M(t)`;
within one thread program high-water persists across sequential scope reuse
and resets when a new thread program registers its regions. Both text
(`GS_STACK_WATERMARK=1`) and machine-readable JSON
(`GS_STACK_WATERMARK_JSON=1`) are opt-in, off by default; default generated C
and ABI are byte-identical. Some hooks already exist (`--stacks`,
`-DGS_STACK_STATS=1`, `trim_memory`); this remains observation/diagnostics,
never a worst-case proof or enforcement. Exact definitions are in
[`goosy-memory-report-schema.md`](goosy-memory-report-schema.md). Static
report/runtime watermark cross-validation fixtures now check bounded observed
high-water and program peak against static bounds where available.

### Phase 3 (defer until phases 1–2 prove useful): optional bounded mode

Only an **explicitly opt-in execution mode/target** should enforce a supplied
budget, checking at page/chunk allocation granularity rather than every push,
and returning/reporting a resource failure instead of silently exceeding the
budget. This is a different failure semantics and codegen mode; it must not be
the default and needs a separate design note and admission review against the
invariants. It is closer to an embedded/WASM deployment option than to a core
Goosy language feature.

### Longer research: input constraints and resource complexity

A later question is whether Goosy can derive a resource-need function
`M = f(input size, control paths, concurrency)` from structure and lifetime
information, or let callers supply input constraints that turn `unbounded`
entries into concrete conservative budgets. This is research, not a near-term
milestone; start with single-data-structure max-space analysis combined with
stack reuse.

## 4. Recommendation for the next version

- **Yes, as an opt-in compiler/tooling track:** compile-time memory report
  (Phase 1) plus opt-in runtime watermarks/peak reporting (Phase 2). They add
  real diagnostic value, align with existing `--stacks`/`trim_memory`/stack
  assignment, and can be implemented without touching default codegen,
  ABI, or the memory model. Phase 1, Phase 2 and the M-MEM-2 budget tool are
  now implemented; M-MEM-3 (bounded execution mode) remains design-gated.
- **No, not as a core default goal yet:** recoverable OOM handling and
  guaranteed bounded memory for all programs. They conflict with the
  no-capacity-check bump model, abort semantics, and zero-runtime-cost default;
  they are also not decidable as a general static promise. Keep them out of the
  default mode and revisit only through the opt-in bounded mode above.
- **Do not:** introduce a heap/allocator to solve this, encode memory budgets as
  a general `uses`/effect-row language feature now, or let the target report
  depend on a second semantic interpretation of capability/refinement facts.
- **Admission framing:** "Goosy does not promise every program is bounded; it
  helps identify, prove, and report when and under which conditions a program
  is bounded." That is a stronger, more honest capability than a blanket
  memory-limit feature.

## 5. Differentiation goals and implementation arrangement

The differentiating value for Goosy is not "memory safety" in general — Goose,
Rust, and others already provide strong memory safety. It is **memory
structure that the compiler knows and can report honestly, paired with
optional observation of what actually happened**, without changing the
no-heap data-stack model or adding default runtime cost. Ordinary programs stay
on the existing bump-pointer fast path; resource-sensitive users can opt into
a proof/observation workflow.

| Track | Status | Scope | Why it matters for Goosy |
|---|---|---|---|
| **M-MEM-1 — Compile-time report + opt-in runtime watermarks** | **Implemented (M1 identity/attribution/snapshot APIs included)** | `--memory-report[=verbose]`, `--memory-json` (schema v2), `--mem-profile[=json]`, `-DGS_STACK_WATERMARK=1` / `-DGS_STACK_WATERMARK_JSON=1`. Structural `N`, reservation configuration, strict `bounded`/`unknown`/`unbounded` classification with reasons; stable `buildId` shared by static and runtime records; fine region identity (`slotId`, `kind`/`regionKind`, `owner`); per-slot `contributors`; per-region high-water and simultaneous `M(t)`/`program_peak_live_memory` with saturating totals/`overflowed`; `gs_wm_snapshot_stream`, `gs_wm_reset_high`, `GS_WM_NO_EXIT_REPORT`; static-dynamic cross-validation fixtures and default-output byte baseline. Default C/ABI unchanged. | No other mainstream target exposes this combination directly from a statically assigned stack structure. It turns Goose's structural bound into an honest partial capacity/peak report instead of a false promise. |
| **M-MEM-2 — Profile and budget workflow tooling** | **Implemented (v1)** | `tools/memreport.py` (`static`/`run`/`check`) correlates static `--memory-json` v2 with runtime watermark records against a validated `budget-plan.json` v1, gates unknown/unbounded/static bounds/slot budgets/data-stack totals, verifies `buildId`, region identity and observed high-water <= static bound, and enforces exit codes `0/1/2/3`; self-tested by `test/test_memreport.py` in `tools/sync_check.py`. `nativeStackBytes` is honestly reported unverifiable in v1 (native SU analysis pending). Tooling only; no compiler semantics change or default hooks. | Completes the proof/observation loop for CI, capacity planning, embedded/WASM preparation, and regression detection. It makes Goosy's structural stack knowledge actionable without pretending the analysis is complete. |
| **M-MEM-3 — Opt-in bounded execution mode** | **Proposed / design-gated** | A separate execution mode/target that enforces a supplied budget at page/chunk granularity and reports a distinct resource failure instead of silently exceeding the budget. Never the default; requires a design note and admission review. | This would give Goosy a bounded *runtime* variant for embedded/WASM/quota-sensitive deployments, while preserving the zero-runtime-cost default. Revisit after M-MEM-2 proves the workflow is useful. |
| **Research — input constraints and resource complexity** | **Long-term research** | Caller-supplied input constraints that turn `unknown` entries into concrete conservative budgets; symbolic `M = f(input size, control paths, concurrency)` analysis over stack reuse. | Could become a genuinely unique static-analysis capability, but general resource bounds are undecidable; start with single-data-structure symbolic bounds only after M-MEM-2 evidence. |

Explicitly **not** arranged as core goals:

- recoverable OOM or mandatory budget enforcement in the default memory model
  (conflicts with bump-pointer growth, abort semantics, and zero-runtime-cost);
- memory budgets as `uses`/effect-row language syntax (conflates authority with
  resources and promises more than the compiler can prove);
- a heap/allocator, GC, or runtime quota layer as a way to obtain boundedness.

## 6. Evidence needed if this becomes a design note/milestone

- Positive/negative fixtures covering fixed arrays, limited arrays,
  growable arrays driven by bounded vs. unrestricted inputs, recursion,
  workers, and `trim_memory` interactions.
- A classification report with stable format and reasons; tests that an
  `unbounded` reason is not misreported as a proof.
- Optional profiling mode checked to add no overhead/state when disabled.
- If bounded mode is proposed later: exact failure semantics, check
  granularity/cost, wasm/native differences, and a demonstration that default
  codegen remains byte-identical.
