# Goosy capability system semantics and research synthesis

**Author:** Simon Zheng

**Status:** Living design document (synthesizes the capability-system research notes)

This document folds the capability/context/effect research into one place
and records the resulting development plan. It complements the milestone
notes [`goosy-m1-design.md`](goosy-m1-design.md),
[`goosy-m2-design.md`](goosy-m2-design.md),
[`goosy-m3-design.md`](goosy-m3-design.md),
[`goosy-m4-design.md`](goosy-m4-design.md), and
[`goosy-m5-design.md`](goosy-m5-design.md).

## 1. Core model: four semantic roles

A capability is not a runtime object. It has four distinct static roles:

| Role | Form | Meaning |
|---|---|---|
| **Declaration** | `cap Clock { fn now() -> u64; }` | Names an interface and its operations. |
| **Requirement** | `uses Clock` / `fn(...) uses Clock -> T` | Declares which interfaces the body or function value needs. |
| **Provision** | `provide Clock = SystemClock` (header) / `provide { Clock = SystemClock } { ... }` (local block) | In a lexical scope, resolves an interface name to an implementation namespace. |
| **Context** | active provisions in lexical scope | The set of available provisions against which requirements are checked. |

The central rule is:

```text
Requirement(fn) ⊆ Available(Context)
```

plus implementation compatibility: a provision target must expose every
declared operation with a compatible signature and refinement contract.

`provide` is a **static lexical context rewrite** (`Context + Binding →
Context'`), not a runtime DI container:

1. an inner binding shadows an outer binding for the same capability;
2. two bindings for the same capability in one scope are an error, not a
   last-wins merge;
3. bundles expand explicitly, never implicitly merging duplicate providers;
4. bindings end at the closing brace;
5. after elaboration, calls are direct calls to the selected implementation;
   no capability dictionary, vtable, or dispatch table is retained.

### Terminology

Source syntax stays unchanged, but the documentation uses these terms
consistently so capability requirements do not get confused with effects:

| Form / output | Term |
|---|---|
| `cap Clock` | **Capability Declaration** |
| `uses Clock` | **Capability Requirement** |
| `provide Clock = SystemClock` | **Capability Provision** |
| `cap Io = { Clock, Fs };` | **Capability Bundle** |
| `uses F` | **Parameterized Capability Requirement** |
| `--claims` runtime behavior (`prints`, threads, C calls) | **Runtime Effect Claims** |

## 2. Capability vs Effect vs Constraint vs Provenance

These dimensions must not be conflated:

| Dimension | Question | Example |
|---|---|---|
| Capability | What am I allowed to use? | `Fs` |
| Effect | What computational effects may occur? | IO, non-determinism, failure |
| Constraint | What condition must hold? | `Port` refinement predicate |
| Provenance | Why is this capability/fact available? | `Repository -> Database -> Postgres` |

Having `Fs` capability does not mean a function performs IO, and performing
IO may happen without a particular capability. Therefore `uses` is a
**capability requirement**, not an effect row. A real effect-row system needs
its own semantics and is tracked separately (research stage M9/M8 in older
notes).

## 3. Implemented capability-system pieces

### M0–M4 baseline

- `cap` declarations, `uses` requirements, `provide` redirection;
- scalar refinements (`type T = Base where ...`);
- explicit function-value handles and effect parameters `uses F`;
- local lexical `provide` blocks, operation conformance, claims-integrated
  audit, actionable diagnostics;
- named capability bundles (`cap Io = { Clock, Fs };`) and bundle provision;
- capability interfaces with explicit operation signatures and default /
  provider conformance.

### M5: contextual contracts (implemented)

1. **Contextual function bounds.** Goosy function values are compile-time
   entities (generic arguments/blocks), not storable runtime values, so
   `uses` on a function type is realized on a generic function bound:

   | Concept | Current status |
   |---|---|
   | Ordinary function declaration `uses` | Implemented |
   | Generic function-value `uses F` propagation | Implemented |
   | Generic function parameter capability upper bound | Implemented |
   | Block function-value capability propagation | Implemented |
   | Storable function type carrying `uses` | Not part of this model |
   | Free capability-set variables | Not implemented (frozen) |
   | General Effect Row polymorphism | Not implemented (frozen) |

   The new guarantee of `F: fn(...) uses Clock -> R` is the capability
   upper bound, not a complete function-type subtype system. Goose's existing
   `fn(...)` parameter/result shape remains documentation; bound capability
   names are checked against the instantiated function value (named function,
   overload set, or block literal).

   ```goose
   fn apply<F: fn() uses Clock -> u64>() uses F -> u64 {
       return F();
   }
   ```

   The bound is a capability upper bound. At instantiation, the actual
   function value's effective capabilities must be a subset of the bound;
   `uses F` still carries the actual capabilities polymorphically
   (`pure` callers need nothing for a pure handle, effectful callers require
   the handle's capabilities). `fn` signature bounds remain shape
   documentation in Goose; capability bound enforcement is new.

2. **Capability contract refinement.** Refined scalar types in capability
   interface operation parameters and returns are part of the contract:
   `provide` targets and default implementations must match the refinement
   alias, not just the base scalar. Calls through the redirected/default
   implementation retain the normal refinement checks. This is deliberately
   conservative (matching refinement contracts) rather than claiming a
   general SMT implication prover.

3. **Lexical Provision Boundary.** A provision affects capability references
   resolved within its lexical scope. It does **not** retroactively rewrite
   independently resolved function bodies. Concretely:
   - direct `Clock::now()` in a local `provide` block is redirected;
   - a nested function declared inside that block inherits the binding;
   - a top-level helper called from inside the block keeps its original
     binding;
   - after the block ends the outer binding is restored.
   This is the static lexical rule, not dynamic scoping or runtime DI.
   Covered by `test/typing/goosy_lexical_boundary.goose`.

4. **Capability Bundle normalization.** Bundle members are a finite set:
   nested bundles are flattened, duplicate members are normalized away, and
   cycles are rejected. `{ A, B, C }`, `{ C, A, BC }` (where `BC = {B,C}`)
   and `{ A, BC }` normalize to the same capability set; requirement ⊆
   available context is checked on normalized sets. Covered by
   `test/typing/goosy_bundle_normalization.goose`.

5. **Refinement trust boundary.** Refined types remain compile-time
   constant checks. A refinement alias in an interface contract is a
   **trusted static contract**, not a runtime proof:

   | Value source | Verified refinement? |
   |---|---|
   | Compile-time constant satisfying predicate | Yes |
   | Compile-time constant violating predicate | Rejected |
   | Runtime input through an explicit validation mechanism | Only according to that mechanism |
   | Unchecked runtime input | No; ordinary type accepted without runtime trap |
   | Capability implementation return value | Per contract assertion/trusted boundary |

   `test/typing/goosy_refine_trust_boundary.goose` demonstrates that a
   non-constant runtime `-1` returned from an implementation declared as
   `PositiveInt` is accepted (no runtime `.check`/trap). The provider must be
   trusted or externally validated; refinement does not prove arbitrary
   runtime values. Conformance matching refinement aliases keeps interfaces
   and providers consistent, but does not add an SMT/runtime verifier.

6. **Static safety properties already covered:** local scope isolation,
   duplicate binding rejection, bundle cycle detection, capability bundle and
   interface conformance, contextual-bound checks, and direct call lowering
   with zero runtime capability representation.

## 4. Contracted plan: validation and admission-gated backlog

After M5 the roadmap is intentionally contracted. The goal is a small,
orthogonal Capability System, not a large context type system. The guiding
principle is **Minimal Semantic Surface, Maximum Composability**: only
semantics that cannot be expressed by composing existing features and that
has a real repeated use case become new language features. Syntax sugar,
compile-time expansion, static analysis, and tooling are preferred; compiler
internal analysis is not a user-visible language feature.

The immediate next deliverable is **validation** of the existing core
(`cap`/`uses`/`provide` + function-type `uses` / contextual bounds +
refined interface contracts) on higher-order callbacks, trailing block
function values, generic forwarding, and local capability replacement. M5
already found and fixed one real gap here: block function values now
participate in `uses F` expansion, contextual bounds, and local `provide`
redirects.

Feature admission rule for every future candidate:

1. Inexpressibility — existing constructs cannot express it;
2. Necessity — a real repeated use case;
3. Orthogonality — no overlapping responsibility;
4. Reducibility — compile-time expansion/sugar cannot do it;
5. Cost reasonableness — the checking/diagnostic/maintenance cost is worth it;
6. Semantic Preservation — existing programs keep their semantics and existing
   constructs are not reinterpreted in place.

Keep the four semantic dimensions distinct: Capability (authority), Effect
(runtime behavior), Constraint (value contracts), and Provenance (derivation).
See [`goosy-compiler-tech-selection.md`](goosy-compiler-tech-selection.md).

Candidate classification:

| Class | Items |
|---|---|
| **Core semantics (kept)** | `cap`, `uses`, `provide`, function-type `uses` / contextual bounds, static resolution and erasure. |
| **Sugar / compile-time expansion** | Capability bundles and bundle `provide` (implemented); future union/alias shorthand; projection/forwarding written as ordinary capability interfaces first. |
| **Compiler-internal analysis (not language features)** | Capability IR, call/capability graph, provenance, resolution-cycle detection, interface compatibility checks, static specialization. Add only when driven by real diagnostics (initially missing-capability call-path explanation if needed). |
| **Frozen / deferred** | Free effect-row variables, effect-row polymorphism, implicit capability search, general constraint language, full typeclass/trait/derive, runtime algebraic handlers, type-level capability computation, full capture checking, general capability-set constraint solver, global inference. |

Capability graph/provenance and binding escape safety are not separate
language projects. Static `provide`, function-type `uses`, and the absence of
runtime capability handles already give the safety model; compiler analyses
derive diagnostics from existing call data when a concrete need appears.

### Explicit design constraints

- Capability requirements are explicit at public boundaries; no implicit
  Scala-style `given` search and no runtime dictionary.
- `provide` is lexical static rewriting, not a runtime DI/layer container.
- Refinement predicates on non-constant runtime values do not become proof
  facts; contract refinements stay conservative.
- Capability algebra stays finite and normalized; set difference is not the
  same as operation projection and is not conflated with it.
- Escape safety is about unresolved runtime binding dependencies, not a blanket
  ban on function values leaving a lexical scope. Because Goosy resolves
  capability targets statically and does not create runtime capability
  handles, the current model has no runtime binding object to escape; M6 adds
  explicit tests and provenance visibility for this invariant.
- Every new feature keeps compile-time metadata erasure: no runtime dictionary,
  vtable, dispatch table, handler frame, or ABI change.

## 4.1 Realizing M6–M10 on the current curated feature set

Even though M6–M10 are no longer scheduled as separate language-feature
projects, their goals remain important. The curated feature set
(`cap` / `uses` / `provide` + interfaces + capability bundles + contextual bounds)
already provides a realization path for each. The runnable example is
`samples/46_goosy_capability_patterns.goose`.

### Package/library-level realizations

Two opt-in package/library pieces implement part of these goals outside the
language core:

- **`packages/capkit/` (blessed Goose package, `import capkit;`):** fixed-capacity runtime
  capability/effect trace (`record`, `reset_audit`, `count`, `report`),
  deterministic test clock (`set_test_clock`, `advance_test_clock`,
  `test_clock_now`), Fs mock state (`fs_write/fs_read/fs_writes`), Env mock
  state (`env_set/env_get/env_sets/env_gets`) and Stdio capture
  (`stdio_write/stdio_count/stdio_output`). Mock capability implementations
  call `capkit::record(...)` for runtime provenance in addition to the
  compile-time `--claims` audit. Demonstrated by
  `samples/47_goosy_capkit_trace.goose` and
  `samples/48_goosy_capkit_mocks.goose` (one `MockBundle` implementing a
  build-variant capability bundle with overloaded `write` operations).
- **`tools/capaudit.py` (external Python library/CLI):** normalized
  capability-surface snapshot/diff, `graph` (text/JSON/DOT), `unused`
  conservative warnings, `explain` provenance paths, and `interface-hash`
  over `goosy check --claims-json`. The claims report now includes a
  capabilities catalog (kind, flattened bundle members, interface operation
  signatures/refinements), so interface hashes are computed from normalized
  semantic data. `diff` compares functions, modules, capability surface and
  interface hashes even when the program still compiles. This is the
  Capability Audit Baseline + M6/M7/M10 tooling prototype without a new
  `goosy` subcommand.
- **`tools/cap_props.py` (property/composition test runner):** generates
  temporary programs and checks monotonicity/availability, lexical provision
  boundary, bundle normalization equivalence, generic forwarding for pure and
  effectful handles, and erasure equivalence.

### M6 — Capability Graph and Provenance

**Method:** compiler-internal analysis, not new syntax; external snapshot/diff
prototype lives in `tools/capaudit.py`; runtime tracing helpers live in
`packages/capkit/`.

The compiler already records `uses`, `provide`, capability calls and
redirection sites (`CapAuditCall`, `CapAuditRedirect`), and the existing
`--claims` / `--claims-json` report exposes them per function. A graph can be
derived from those records plus the resolved call graph without adding any
Goosy keyword or runtime object.

Practical examples on the current feature set:

```bash
./build/goosy check --claims samples/46_goosy_capability_patterns.goose
./build/goosy check --claims-json samples/46_goosy_capability_patterns.goose
```

The text report shows `uses decl` (source declaration, when bundle expansion
differs), `uses` (expanded requirement), `provide` (provision target),
`cap call ... at file:line`, and `cap op ...` lines; JSON carries `uses`,
optional `usesDeclared`, `provides`, `capabilityCalls`, and
`capabilityRedirects`. This distinguishes Source Declaration, Expanded
Requirement, and Resolved Target. `wider uses Full` expands to `Clock, Fs, Ext`, and
`cap call save requires Clock/Fs` is visible, which is exactly the raw data a
future provenance chain or unused-capability warning needs. Missing-capability
errors already carry the caller name and an exact repair suggestion; graph
reachability can enrich that diagnostic later in the compiler without adding
a language feature.

### M7 — Capability Algebra and Projection

**Method:** bundle expansion is syntax sugar; projection/adaptation is an
ordinary capability interface forwarding to another capability.

Union/alias/subset already work through named capability bundles:

```goose
cap Clock;
cap Fs;
cap Io = { Clock, Fs };
cap Ext;
cap Full = { Io, Ext };        // nested union / alias

fn save(v: u64) uses Io -> u64 { ... }
fn wider() uses Full -> u64 { return save(1); } // Full ⊇ Io, accepted
```

Projection is expressed without a new `Fs[read]` operator: define a smaller
interface and forward its operation to the full capability. Dependencies stay
visible statically:

```goose
cap ReadOnlyFs { fn read(v: u64) -> u64; }
fn ReadOnlyFs::read(v: u64) uses Fs -> u64 { return Fs::read(v); }
fn use_ro(v: u64) uses ReadOnlyFs, Fs -> u64 { return ReadOnlyFs::read(v); }
```

A replacement provider can be provided locally:

```goose
provide { ReadOnlyFs = MemReadOnlyFs } {
    let mock = ReadOnlyFs::read(5); // static redirect to MemReadOnlyFs::read
}
```

Because `provide` is lexical static resolution, an adapter never creates a
runtime wrapper: its generated code is a direct call to the forwarding
function. Interface evolution compatibility is an ordinary compiler check
against the declared interface signatures and refinement contracts (already
implemented for missing/incompatible operations); no new compatibility syntax
is required. If common algebra operations become repetitive, they can be
added later as pure compile-time sugar, not as a new type-system kind.

### M8 — Conservative Capability Inference

**Method:** explicit public contracts plus compiler diagnostics; optional
internal inference later.

The current rule stays explicit at boundaries. Private/local helpers can be
kept small and explicit, and `--claims` shows the effective `uses` of each
function (`wider` above is reported as `uses Clock, Fs, Ext`, although the
source says `Full`). A future compiler-internal suggestion/inference pass can
propose missing `uses` from the same audit/call graph, while public functions
continue to require explicit declarations:

```goose
fn private_read() uses Clock -> u64 { return Clock::now(); }
fn public_read() uses Clock -> u64 { return private_read(); }
```

No inference syntax or implicit capability resolution is added; the current
`uses F` + contextual bounds already handle the polymorphic wrapper case
where repeating concrete capability lists would be most cumbersome.

### M9 — Effect System research

**Method:** keep the existing Goose observations separate from capability
requirements; use `--claims` for runtime effects and `uses` for authority.

```goose
fn save(v: u64) uses Io -> u64 {
    return Fs::write(v) + Clock::now();
}
```

- `uses Io` says *which interfaces this function is allowed to call*
  (capability requirement).
- `goosy check --claims` separately reports *runtime effects* such as
  `prints`, `uses thread queues`, `spawns or awaits threads`, `exits`, and
  `calls C code`, plus abort/check claims.
- `requires`/`ensures`/`abortfree` remain Goose's tools for value/abort
  properties; refinements remain scalar domain constraints.

Free effect-row variables and row polymorphism remain frozen until a separate
semantics note can define Effect Row independently of Capability Requirement.
Current approximations are explicit capability bundles and effect parameters
`uses F` with contextual bounds, both erased at compile time.

### M10 — Language ergonomics

**Method:** ordinary Goose features first; sugar only if repeated burden is
proven.

Candidate **Capability Alias** (`cap Clock = SystemClock`) is deliberately not
added as syntax; the forwarding-interface pattern is demonstrated by
`test/typing/goosy_capability_alias.goose` (`SystemClock` -> `Clock`), and
existing namespace/import naming can be reused. Candidate **Capability Audit
Baseline** is realized by `tools/capaudit.py` over stable claims JSON,
including `graph`, `explain`, `unused`, and `interface-hash`.

Build-variant sets use explicit bundles (`cap Test = { ... }; cap Prod =
{ Test };`) as shown by `samples/48_goosy_capkit_mocks.goose`, not a new
conditional capability type language. Interface evolution compatibility is a
checklist checked by the compiler against declared interface signatures and
refinement contracts; `interface-hash` lets external tools detect ABI/interface
changes between versions:

| Interface change | Effect on existing providers |
|---|---|
| Add operation with default implementation | Compatible unless provider is expected to satisfy it; compiler conformance checks target |
| Add operation without default implementation | Existing `provide` targets must add a compatible operation |
| Change parameter/return type | Must re-check; mismatch is rejected with expected/found detail |
| Tighten parameter refinement contract | Caller/precondition contract changes; implementation must match contract |
| Tighten return refinement contract | Implementation must provide stronger matching contract |
| Loosen return refinement | Existing callers may lose guarantee; re-check callers |

Only clearly decidable compatibility is checked; refinement implication/SMT is
not introduced.

Type-local extensions are ordinary UFCS functions with explicit `uses`:

```goose
struct Reader { fd: u64 }
fn twice(r: Reader) uses Fs -> u64 {
    return Fs::read(r.fd) + Fs::read(r.fd);
}
fn main() uses Io {
    let r = Reader { fd: 5 };
    print(r.twice(), "\n"); // UFCS, with Fs checked through uses
}
```

Build-variant capability sets are ordinary named bundles selected explicitly
(`cap Prod = { ... }; cap Test = { ... };`) rather than a new conditional-type
language; choosing a bundle/provider remains at the static boundary.
Interface stability metadata is compiler/tooling data derived from normalized
interface signatures and refinement contracts (no new syntax); the existing
`--claims-json` audit is the first observable surface for it.

## 5. Verification properties

From M5 onward, tests are organized around combination properties, not only
feature examples:

| Property | What it checks |
|---|---|
| Context Preservation | Requirements survive calls, callbacks, generic forwarding, and returned results. |
| Substitution | An implementation satisfying a capability contract can replace the interface target safely. |
| Composition | Nested/local `provide`, bundles, and interface composition produce the expected normalized capability set. |
| Scope Isolation | Inner `provide` and local bindings never leak outward. |
| Polymorphic Consistency | Generic/effect-parameter instantiation keeps the declared capability semantics. |
| Erasure Equivalence | For accepted programs, runtime observable behavior (outputs, effects order, errors, termination) matches the same program with capability targets resolved directly; generated C contains no capability runtime structures. |
| Diagnostic Stability | Missing/unused/cycle/incompatible diagnostics remain deterministic and actionable. |
| Monotonicity | For a fixed program and fixed interfaces, making more capabilities available does not invalidate capability availability checks that passed with fewer. |

Test layers:

- **Semantic fixtures**: accepted/rejected programs (existing
  `test/typing`, `test/errors`, `test/errors_tc`).
- **Composition/property tests**: `tools/cap_props.py` covers monotonicity,
  scope boundary, bundle normalization, generic forwarding, and erasure
  equivalence.
- **Erased-output tests**: sample outputs and claims text/JSON golden checks.

### Cross-feature composition validation (new features × Goose features)

| Combination | Checked behavior | Evidence |
|---|---|---|
| Capabilities × coroutines | `coro fn ... uses` and frame/resume check the capability at the enclosing caller; pure caller rejected | `goosy_coro_capability.goose`, `goosy_coro_capability_missing.goose`, `cap_props.py` |
| Capabilities × threads | `thread_spawn(worker)` checks the worker's `uses` at the spawn site; pure spawn rejected (fixed gap) | `goosy_thread_capability.goose`, `goosy_thread_capability_missing.goose`, `cap_props.py` |
| Capabilities × linear handles | linear parameter consumption and capability checks compose on the same path | `goosy_linear_capability.goose`, `goosy_linear_capability_missing.goose` |
| Capabilities × extern/FFI | `extern fn ... uses` declares authority; callers are checked, missing capability rejected | `goosy_extern_capability_missing.goose` |
| Capabilities × defer | capability calls in `defer` bodies follow the enclosing function's `uses` | `goosy_defer_capability.goose`, `goosy_defer_capability_missing.goose` |
| Capabilities × namespaces | multi-segment qualified names (`app::Clock::now`) work for declarations, calls, `uses` and `provide` | `goosy_namespaced_capability.goose`, `cap_props.py` |
| Capabilities × packages | a package can declare a capability/interface and implement qualified operations (`capmod::Clock::now`); imports preserve capability identity | `test/packages/pkg_capmod.goose` |
| Capabilities × block function values | trailing-block callbacks participate in `uses F`, contextual bounds and local `provide` | `goosy_contextual_block_values.goose` |
| Capabilities × generic forwarding | multi-layer generic forwarding preserves pure/effectful distinctions | `goosy_effect_polymorphism.goose`, `cap_props.py` |
| Capabilities × refinement | interface contract refinement and lexical/runtime trust boundary | `goosy_cap_refined_contract.goose`, `goosy_refine_trust_boundary.goose` |

This matrix is intentionally focused on the new capability/refinement
features crossed with Goose's other mechanisms; it is not a claim that every
future interaction with e.g. arbitrary C ABI packages or SIMD loop bodies is
exhaustively covered. New gaps found this way are fixed minimally and pinned
by fixtures.

## 6. Practical rules for users

- Declare capability interfaces for stable boundaries; use bare `cap` only for
  simple namespace-convention capabilities.
- Use `provide` at the lexical boundary where the implementation is chosen;
  do not expect a top-level helper declared outside the scope to be rewritten.
- Use named capability bundles for reusable requirement groups; use `provide Io =
  Impl` when one implementation namespace satisfies all members.
- Use `uses F` for effect-polymorphic generic handles; use contextual
  bounds `F: fn(...) uses ...` to restrict what may be passed.
- Keep runtime value validation in ordinary checks / `requires`; refinements
  and capability contract refinements are static contracts.

## 7. Related documents

- [`goosy.md`](goosy.md) — language reference
- [`goosy-roadmap.md`](goosy-roadmap.md) — milestones and status
- [`tutorial-capabilities-en.md`](tutorial-capabilities-en.md) /
  [`tutorial-capabilities-zh.md`](tutorial-capabilities-zh.md) — bilingual tutorial
- [`blog-goosy-beyond-goose-en.md`](blog-goosy-beyond-goose-en.md) /
  [`blog-goosy-beyond-goose.md`](blog-goosy-beyond-goose.md) — comparison blogs
- [`goosy-beyond-goose.md`](goosy-beyond-goose.md) — detailed comparison note
