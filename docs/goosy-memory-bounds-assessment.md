# Memory bound analysis and OOM handling — assessment

**Author:** Simon Zheng

**Status:** Phase 1 (compile-time memory report: `--memory-report` /
`--memory-json`) and Phase 2 (opt-in runtime watermarks:
`-DGS_STACK_WATERMARK=1`) are implemented as opt-in tooling; Phase 3
(enforcement/bounded mode) remains Proposed / research. The default memory
model, default code generation, ABI, and failure semantics are unchanged.
The classification is deliberately partial: bounded means a constant-size
fixed or statically limited value was proved for every recorded stack-slot
use; growable, runtime-capacity, dynamic and unclassified uses are
`unknown/unbounded` ("not statically proved").

Related: [`goosy-design-boundaries.md`](goosy-design-boundaries.md) (domain
boundaries), [`goosy-roadmap.md`](goosy-roadmap.md) (admission rules and
invariants), [`goose_spec.md`](goose_spec.md) §1.2/§1.3/§10.3/§10.4 and
[`implementation.md`](implementation.md) (data-stack runtime).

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

Add a compiler report (no codegen/ABI change) that classifies each data stack
as:

- **bounded** with a constant capacity (fixed/limited arrays and provable
  caps), or
- **unknown/unbounded** with a reason (unrestricted input growth, unbounded
  loop/recursion, dynamic capacity, etc.), and optionally a symbolic
  input-dependent formula where cheap and sound.

It should reuse existing stack assignment data, limited-array capacities, and
constant evaluation. Its value is honest explicitness:
`unbounded` means “no finite static bound is proved”, not “will OOM”.
Suggested output shape:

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

Reuse the existing bump pointers to record per-stack high-water marks and the
simultaneous total `M(t)`/`M_peak` across threads. Some hooks already exist
(`--stacks`, `-DGS_STACK_STATS=1` per-thread-program stack/region reporting,
`trim_memory`). Keep this **off by default** so the default zero-cost model is
unchanged; it is profiling/diagnostics, not enforcement.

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
  ABI, or the memory model. Mark them **Proposed** until a design note and
  fixture evidence exist.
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

## 5. Evidence needed if this becomes a design note/milestone

- Positive/negative fixtures covering fixed arrays, limited arrays,
  growable arrays driven by bounded vs. unrestricted inputs, recursion,
  workers, and `trim_memory` interactions.
- A classification report with stable format and reasons; tests that an
  `unbounded` reason is not misreported as a proof.
- Optional profiling mode checked to add no overhead/state when disabled.
- If bounded mode is proposed later: exact failure semantics, check
  granularity/cost, wasm/native differences, and a demonstration that default
  codegen remains byte-identical.
