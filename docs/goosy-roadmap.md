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
| P0 — capabilities and `uses` | `cap Clock;`, `fn f() uses { Clock }`, call-site and instantiation checks | `test/typing/goosy_capabilities.goose`, `test/errors_tc/goosy_cap_*.goose`, `samples/36_goosy_contracts.goose` |
| P1 — scalar refinements | `type Month = u8 where ...;`, chained aliases, constant checks at all fit sites | `test/typing/goosy_refinements.goose`, `test/errors_tc/goosy_refine_*.goose`, `test/errors/goosy_refine_*.goose` |
| P2 — static provision | function-body `provide { Cap = Impl }`, lexical redirection, missing-op rejection | `test/typing/goosy_capabilities.goose`, `test/errors_tc/goosy_provide_*.goose`, `samples/44_blood_nested_layers.goose` |
| P3 — explicit handles | generic function-value handles with `uses` purity checks | `test/typing/goosy_explicit_handles.goose`, `test/errors_tc/goosy_cap_handle_missing_use.goose` |
| Documentation and comparisons | reference, comparison docs, bilingual blogs, Blood parity and example suites | `docs/goosy.md`, `docs/goosy-beyond-goose.md`, `test/blood-parity/run.sh` (18/18), `test/blood-examples/run.sh` (10/10) |

**Exit criteria met:** build succeeds; Goosy fixtures and rejection markers
pass; Blood parity and Blood 0.0.27 example comparisons pass; generated C
contains no capability or refinement runtime support.

## M1 — Capability clarity and ergonomics (Committed next)

**Goal:** make the existing capability model easier to scope, audit, and
diagnose without changing generated C or the runtime model.

Candidate scope:

1. **Local static provision scope.** Allow `provide` to be introduced at a
   nested lexical scope (or a statement/block form), not only on a function
   header. The resolution rule stays compile-time lexical redirection; a
   nested function remains supported.
2. **Capability operation conformance.** Optionally declare or associate the
   operations a capability expects with the `cap` declaration, and verify at
   resolution time that a `provide` target exposes compatible operations even
   when no call is reached. Bare `cap Clock;` remains valid.
3. **Capability audit report.** A read-only compiler report (for example
   `goosy check --capabilities`) listing each function's `uses`, each
   capability-requiring call, and each `provide` resolution. It must work
   without C code generation.
4. **Actionable diagnostics.** Missing-capability errors suggest the exact
   capability to add to `uses` or to provide for the enclosing scope, while
   preserving the stable error substrings used by rejection fixtures.

**Exit criteria:** a design note for each accepted item; positive and
rejection fixtures; dump/roundtrip and formatter updates where syntax
changes; no generated-C differences for existing programs; docs and at least
one sample updated. Items that cannot meet these without touching the
runtime model are dropped or moved to Proposed.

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

## M3 — Full effect polymorphism (Strategic, Deferred)

**Goal:** complete the deferred P3 direction if it can be expressed
statically and monomorphized without runtime evidence.

Candidate scope:

1. **Effect-set structural polymorphism.** Generic effect parameters or rows
   with union/subset constraints, propagation through function values,
   overloads, and tag dispatch, and directional subtyping matching the
   existing `pure <: effectful` rule.
2. **Static capability composition.** Compile-time composition of provider
   namespaces (wrappers or multi-capability bindings) without layer objects,
   state, dependency scheduling, or cleanup lifecycle.
3. **Explicit and inferred boundary.** Keep explicit `uses` as the default
   contract; any inference must be explainable and must not hide authority.

Status is Deferred until a design note demonstrates that it stays within
the zero-runtime invariant and the upstream-sync surface. Explicit handle
patterns in P3 remain supported regardless of whether this milestone lands.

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

## Reporting status

When a milestone starts, split it into tracked work items with explicit
acceptance tests and update this table. When it closes, replace candidates
with the shipped behavior and evidence. If an item is dropped, record the
reason under Deferred or Non-goals instead of silently removing it.

Related documents:

- [`goosy.md`](goosy.md) — syntax, checking rules, and current limits;
- [`goosy-beyond-goose.md`](goosy-beyond-goose.md) — what Goosy can enforce
  beyond Goose, with examples and trade-offs;
- [`goosy-sync.md`](goosy-sync.md) — upstream merge constraints and conflict map;
- [`../test/blood-parity/README.md`](../test/blood-parity/README.md) and
  [`../test/blood-examples/README.md`](../test/blood-examples/README.md) —
  the external comparison evidence that guards the contract model.
