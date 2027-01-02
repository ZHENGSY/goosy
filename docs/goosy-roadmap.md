# Goosy roadmap and milestones

**Author:** Simon Zheng

**Status date:** 2026-12-30

This document records what Goosy has shipped, what is committed next, and
what remains exploratory. It is a roadmap of **direction and acceptance
gates**, not a schedule of release dates. Goosy is maintained as a fork of
Goose, so upstream sync work and the zero-runtime-cost rule can change the
order of work; every change to the plan is recorded here rather than promised
in comments elsewhere.

## How commitments work

A milestone uses one of these states:

| State | Meaning |
|---|---|
| **Implemented** | In the tree with tests, docs, and verification commands. |
| **Committed** | We intend to build this milestone next, subject to the invariants below. Candidate items may be split or dropped if a design note shows they break an invariant; every change is recorded here. |
| **Under development** | Actively being implemented in the tree; not yet complete or verified. |
| **Proposed** | Worth exploring; requires a design note before it can become Committed. |
| **Deferred** | Intentionally not scheduled; may be revisited after a later milestone. |
| **Non-goal** | Outside Goosy's design envelope unless the project explicitly reconsiders an invariant. |

A milestone is only closed when its **exit criteria** are met. Passing a
hand-written example is not enough: every accepted language feature needs
positive fixtures, rejection fixtures with exact `// error:` markers,
dump/roundtrip and format coverage, documentation, and a sample or test that
exercises its interaction with existing features.

## Invariants

These are the promises that constrain every future feature:

1. **Zero runtime representation by default.** Compile-time contracts must
   not add a heap, change value layout, alter the ABI or calling convention,
   insert runtime checks, or emit dispatch tables, handler frames, or
   evidence dictionaries. A feature that needs runtime state or control flow
   belongs in Non-goals unless the project explicitly opens a separate
   opt-in design.
2. **Static and explicit over hidden magic.** Capability requirements stay
   declarative; refinements are checked only where the compiler can decide
   them. Hidden global replacement, implicit service search, and runtime
   traps are not part of the core model.
3. **Goose keeps its own verification strengths.** Goosy does not replace
   `requires`/`ensures`, claims, `checkfree`/`abortfree`, linear handles,
   `defer`, coroutines, or Goose's memory model. New features should compose
   with them, not create a parallel contract system.
4. **Low upstream conflict surface.** New syntax stays contextual where
   possible; implementation stays concentrated in the front-end hooks listed
   in [`goosy-sync.md`](goosy-sync.md). No unrelated Goose refactoring in
   feature commits.
5. **Backwards compatibility.** Existing valid Goose and Goosy programs keep
   compiling and generating the same C unless a documented feature explicitly
   changes diagnostics only.
6. **Evidence before status.** A feature moves to Implemented only after the
   build and the relevant fixtures, Blood comparison suites, and docs pass.

## M0 — Contracts baseline (Implemented)

The initial milestone established the front-end-only contract layer:

| Feature | Delivered form | Evidence |
|---|---|---|
| P0 — capabilities and `uses` | `cap Clock;`, `fn f() uses Clock`, call-site and instantiation checks | `test/typing/goosy_capabilities.goose`, `test/errors_tc/goosy_cap_*.goose`, `samples/36_goosy_contracts.goose` |
| P1 — scalar refinements | `type Month = u8 where ...;`, chained aliases, constant checks at all fit sites | `test/typing/goosy_refinements.goose`, `test/errors_tc/goosy_refine_*.goose`, `test/errors/goosy_refine_*.goose` |
| P2 — static provision | function-header `provide Cap = Impl`, lexical redirection, missing-op rejection | `test/typing/goosy_capabilities.goose`, `test/errors_tc/goosy_provide_*.goose`, `samples/44_blood_nested_layers.goose` |
| P3 — explicit handles | generic function-value handles with `uses` purity checks | `test/typing/goosy_explicit_handles.goose`, `test/errors_tc/goosy_cap_handle_missing_use.goose` |
| Documentation and comparisons | reference, comparison docs, bilingual blogs, Blood parity and example suites | `docs/goosy.md`, `docs/goosy-beyond-goose.md`, `test/blood-parity/run.sh` (18/18), `test/blood-examples/run.sh` (10/10) |

**Exit criteria met:** build succeeds; Goosy fixtures and rejection markers
pass; Blood parity and Blood 0.0.27 example comparisons pass; generated C
contains no capability or refinement runtime support.

## M1 — Capability clarity and ergonomics (Implemented)

**Goal:** make the existing capability model easier to scope, audit, and
diagnose without changing generated C or the runtime model.

Design note: [`goosy-m1-design.md`](goosy-m1-design.md).

Delivered scope:

1. **Local static provision scope — implemented.** `provide { Cap = Impl } { ... }`
   is a statement-level lexical scope; nested functions inherit the binding;
   resolution stays compile-time lexical redirection with no codegen change.
2. **Capability operation conformance — implemented.** Operations are the
   functions in a capability's namespace; every `provide` target must expose
   a compatible overload for each operation name even when uncalled.
   Overloads share one parametric operation name.
3. **Capability audit in the existing claims report — implemented.** The
   upstream `goosy check --claims` and `--claims-json` output includes
   optional `uses`, `provide`/`provides`, capability call, and redirect
   information. No separate report or CLI flag was added; existing claims
   golden outputs remain unchanged when no capability metadata is present.
4. **Actionable diagnostics — implemented.** Missing-capability errors
   include the exact repair suggestion; unknown capabilities include an
   edit-distance suggestion; conformance errors distinguish missing and
   incompatible operations.

Note: the upstream claims implementation (`--claims`, `--claims-json`,
`--claims-since`, and the `effects` report) was already part of the Goosy
baseline (`sync/goose-2026-12-30`, upstream `7c8d016b`), so this work extends
that implementation rather than introducing a parallel system.

**Exit criteria met:** design note; positive fixtures
(`goosy_local_provide.goose`) and rejection fixtures covering local scope,
conformance, suggestions, and duplicates; roundtrip/format verified; no
generated-C changes; documentation updated.

## M2 — Refinement leverage (Under development)

**Goal:** get more compile-time value from scalar refinements while keeping
them constant/proof-based and free of runtime traps.

Research and design note: [`goosy-m2-design.md`](goosy-m2-design.md).

Work status:

1. **Wider compile-time evaluation — implemented.** Immutable locals whose
   initializers the checker folds and constant expressions over them are now
   evaluated at fit sites; mutable values stay runtime values. Covered by
   `test/typing/goosy_refinement_constants.goose` and the local-let rejection
   fixtures.
2. **Refinement diagnostics — implemented.** Conservative numeric range and
   boolean truth-table analysis reports clearly unsatisfiable predicates as
   errors and non-narrowing/tautological predicates as warnings. Covered by
   `test/typing/goosy_refinement_diagnostics.goose` and the refinement
   rejection fixtures.
3. **Integration with Goose proof facts — deferred after design review.**
   Since non-constant values are accepted unchecked, treating a refined type
   as a runtime proof fact would be unsound without runtime checks or a full
   verifier. The soundness boundary is recorded in the M2 design note.
4. **Match/exhaustiveness hints — deferred.** No sound, cheap way to use
   constant-only predicates in existing base-scalar exhaustiveness checking
   without misleading diagnostics; left for a later design.

**Exit criteria:** a design note proving the feature stays front-end-only;
soundness review showing non-constant values are never rejected by accident;
fixtures for accepted/rejected constants and alias chains; docs updated.
Runtime `.check` helpers and runtime traps remain outside this milestone.

## M3 — Full effect polymorphism (Under development)

**Goal:** complete the deferred P3 direction if it can be expressed
statically and monomorphized without runtime evidence.

Design note: [`goosy-m3-design.md`](goosy-m3-design.md).

Delivered first slice:

1. **Effect parameters from generic function values — implemented.**
   `fn apply<F>() uses F` expands `F` to the capabilities of the function
   value bound to `F` at each instantiation, so pure callers need no
   capability and effectful callers require/provide the bound function's
   capabilities. Static `uses Clock, F` is the union; nested forwarding
   through multiple generic helpers works. Covered by
   `test/typing/goosy_effect_polymorphism.goose` and the effect-poly rejection
   fixtures.
2. **Static capability composition — implemented.** Lexical and local
   `provide` with multiple bindings compose capabilities at compile time, and
   named capability bundles (`cap Io = { Clock, Fs };`) expand recursively in `uses`
   or in one `provide` binding while checking every member's operation
   conformance. No layer objects, state, or cleanup lifecycle exist. Covered
   by `test/typing/goosy_effect_sets.goose` and effect-set rejection fixtures.

Remaining/deferred:

1. **Effect-set rows independent of generic function values.** Arbitrary row
   variables with explicit union/subset constraints and effect-polymorphic
   function types remain deferred.
2. **Full effect inference for generic templates.** Current templates remain
   explicit in `uses` and expand named effect parameters; no inferred hidden
   authority.
3. **Effect-aware multiple dispatch and coroutine effects.** Not implemented.
4. **Explicit and inferred boundary.** Keep explicit `uses` as the default
   contract; any inference must be explainable and must not hide authority.

## M4 — Capability interfaces and explicit operation contracts (Implemented)

**Goal:** make the operation surface of a capability explicit, with static
conformance against default implementations and provider namespaces, without
adding a runtime trait dictionary.

Design note: [`goosy-m4-design.md`](goosy-m4-design.md).

Delivered scope:

1. **Capability interfaces** — `cap Clock { fn now() -> u64; ... }` declares
   operation signatures explicitly; parameter names are optional
   documentation, overloads share one operation name, and multiple returns
   use parentheses.
2. **Interface-driven conformance** — `provide` checks targets against the
   declared interface (including uncalled operations); default implementations
   in the capability namespace must also match a declared operation. Bare
   `cap Clock;` keeps the namespace convention.
3. **Bundle composition** — interfaces and named capability bundles compose; a
   bundle `provide` runs interface conformance per member capability.
4. **Zero runtime representation** — no vtable, dictionary, dispatch table, or
   operation lookup is generated.

**Exit criteria met:** positive fixture `goosy_capability_interfaces.goose`,
rejection fixtures for missing/incompatible provider and default operation,
roundtrip and format checks, documentation updated, all existing Goosy and
Blood suites still pass.

## M5 — Contextual contracts: function bounds and refinement contracts (Implemented)

**Goal:** close the capability boundary at function-value types and
interface contracts while preserving compile-time erasure.

Design notes: [`goosy-m5-design.md`](goosy-m5-design.md) and
[`goosy-capability-system-spec.md`](goosy-capability-system-spec.md).

Delivered scope:

1. **Contextual function bounds** — `F: fn(...) uses Clock -> R` on a
   generic function parameter is a capability upper bound. At instantiation,
   the bound value's effective capabilities must be a subset of the bound;
   `uses F` still carries them polymorphically. Bound capabilities resolve
   in the declaring namespace and support capability bundles.
2. **Capability contract refinement** — refined scalar types in capability
   interface operation parameters and returns are part of the contract.
   Default implementations and `provide` targets must match the refinement
   contract (not only the base scalar); call sites retain normal refinement
   checks.
3. **Synthesis of the capability-system research** — Declaration /
   Requirement / Provision / Context roles, Capability vs Effect vs
   Constraint vs Provenance separation, static `provide` scope rules,
   verification properties, and the M6–M10 plan are documented in
   `goosy-capability-system-spec.md`.

**Exit criteria met:** contextual-bound and refined-contract positive and
rejection fixtures, sample `45_goosy_context_contracts.goose`, roundtrip and
format checks, all Goosy and Blood suites green.

## Next stage: validation and admission-gated backlog

The roadmap is deliberately contracted after M5. The goal is a small,
orthogonal Capability System, not a large context type system. The rule is:

> **Minimal Semantic Surface, Maximum Composability.**

Only semantics that cannot be expressed by composing existing features and
that has a real repeated use case should become a new language feature.
Everything else belongs in sugar, compile-time transformation, static
analysis, or tooling — and internal compiler analysis is not a language
feature.

### First: validate the existing core

Validation completed with the M5 fixtures and combination tests:

1. `cap` / `uses` / `provide` plus function-type `uses` (contextual bounds
   and refined interface contracts) cover higher-order callbacks,
   trailing-block function values, generic forwarding, and local capability
   replacement.
2. M5 validation found and fixed one real gap: block function values now
   participate in `uses F` expansion and contextual-bound checking, and
   blocks inside local `provide` scopes redirect correctly.
3. Combination tests now explicitly cover:
   - generic forwarding through multiple generic helpers;
   - block function values under `uses F`, contextual bounds and local
     `provide`;
   - lexical provision boundary (direct/nested redirected, external helper
     unchanged, outer restored);
   - capability-bundle flattening/normalization and cycles;
   - refinement trust boundary for non-constant runtime returns.
4. Library/tool realizations that do not need language features (see
   feature-set validation matrix in the capability specification):
   - `packages/capkit/` — blessed Goose package (`import capkit;`) for runtime capability trace,
     deterministic clock, and Fs/Env/Stdio mocks
     (`samples/47_goosy_capkit_trace.goose`,
     `samples/48_goosy_capkit_mocks.goose`);
   - `tools/capaudit.py` — claims-JSON capability surface snapshot/diff,
     graph (text/JSON/DOT), unused warnings, explain provenance and
     interface-hash;
   - `tools/cap_props.py` — monotonicity, scope isolation, bundle
     normalization, generic forwarding and erasure-equivalence property
     checks;
   - capability alias forwarding pattern (`goosy_capability_alias.goose`) and
     explicit build-variant bundles (`Test`/`Prod`) in sample 48;
   - cross-feature composition validation: coroutines, threads (`thread_spawn`
     capability check fixed), linear handles, extern/FFI, defer, namespaces
     (`app::Clock::now`) and package-declared capabilities
     (`test/packages/pkg_capmod.goose`); `tools/cap_props.py` now has 10
     passing property/composition checks.
5. If further composition cases fail, fix only the minimal missing semantics
   demonstrated by the failing case; do not pre-emptively add a subsystem.

### Feature admission rule

Every candidate feature must answer:

1. **Inexpressibility** — can existing constructs not express this need?
2. **Necessity** — is there a real, repeated use case, not only theory?
3. **Orthogonality** — does it overlap existing feature responsibilities?
4. **Reducibility** — can compile-time expansion or syntax sugar do it?
5. **Cost reasonableness** — is the new semantic worth its checking,
   diagnostics, maintenance, and compatibility cost?
6. **Semantic Preservation** — do existing programs keep their semantics,
   and are existing constructs not silently reinterpreted?

A feature that only saves a few lines is rejected unless repetition has
caused a significant practical burden.

### How M6–M10 are realized on the current feature set

M6–M10 remain valuable goals, but are realized through the curated core rather
than separate language-feature projects. Concrete examples and commands are in
[`goosy-capability-system-spec.md`](goosy-capability-system-spec.md#41-realizing-m6m10-on-the-current-curated-feature-set)
and the runnable `samples/46_goosy_capability_patterns.goose`:

- M6 graph/provenance: derive from existing `--claims-json` audit records and
  resolved call graph; no new syntax/runtime.
- M7 algebra/projection: bundle aliases/expansion and ordinary capability
  interfaces forwarding to another capability (`ReadOnlyFs` example).
- M8 inference: explicit public contracts + compiler diagnostics/suggestions;
  optional internal inference later, no implicit resolution.
- M9 effects: keep `uses` (authority) separate from `--claims` runtime
  `effects` and Goose abort/value contracts; free rows frozen.
- M10 ergonomics: ordinary UFCS functions with `uses`, explicit build-variant
  bundles, compiler-derived interface metadata.

### Compiler IR and DSL hosting (design / staged proposal)

New research notes propose a layered compiler representation and hosting
logic/probabilistic DSLs. The selected architecture (from the Grace comparison
and Nim-3-style layered IR proposal) is recorded in
[`goosy-compiler-tech-selection.md`](goosy-compiler-tech-selection.md), with
staged IR steps in [`goosy-ir-dsl-design.md`](goosy-ir-dsl-design.md):

- **Compiler-internal (not language syntax):** first P0.1
  [`goosy-compiler-semantic-contract.md`](goosy-compiler-semantic-contract.md)
  (cross-layer review gate), then Goosy HIR (= serializable frontend IR /
  Typed HIR), Goosy Core IR (= the Common IR / MIR-equivalent execution hub;
  capability resolution is erased into direct calls and semantic facts), and
  an optional C/backend lowering boundary (C remains baseline). Semantic
  Facts are a sidecar, not a second IR; there is no separate Grace-style MIR
  layer stacked on top of the existing IR/IL. The current implementation
  mapping audit (existing typed AST/FnSpec/optimizer/codegen vs missing
  HIR/Core IR/facts/hashes) is in the technical selection record.
- **Decision emphasis:** adopt typed facts, contract/interface hashing,
  query-graph incremental cache design, pass contracts, and property tests;
  reject/defer effect handlers, implicit capability search, trait systems,
  Copy/Affine/Must, macros/comptime, and a self-built native backend.
- **P0.2 vertical slice delivered:** `goosy check --hir-json` emits
  `goosy-hir-v0` HIR + Semantic Facts from the existing checkpoint without
  touching Optimizer/CodeGen; `tools/hir_check.py` verifies consistency with
  `--claims-json` over ordinary/generic/`uses`/`provide` plus bundle/
  refinement/function-value/FFI cases (`test/hir/p0_2_slice.goose`).
- **Package-level (working examples now):** `packages/logic/` (fixed arrays,
  binary relations, transitive closure) and `packages/prob/` (Bernoulli
  likelihood/posterior, normalization, weighted/Beta means), with samples 49
  and 50.
- **Tooling:** frontend IR schema aligns with existing dump/roundtrip, LSP,
  tree-sitter, `--claims-json` and `capaudit.py` (snapshot/diff/explain/
  interface-hash).
- Admission rule still applies: no macro system, type-level computation,
  incremental-compilation promise or runtime capability dictionary.

### Variant types and pattern matching (assessment)

The Variant Type / Pattern Matching proposal largely overlaps Goose's existing
closed `enum` + exhaustive `match`; details and admission-gated gaps are in
[`goosy-variant-patterns-assessment.md`](goosy-variant-patterns-assessment.md).
Existing syntax is demonstrated by `samples/51_goosy_variant_patterns.goose`.
Do not add duplicate `type = |` syntax. Nested/struct patterns and guards are
language-level candidates only if a repeated need passes the admission rule;
refinement-aware exhaustiveness stays deferred.

### Candidate classification (no committed new milestones)

| Class | Items |
|---|---|
| **Core semantics (kept)** | `cap`, `uses`, `provide`, function-type `uses` / contextual bounds, static resolution and erasure. |
| **Sugar / compile-time expansion** | Capability bundles (`cap Io = { ... }`), bundle `provide`, future bundle union/alias shorthand, projection/forwarding written as ordinary capability interfaces first. |
| **Compiler-internal analysis (not language features)** | Capability IR, call/capability graph, provenance, resolution-cycle detection, interface compatibility checks, static specialization/code dedup. Add only when driven by real diagnostics; initially missing-capability call-path explanation if needed. |
| **Frozen / deferred** | Free effect-row variables, effect polymorphism as rows, implicit capability search, general constraint language, full typeclass/trait/derive, runtime algebraic handlers, type-level capability computation, full capture checking, general capability-set algebra/constraint solver, global inference. |

Capability graph/provenance and escape safety are not separate language
projects. With static `provide`, function-type `uses`, and no runtime
capability handles, safety comes from function-type checking and static
resolution; compiler analyses derive diagnostics from existing call data when
a concrete diagnostic need appears.

### Feature and library candidate assessment

[`goosy-feature-candidates.md`](goosy-feature-candidates.md) evaluates what is
worth adding under the current memory model and feature-restraint rules. Its
current recommendation is to prioritize library/tooling realizations
(memory report/profiling, production capability wrappers, bounded containers,
validation boundary helpers, audit tooling) and keep new language features
admission-gated (nested/struct pattern sugar only with repeated evidence;
visibility upstream-aligned; row variables/handlers/runtime traps remain
frozen/non-goal).

### Memory bounds and resource predictability (Proposed)

Assessment note: [`goosy-memory-bounds-assessment.md`](goosy-memory-bounds-assessment.md).
Domain boundaries: [`goosy-design-boundaries.md`](goosy-design-boundaries.md)
and [`goosy-design-boundaries-zh.md`](goosy-design-boundaries-zh.md).

Goose computes the structural bound (how many data stacks can be live at
once) statically; capacity bounds and physical-memory bounds depend on input,
control flow, platform commit policy, and concurrency. Goosy does **not**
promise bounded memory for every program. The opt-in direction, in order, is:

1. **M-MEM-1 (Implemented, including M1 identity/attribution):** opt-in
   compile-time memory report (`--memory-report[=verbose]` / `--memory-json`
   schema v2) with strict `bounded`/`unknown`/`unbounded` classification and
   reasons, stable `buildId`, fine region identity (`slotId`, `kind`/`regionKind`,
   `owner`) and per-slot `contributors` (no codegen or ABI change when
   watermark is off), plus opt-in runtime watermark observation
   (`-DGS_STACK_WATERMARK=1` text / `-DGS_STACK_WATERMARK_JSON=1`, or
   `--mem-profile[=json]`) separating `region_high_watermark` from simultaneous
   `M(t)`/`program_peak_live_memory`, with streaming snapshots, reset APIs,
   saturating totals/`overflowed`, static-dynamic cross-validation fixtures and
   a default-output byte baseline. Off by default; schema and metric
   definitions are in [`goosy-memory-report-schema.md`](goosy-memory-report-schema.md).
2. **M-MEM-2 (Implemented, v1):** `tools/memreport.py` (`static`/`run`/`check`)
   correlates static reports with observed high-water/peak and gates a
   `budget-plan.json` v1 (unknown/unbounded gates, slot/data-stack budgets,
   build-id and region identity checks, `--max-concurrent-workers` contract);
   `nativeStackBytes` is explicitly unverifiable in v1. See
   [`memreport-tool.md`](memreport-tool.md). Tooling only; no default codegen
   hooks.
3. **M-MEM-3 (Proposed / design-gated):** only after M-MEM-2 proves useful, an
   opt-in bounded execution mode with budget checks at page/chunk granularity
   and distinct failure semantics (never the default).
4. **Research:** input constraints and symbolic resource complexity
   (`M = f(I, C, T)`), starting with single-data-structure bounds.

Recoverable OOM in the default mode, memory budgets as `uses`/effect-row
syntax, and a general static guarantee that every program is bounded are
**not** goals: they conflict with the bump-pointer no-capacity-check model,
abort semantics, and the zero-runtime-cost invariant.

## Deferred and non-goals

| Item | Status | Reason |
|---|---|---|
| Runtime algebraic-effect handlers, `perform`, `resume`, continuations, aborting handlers | **Non-goal** | Requires handler frames and control-flow capture; breaks the no-heap/static-erasure model. |
| Stateful Blood-style layer instances, dependency topo-sort, LIFO cleanup, DI containers | **Non-goal** | Requires runtime state and lifecycle; `provide` is deliberately lexical static resolution. |
| Runtime refinement traps, implicit `.check`, SMT solver integration | **Non-goal** for the core model | Would insert runtime checks or require a large proof engine; user code and Goose `requires` already provide runtime validation/proof boundaries. |
| `fails { E }`, `?`/`catch`, `errdefer` | **Deferred** | Goose already has `return ... from`, optional values, trailing `bool`, `defer`, and contracts; a separate design would be needed to avoid duplicating them. |
| `trait`/`impl`/`@derive` typeclass system | **Deferred** | Goose has generics, overloading, tag dispatch, UFCS, enums and match; a second polymorphism system would enlarge the fork and sync surface. |
| Ownership/borrow/region, arena, task-service, FFI capability ledger | **Non-goal** | Goose has its own data-stack memory model, threads/coroutines, and FFI boundary; porting Blood's system would change the foundation. |
| Runtime refinement traps matching Blood `Percent(101)` | **Non-goal** | Goosy deliberately rejects invalid constants at compile time instead. |
| Recoverable OOM and budget enforcement in the default memory model | **Non-goal** for the default mode | Data-stack growth is a bump with no capacity check; guard pages/commit refusal abort. Only an explicit opt-in bounded mode is a possible future design; see [`goosy-memory-bounds-assessment.md`](goosy-memory-bounds-assessment.md). |

## Reporting status

When a milestone starts, split it into tracked work items with explicit
acceptance tests and update this table. When it closes, replace candidates
with the shipped behavior and evidence. If an item is dropped, record the
reason under Deferred or Non-goals instead of silently removing it.

Related documents:

- [`goosy.md`](goosy.md) — syntax, checking rules, and current limits;
- [`goosy-capability-system-spec.md`](goosy-capability-system-spec.md) —
  capability semantics, research synthesis, and verification properties;
- [`goosy-beyond-goose.md`](goosy-beyond-goose.md) — what Goosy can enforce
  beyond Goose, with examples and trade-offs;
- [`goosy-sync.md`](goosy-sync.md) — upstream merge constraints and conflict map;
- [`../test/blood-parity/README.md`](../test/blood-parity/README.md) and
  [`../test/blood-examples/README.md`](../test/blood-examples/README.md) —
  the external comparison evidence that guards the contract model.
