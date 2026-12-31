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
| **Requirement** | `uses { Clock }` / `fn(...) uses { Clock }` | Declares which interfaces the body or function value needs. |
| **Provision** | `provide { Clock = SystemClock }` | In a lexical scope, resolves an interface name to an implementation namespace. |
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
- explicit function-value handles and effect parameters `uses { F }`;
- local lexical `provide` blocks, operation conformance, claims-integrated
  audit, actionable diagnostics;
- named effect sets (`cap Io = { Clock, Fs };`) and bundle provision;
- capability interfaces with explicit operation signatures and default /
  provider conformance.

### M5: contextual contracts (implemented)

1. **Contextual function bounds.** Goosy function values are compile-time
   entities (generic arguments/blocks), not storable runtime values, so
   `uses` on a function type is realized on a generic function bound:

   ```goose
   fn apply<F: fn() -> u64 uses { Clock }>() -> u64 uses { F } {
       return F();
   }
   ```

   The bound is a capability upper bound. At instantiation, the actual
   function value's effective capabilities must be a subset of the bound;
   `uses { F }` still carries the actual capabilities polymorphically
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

3. **Static safety properties already covered:** local scope isolation,
   duplicate binding rejection, bundle cycle detection, effect-set and
   interface conformance, and direct call lowering with zero runtime
   capability representation.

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
participate in `uses { F }` expansion, contextual bounds, and local `provide`
redirects.

Feature admission rule for every future candidate:

1. Inexpressibility — existing constructs cannot express it;
2. Necessity — a real repeated use case;
3. Orthogonality — no overlapping responsibility;
4. Reducibility — compile-time expansion/sugar cannot do it;
5. Cost reasonableness — the checking/diagnostic/maintenance cost is worth it.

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
(`cap` / `uses` / `provide` + interfaces + effect sets + contextual bounds)
already provides a realization path for each. The runnable example is
`samples/46_goosy_capability_patterns.goose`.

### M6 — Capability Graph and Provenance

**Method:** compiler-internal analysis, not new syntax.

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

The text report shows `uses`, `cap call ... at file:line`, and `cap op ...`
lines; JSON carries `uses`, `provides`, `capabilityCalls`, and
`capabilityRedirects`. `wider uses { Full }` expands to `Clock, Fs, Ext`, and
`cap call save requires Clock/Fs` is visible, which is exactly the raw data a
future provenance chain or unused-capability warning needs. Missing-capability
errors already carry the caller name and an exact repair suggestion; graph
reachability can enrich that diagnostic later in the compiler without adding
a language feature.

### M7 — Capability Algebra and Projection

**Method:** bundle expansion is syntax sugar; projection/adaptation is an
ordinary capability interface forwarding to another capability.

Union/alias/subset already work through named effect sets:

```goose
cap Clock;
cap Fs;
cap Io = { Clock, Fs };
cap Ext;
cap Full = { Io, Ext };        // nested union / alias

fn save(v: u64) -> u64 uses { Io } { ... }
fn wider() -> u64 uses { Full } { return save(1); } // Full ⊇ Io, accepted
```

Projection is expressed without a new `Fs[read]` operator: define a smaller
interface and forward its operation to the full capability. Dependencies stay
visible statically:

```goose
cap ReadOnlyFs { fn read(v: u64) -> u64; }
fn ReadOnlyFs::read(v: u64) -> u64 uses { Fs } { return Fs::read(v); }
fn use_ro(v: u64) -> u64 uses { ReadOnlyFs, Fs } { return ReadOnlyFs::read(v); }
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
fn private_read() -> u64 uses { Clock } { return Clock::now(); }
fn public_read() -> u64 uses { Clock } { return private_read(); }
```

No inference syntax or implicit capability resolution is added; the current
`uses { F }` + contextual bounds already handle the polymorphic wrapper case
where repeating concrete capability lists would be most cumbersome.

### M9 — Effect System research

**Method:** keep the existing Goose observations separate from capability
requirements; use `--claims` for runtime effects and `uses` for authority.

```goose
fn save(v: u64) -> u64 uses { Io } {
    return Fs::write(v) + Clock::now();
}
```

- `uses { Io }` says *which interfaces this function is allowed to call*
  (capability requirement).
- `goosy check --claims` separately reports *runtime effects* such as
  `prints`, `uses thread queues`, `spawns or awaits threads`, `exits`, and
  `calls C code`, plus abort/check claims.
- `requires`/`ensures`/`abortfree` remain Goose's tools for value/abort
  properties; refinements remain scalar domain constraints.

Free effect-row variables and row polymorphism remain frozen until a separate
semantics note can define Effect Row independently of Capability Requirement.
Current approximations are explicit effect sets and effect parameters
`uses { F }` with contextual bounds, both erased at compile time.

### M10 — Language ergonomics

**Method:** ordinary Goose features first; sugar only if repeated burden is
proven.

Type-local extensions are ordinary UFCS functions with explicit `uses`:

```goose
struct Reader { fd: u64 }
fn twice(r: Reader) -> u64 uses { Fs } {
    return Fs::read(r.fd) + Fs::read(r.fd);
}
fn main() uses { Io } {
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
- **Composition/property tests**: generated nesting/bundle/interface cases
  and monotonicity checks when a concrete diagnostic/analysis need appears.
- **Erased-output tests**: sample outputs and claims text/JSON golden checks.

## 6. Practical rules for users

- Declare capability interfaces for stable boundaries; use bare `cap` only for
  simple namespace-convention capabilities.
- Use `provide` at the lexical boundary where the implementation is chosen;
  do not expect a top-level helper declared outside the scope to be rewritten.
- Use named effect sets for reusable requirement groups; use `provide { Io =
  Impl }` when one implementation namespace satisfies all members.
- Use `uses { F }` for effect-polymorphic generic handles; use contextual
  bounds `F: fn(...) uses { ... }` to restrict what may be passed.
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
