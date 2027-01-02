# Goosy language extensions

**Author:** Simon Zheng.

Technical blog: [From Scala contextual abstraction to Blood services: what
Goosy adopts and what it leaves out](blog-scala-blood-goosy.md) (Chinese).

Roadmap and milestones: [Goosy roadmap and milestones](goosy-roadmap.md).
Capability ergonomics design: [M1 design note](goosy-m1-design.md).
Current refinement research and design: [M2 design note](goosy-m2-design.md).
Effect-polymorphic handle design: [M3 design note](goosy-m3-design.md).
Capability interface design: [M4 design note](goosy-m4-design.md).
Contextual contracts design: [M5 design note](goosy-m5-design.md).
Research synthesis and semantics:
[capability system specification](goosy-capability-system-spec.md).
Upstream sync procedure and conflict map: [goosy-sync.md](goosy-sync.md).
Compiler IR and DSL hosting design: [goosy-ir-dsl-design.md](goosy-ir-dsl-design.md).
Variant types and pattern matching assessment:
[goosy-variant-patterns-assessment.md](goosy-variant-patterns-assessment.md).
Design boundaries (what Goose/Goosy are not designed for):
[goosy-design-boundaries.md](goosy-design-boundaries.md) (English) /
[goosy-design-boundaries-zh.md](goosy-design-boundaries-zh.md) (Chinese).
Memory bound analysis and OOM handling assessment:
[goosy-memory-bounds-assessment.md](goosy-memory-bounds-assessment.md).
Memory report/watermark schema:
[goosy-memory-report-schema.md](goosy-memory-report-schema.md).
Memory budget workflow tool: [memreport-tool.md](memreport-tool.md).
Feature and library candidate assessment:
[goosy-feature-candidates.md](goosy-feature-candidates.md).

Practical comparison: [What Goosy can do that Goose cannot](goosy-beyond-goose.md)
and its companion blogs [Goosy: What You Gain on Top of Goose's Zero-Runtime-Cost Model](blog-goosy-beyond-goose-en.md)
(English) and [Goosy：在 Goose 的零运行时成本上，多得到的是什么](blog-goosy-beyond-goose.md)
(Chinese).

Goosy is a fork of [Goose](https://github.com/aardappel/goose) that adds
compile-time contracts for **capabilities** and **scalar refinements**. The
extensions are deliberately front-end only: they do not add a heap, change
value layout, alter the ABI, or generate runtime checks or dispatch tables.
Goose's data-stack model, no-heap rule, and zero-runtime-cost philosophy are
unchanged.

The features are implemented in the order described by the Goosy design note:

| Priority | Feature | Status |
|---|---|---|
| P0 | Capability declarations and `uses` contracts | Implemented |
| P1 | Scalar refinement types (`where`) | Implemented (compile-time constants only) |
| P2 | Capability provision (`provide Cap = Impl`) | Implemented (lexical static redirection) |
| P3 | Effect polymorphism | Pragmatic explicit capability handles documented below; full effect-set polymorphism deferred |

All new syntax words (`cap`, `uses`, `provide`, `where`) are **contextual**:
existing programs that use them as ordinary identifiers continue to compile.

## Influence from Blood

Goosy's effect-related design was compared directly against
[`jkindrix/blood`](https://github.com/jkindrix/blood) at commit
`3ceccbd2d0a57d43bf6d45a197fdc90d553eddf2` (2026-12-12). Blood is a systems
language with algebraic effects, handlers, row polymorphism, linear types, and
multiple dispatch. Goosy borrows the static-contract ideas while deliberately
omitting the runtime machinery:

- Blood's `/ {Effect}` function annotations and "inferred effects must be a
  subset of declared effects" rule correspond to Goosy's `uses ...` clause
  and call-site capability check.
- Blood's directional effect subtyping (`pure <: effectful`, not the reverse)
  is preserved for Goosy function values: a pure function is accepted where a
  capability-using callee expects a handle, but an effectful function passed to
  a callee lacking the capability is rejected at instantiation.
- Blood's `with Handler handle { ... }` discharges effects dynamically through
  handler frames and continuations. Goosy instead provides `provide Cap = Impl`
  as a lexical, compile-time discharge and redirection: no handler frame,
  continuation capture, evidence table, or runtime dispatch is generated.
- Goosy does not implement `perform`/`resume`, aborting handlers, handler state
  or return clauses, effect parameters, or row variables. Those are documented
  as deliberate limits; the P3 explicit-handle pattern is the interim
  substitute for effect polymorphism.

Two Blood comparison suites are kept distinct:

- [`../test/blood-parity/`](../test/blood-parity/README.md) adapts 18
  effect-system golden tests from `jkindrix/blood` 0.2.0 (the algebraic-effect
  lineage) to Goosy. Its runner checks all 18 fixtures.
- [`../test/blood-examples/`](../test/blood-examples/README.md) adapts the
  Goosy-relevant examples shipped with the separately installed
  `anomalyco/blood` 0.0.27 CLI (services, `provide` layers, tasks, CLI,
  protocol/text filters, refinements, and nested layers) into samples 37-44
  and eight deterministic Blood probe packages. Its runner executes the actual
  installed Blood binary and compares its stdout byte-for-byte with the Goosy
  samples, plus the refinement trap/rejection pair.

```bash
test/blood-parity/run.sh
test/blood-examples/run.sh
```

## P0: capabilities and `uses`

A capability is an opaque, compile-time tag:

```goose
cap Clock;
cap Fs;
```

A function declares the capabilities its body may use with `uses Cap, ...`,
placed after its parameter list and before its result type (`->`):

```goose
fn Clock::now() uses Clock -> u64 {
    return 100;
}

fn stamp() uses Clock -> u64 {
    return Clock::now();
}
```

Goose qualified names use `::`; the operation above is called as
`Clock::now()`, not `Clock.now()`.

### Checking rule

A call to a function whose `uses` set contains `Cap` is accepted only when
one of the following holds:

1. The innermost enclosing named function, or one of its lexical outer
   functions, declares `Cap` in its own `uses` clause; or
2. An enclosing function's `provide` clause currently provides `Cap`.

Otherwise type checking fails with a diagnostic such as:

```text
call to Clock::now requires capability Clock, which is not declared in the
uses of main and not provided here
```

The `uses` set of a caller is an explicit over-approximation: it is not
inferred. Inside a global initializer there is no enclosing named function,
so a capability-using call there is rejected unless an enclosing construct
provides the capability.

The check applies to direct named calls, overload/tag-dispatch arms, and
generic function values once they are instantiated (for example, passing
`SystemClock::now` to a generic parameter and calling it inside a function
that lacks `uses Clock` is rejected at the instantiation). Builtins have
no capability requirements.

`uses ...` has no runtime representation and does not change a
function's calling convention or generated code.

### Capability contract refinement

Refined scalar types may appear in capability interface operation signatures:

```goose
type Port = u32 where self > 0 && self < 65536;

cap Network {
    fn connect(port: Port) -> Port;
}

fn Network::connect(p: Port) uses Network -> Port { return p; }
fn MockNetwork::connect(p: Port) -> Port { return p; }
```

- Default and provided implementation signatures must match the refinement
  contract, not only the base scalar. `MockNetwork::connect(p: u32)` does not
  satisfy `connect(port: Port)`.
- Calls through the default/provided implementation retain normal refinement
  checks; `Network::connect(0)` is rejected at compile time.
- Matching is conservative (same refinement alias contract); it is not a
  general refinement implication or SMT solver.
- Non-constant runtime values are still not checked by refinements.

Refinement trust boundary:

| Value source | Verified refinement? |
|---|---|
| Compile-time constant satisfying predicate | Yes |
| Compile-time constant violating predicate | Rejected |
| Runtime input with an explicit validation mechanism | Only per that mechanism |
| Unchecked runtime input | No (ordinary type accepted, no runtime trap) |
| Capability implementation return value | Contract assertion / trusted boundary |

`test/typing/goosy_refine_trust_boundary.goose` demonstrates the boundary: a
non-constant runtime return is accepted as a refined type without a runtime
check. Interface contract matching keeps implementations consistent but does
not add an SMT/runtime verifier.

### Capability interfaces

A capability can declare its operation signatures explicitly:

```goose
cap Clock {
    fn now() -> u64;
    fn sleep(ms: u64);
}

cap Fs {
    fn write(data: u8[:]) -> bool;
}
```

- Default implementations still live in the capability namespace:
  `fn Clock::now() uses Clock -> u64 { ... }`. A matching default must
  satisfy one declared operation signature.
- `provide Clock = MockClock` checks `MockClock` against the declared
  operations, even for uncalled operations. Parameter names in the interface
  are optional documentation; multiple returns use `-> (A, B)`; overloads of
  one operation name are one parametric operation.
- Bare `cap Clock;` without an interface continues to use the namespace
  functions as its operation convention.
- An interface may have no default implementation; calls then need a
  `provide` scope or must select an implementation through `provide`.
- Like all Goosy contracts, interfaces are compile-time-only and emit no
  dictionary or dispatch table.

### Named capability bundles

A capability declaration can name a reusable capability bundle:

```goose
cap Clock;
cap Fs;
cap Io = { Clock, Fs };
cap Full = { Io, Net };       // nested capability bundles and a plain cap

fn save() uses Io { ... } // expands to Clock and Fs
```

- Capability bundles normalize to a flat, duplicate-free capability set:
  nested bundles expand in place, duplicate members are removed, unknown
  capabilities and cycles are rejected at resolution.
- A bundle can also be provided as one binding:
  `provide Full = MockFull` expands to `Clock = MockFull`,
  `Fs = MockFull`, and `Net = MockFull`, checking that `MockFull` exposes a
  compatible overload for every member capability's operations.
- An empty capability bundle (`cap Pure = {};`) is useful in `uses` but has no
  capabilities to provide.
- Expansion is compile-time only and produces no runtime representation.

Named capability bundles are a static composition mechanism (a small step toward
Blood effect rows / Scala context bundles); free row variables and
union/subset constraints remain deferred.

## P1: scalar refinement types

A type alias may attach a compile-time predicate with `where`:

```goose
type Month = u8 where self >= 1 && self <= 12;
type Even = i32 where self % 2 == 0;
type Ratio = f64 where self >= 0.0 && self <= 1.0;
type Flag = bool where self;
```

The base type must be a scalar (integer, float, or bool). Refinement types
are deliberately **not** allowed on arrays, structs, references, or other
compound values; in particular they do not interact with data-stack growth
or nested values.

### Predicate language

`self` denotes the value being checked. Predicates may contain:

- integer, float, and boolean literals, and `self`;
- unary `+`, `-`, `!`, `~`;
- arithmetic `+`, `-`, `*`, `/`, `%`;
- shifts `<<`, `>>` and bitwise `&`, `|`, `^`;
- comparisons `==`, `!=`, `<`, `<=`, `>`, `>=`;
- short-circuit `&&` and `||`.

Other expressions in a predicate (variables, calls, field access, etc.) are
rejected when the alias is resolved:

```text
refinement type Month: refinement predicates support only `self`, literals,
and arithmetic, bitwise, comparison, and logical operators
```

### Usage rule

A constant value that is bound to a refined type must satisfy its predicate.
This is checked at type-fit sites including `let`/`var`/`const`
initializers, assignments, function arguments, returns, struct fields,
array elements, and parameter defaults:

```goose
type Month = u8 where self >= 1 && self <= 12;

fn quarter(m: Month) -> u8 {
    return m;
}

fn main() {
    let ok: Month = 12;
    print(quarter(ok), " ", quarter(5), "\n");
    // let bad: Month = 13;   // error: value 13 does not satisfy ...
}
```

Diagnostics name the failing refinement and the rejected value:

```text
value 0 does not satisfy the refinement of type Month
```

Constants are evaluated with the same small compile-time evaluator used for
the predicate, so simple constant expressions such as `0 + 0` are rejected.
Immutable locals whose initializer the checker folds (`let x: u8 = 13;`) and
expressions over them are also evaluated at later fit sites. Mutable
variables, call results, and other non-constant values are accepted: Goosy
checks refinements only where the value is compile-time decidable. There is no
runtime `.check` method, no SMT solver, and no integration with `match`
exhaustiveness. Those are possible future extensions, not current behavior.

A predicate whose result cannot be folded to a boolean is simply not
rejected at the use site; the predicate language is intentionally small and
the compiler performs no runoff validation.

### Refinement chains

A refinement alias may be built on another refinement alias:

```goose
type Month = u8 where self >= 1 && self <= 12;
type SmallMonth = Month where self <= 6;
```

Both predicates must hold. A value failing the derived predicate reports the
derived alias; a value that passes the derived predicate but fails the base
reports the base alias (for example `0` for `SmallMonth` reports `Month`).
Plain alias chains (`type Alias = Month;`) preserve the refinement too.

A refinement alias's layout, size, and type identity are the base scalar's;
the predicate is compile-time metadata only.

### Predicate diagnostics

Goosy performs a conservative range/truth-table analysis at alias resolution.
Clearly unsatisfiable predicates are errors, for example:

```goose
type Impossible = Month where self >= 13;
// error: refinement type Impossible has an unsatisfiable predicate for its base scalar type

type Both = bool where self && !self;
// error: refinement type Both has an unsatisfiable predicate (no boolean value satisfies it)
```

Predicates that add no restriction beyond their base are warnings:

```text
warning: refinement type Month2 predicate does not narrow base refinement type Month
warning: refinement type NonNeg predicate accepts every value of its base scalar type
```

The analysis only understands conjunctions of comparisons of `self` with a
constant (plus complete boolean truth tables); unsupported predicates such as
`self % 2 == 0` or `||` are accepted without a warning rather than risking a
false diagnostic. See [`goosy-m2-design.md`](goosy-m2-design.md) for the
soundness boundary and deferred items.

## P2: capability provision

A function body can statically bind capability names to implementation
namespaces with `provide`:

```goose
cap Clock;

fn Clock::now() uses Clock -> u64 {
    return 100;
}

fn MockClock::now() -> u64 {
    return 7;
}

fn pure_clock() provide Clock = MockClock -> u64 {
    return Clock::now();       // statically resolves to MockClock::now()
}

fn main() {
    print(pure_clock(), "\n"); // prints 7
}
```

The clause is placed after the parameter list and before `uses` and the
result type. Multiple bindings are comma-separated:
`provide Clock = MockClock, Fs = MockFs`. The local block form below keeps
its braces because they delimit its scope.

A local statement form creates a nested lexical scope:

```goose
provide { Clock = MockClock } {
    print(Clock::now(), "\n");    // resolves to MockClock::now()
}
print(Clock::now(), "\n");        // back to the real Clock::now()
```

### Scoping and resolution

- `provide` is scoped to the annotating function's body or to the local
  block statement, including nested functions lexically declared inside that
  scope. Lookup order is innermost local block, inherited block provisions,
  function-header provisions, then outer functions.
- It discharges `uses` requirements of calls made in that lexical scope.
- A qualified call `Cap::op(...)` in that scope is redirected at compile time
  to `Impl::op(...)` when the implementation namespace declares `op`.
- Functions declared in a capability's namespace are its operations. On
  resolving a `provide`, the target namespace must expose at least one
  compatible overload for every operation name, even if the provider never
  calls it. Overloads of one leaf are one parametric operation; call-site
  types are still checked normally.
- If the implementation namespace does not declare the operation leaf, type
  checking reports an error rather than falling back to the original
  implementation. Incompatible parameter/return signatures are also rejected.
- `provide` on an `extern fn` is rejected (there is no body to scope it).
- Duplicate capabilities in one clause, unknown capabilities, and unknown
  implementation namespaces are rejected during declaration resolution.

### Capability audit in `--claims`

The upstream `goosy check --claims` / `--claims-json` report is extended
rather than replaced. When capability metadata is present, it adds:

- text lines `uses`, `provide`, `cap call`, and `cap op`;
- JSON fields `uses`, `provides`, `capabilityCalls`, and
  `capabilityRedirects` (omitted for functions with no capability metadata,
  preserving existing report output).

`capabilityCalls` records each capability-requiring call's caller, callee,
capability, and resolution (`uses` or `provide Cap = Impl`).
`capabilityRedirects` records each `Cap::op` to `Impl::op` redirect with its
source line. This works without C code generation. Capability contracts are a
static authority dimension beside the existing runtime `effects` field, not a
replacement for `requires`/`ensures` or `abortfree`.

The report distinguishes **Source Declaration** (`uses decl` in text /
`usesDeclared` in JSON when bundle expansion changes the spelling),
**Expanded Requirement** (`uses`), and **Resolved Target** (`provide` and
`capabilityRedirects`). When capabilities exist, `--claims-json` also includes
a `capabilities` catalog (kind, normalized bundle members, interface operation
signatures and refinement contracts).

External library/CLI `tools/capaudit.py` provides snapshot/diff, graph
(text/JSON/DOT), unused-capability warnings, function capability explanation
with provenance paths, and stable interface hashes over this JSON.
`tools/cap_props.py` runs composition/property checks (monotonicity, scope
boundary, bundle normalization, generic forwarding, erasure equivalence).

### Deliberate limits

`provide` performs lexical compile-time name resolution; it does not rewrite
or parameterize separately checked top-level callees. For example, a helper
declared outside the providing function still uses its own implementation
when called, even though the provider satisfies the `uses` check at the call
site. Similarly, an implementation passed as a generic function value is
resolved by the normal type checker, not rewritten by `provide`. Use a
nested function, or the explicit handle pattern below, when the
implementation must be chosen by the caller.

Because `provide` adds no runtime frame, handler, or dispatch table, it needs
no special interaction rules with `return ... from`; normal Goose rules for
long-distance returns still apply.

### Lexical Provision Boundary

A provision affects capability references resolved within its lexical scope;
it does not retroactively rewrite independently resolved function bodies.

- Direct `Clock::now()` inside a local `provide` block is redirected.
- A nested function declared in that block inherits the binding.
- A top-level helper called from inside the block keeps its original binding.
- After the block ends the outer binding is restored.

This is static lexical name resolution, not dynamic scoping or runtime DI.
Covered by `test/typing/goosy_lexical_boundary.goose`.

## P3: explicit and effect-polymorphic capability handles

Effect parameters over generic function values are implemented as the first
slice of effect polymorphism: a generic parameter name in `uses` expands to
the capabilities of the function value bound to that parameter at each
instantiation.

```goose
cap Clock;

fn Clock::now() uses Clock -> u64 { return 100; }
fn SystemClock::now() uses Clock -> u64 { return 10; }
fn MockClock::now() -> u64 { return 20; }

fn apply<F>() uses F -> u64 { return F(); }
fn either<F>() uses Clock, F -> u64 { return Clock::now() + F(); }

fn pure_caller() -> u64 { return apply(MockClock::now); }          // no capability requirement
fn effectful_caller() uses Clock -> u64 {
    return apply(SystemClock::now);                               // uses Clock
}
```

- `uses F` expands to `F`'s bound function's capabilities per call.
- `uses Clock, F` is the union with explicitly declared capabilities, so
  `Clock` is still required for a pure handle.
- `provide` can discharge the effective capabilities of an effectful
  instantiation at the call site.
- A type parameter used as an effect parameter is rejected at instantiation
  if no function value is bound to it.

Full row variables, explicit union/subset constraints, and effect-polymorphic
function **types** (independent of generic function values) remain deferred;
see [`goosy-m3-design.md`](goosy-m3-design.md).

The explicit-handle pattern remains useful: an ordinary Goose generic
**function value** passed at the call site:

```goose
cap Clock;

fn SystemClock::now() uses Clock -> u64 { return 10; }
fn MockClock::now() -> u64 { return 20; }

// The handle is an explicit compile-time parameter. The `uses` clause is a
// conservative annotation: it covers any capability the callee may use.
fn read_with<Read>() uses Clock -> u64 {
    return Read();
}

// A pure handle needs no capability contract.
fn read_without<Read>() -> u64 {
    return Read();
}

fn main() uses Clock {
    print(read_with(SystemClock::now), " ",
          read_with(MockClock::now), " ",
          read_without(MockClock::now), "\n");
}
```

Properties of this pattern:

- The implementation is chosen explicitly at each call site; there are no
  implicit dictionaries, runtime tables, or dynamic dispatch.
- Passing a capability-using function value to a callee that does not
  declare the corresponding `uses` is still rejected when the callee is
  instantiated. For example, `read_without(SystemClock::now)` fails because
  the instantiated body calls `SystemClock::now` without `Clock`.
- The callee's `uses` annotation is not inferred per handle. `read_with`
  must declare `uses Clock` even when called with `MockClock::now`, so
  capability bundles are approximated by the programmer for now.
- A `provide` scope can discharge the callee's declared `uses` requirement
  at the call site.

M5 capability status at a glance:

| Concept | Current status |
|---|---|
| Ordinary function declaration `uses` | Implemented |
| Generic function-value `uses F` propagation | Implemented |
| Generic function parameter capability upper bound | Implemented |
| Block function-value capability propagation | Implemented |
| Storable function type carrying `uses` | Not part of this model |
| Free capability-set variables | Not implemented (frozen) |
| General Effect Row polymorphism | Not implemented (frozen) |

Generic function bounds may also carry a capability upper bound:

```goose
fn apply<F: fn() uses Clock -> u64>() uses F -> u64 {
    return F();
}
```

At instantiation, the actual function value's effective capabilities must be
a subset of the bound; exceeding it is an error. `uses F` still carries
the actual capabilities to the caller, so pure handles need no capability and
effectful handles require their capabilities. Because Goose function values
are compile-time entities and cannot be stored or returned, `fn` bounds shape
is documentation while the `uses` portion is checked.

This keeps the explicit, static character of Goose while leaving full
effect-set polymorphism open for a later iteration. See
[`goosy-capability-system-spec.md`](goosy-capability-system-spec.md) for the
research synthesis and M6–M10 plan.

## Examples and tests

- `test/typing/goosy_capabilities.goose` — P0/P2 positive fixture.
- `test/typing/goosy_local_provide.goose` — M1 local lexical provide and
  nested-function inheritance fixture.
- `test/typing/goosy_refinements.goose` — P1 positive fixture.
- `test/typing/goosy_refinement_constants.goose` — M2 immutable-local and
  constant-expression refinement fixture.
- `test/typing/goosy_refinement_diagnostics.goose` — M2 warning diagnostics
  fixture.
- `test/typing/goosy_explicit_handles.goose` — P3 explicit handle fixture.
- `test/typing/goosy_effect_polymorphism.goose` — M3 effect-polymorphic
  generic handles (`uses F`) fixture.
- `test/typing/goosy_effect_sets.goose` — M3 named capability bundles,
  nested expansion, and bundle provision.
- `test/typing/goosy_capability_interfaces.goose` — M4 capability interfaces,
  default implementations, and provider conformance.
- `test/typing/goosy_contextual_bounds.goose` — M5 contextual function bounds
  and effect polymorphism.
- `test/typing/goosy_cap_refined_contract.goose` — M5 refinement contracts on
  capability operations.
- `test/typing/goosy_contextual_block_values.goose` — trailing-block callbacks
  under effect parameters, contextual bounds, and local provide.
- `test/typing/goosy_lexical_boundary.goose` — lexical provision boundary.
- `test/typing/goosy_bundle_normalization.goose` — bundle flattening and
  duplicate normalization.
- `test/typing/goosy_refine_trust_boundary.goose` — refinement trust boundary.
- `test/typing/goosy_namespaced_capability.goose` — namespaced capability
  operations (`app::Clock::now`).
- `test/typing/goosy_linear_capability.goose`,
  `goosy_coro_capability.goose`, `goosy_thread_capability.goose`,
  `goosy_defer_capability.goose` — capability composition with linear handles,
  coroutines, threads, and defer.
- `test/packages/pkg_capmod.goose` — capability/interface declared in an
  imported package.
- `test/errors_tc/goosy_*_capability_missing.goose` — missing capability
  rejection for linear/coroutine/thread/defer/extern paths.
- `samples/45_goosy_context_contracts.goose` — M5 contextual contract sample.
- `samples/46_goosy_capability_patterns.goose` — M6–M10 realization patterns.
- `samples/47_goosy_capkit_trace.goose` — package-level `capkit` runtime
  capability trace/mock clock example.
- `samples/48_goosy_capkit_mocks.goose` — package-level Fs/Env/Stdio mocks,
  build-variant capability bundle, overloaded provider, and provenance trace.
- `samples/49_goosy_logic_package.goose` — package-level logic/Datalog-style
  relation engine (`packages/logic`).
- `samples/50_goosy_prob_package.goose` — package-level probabilistic modeling
  primitives (`packages/prob`).
- `samples/51_goosy_variant_patterns.goose` — existing Goose `enum` + `match`
  covering closed variants, exhaustive matching and nested matching.
- `samples/52_goosy_capabilities_uses.goose` through
  `samples/66_goosy_refinement_trust_boundary.goose` — one focused runnable
  sample per capability/refinement feature: capabilities and `uses`, scalar
  refinements, header/local `provide`, lexical provision boundary, explicit
  handles, effect polymorphism (`uses F`), capability interfaces with refined
  contracts, capability bundles, contextual bounds, namespaced capabilities,
  coroutine/defer/linear/thread capability composition, and the refinement
  trust boundary.
- `samples/67_goosy_showcase.goose` — a complete deployment-harness example
  combining interfaces, refined contracts, bundles, header/local `provide`,
  lexical boundaries, effect-polymorphic and contextual wrappers, `defer`, and
  `capkit` tracing with deterministic mocks.
- `samples/68_goosy_memory_budget.goose` — static memory report + runtime
  watermark + `tools/memreport.py` budget-gate workflow sample.
- `samples/69_goosy_bounded_package.goose` — `packages/bounded` fixed-capacity
  containers/text helpers with explicit overflow behavior.
- `samples/70_goosy_syscaps_package.goose` — `packages/syscaps` capability
  wrappers for `Clock`/`Fs`/`Env`/`Stdio` with defaults and `capkit` mocks.
- `samples/71_goosy_validate_package.goose` — `packages/validate` runtime
  validation boundary helpers for refined scalar aliases.
- `docs/goosy-in-y-minutes-en.md` and `docs/goosy-in-y-minutes-zh.md` — a
  compact bilingual "Lean Goosy in Y minutes" tour.
- `packages/logic/` and `packages/prob/` — ordinary Goose packages for
  library-level DSL engines.
- `packages/bounded/`, `packages/syscaps/`, and `packages/validate/` —
  fixed-capacity containers/text helpers, production capability wrappers for
  system authorities, and refinement-boundary validation helpers.
- `docs/goosy-ir-dsl-design.md` and `docs/goosy-variant-patterns-assessment.md`
  — IR/DSL hosting plan and Variant/Pattern Matching assessment.
- `test/typing/goosy_capability_alias.goose` — capability alias via ordinary
  forwarding interface.
- `packages/capkit/` — blessed (default) Goose package for library-level
  capability tracing, Fs/Env/Stdio mocks and deterministic clock, imported as
  `import capkit;`.
- `tools/capaudit.py` — external claims-JSON capability surface snapshot/diff
  library and CLI (audit baseline prototype).
- `test/errors_tc/goosy_*.goose` — typecheck-phase capability, provision, and
  refinement rejection tests with exact `// error:` markers.
- `test/errors/goosy_*.goose` — parse/declaration-resolution rejections
  (duplicate clauses or capabilities, unknown capability/namespace, invalid
  refinement base or predicate).
- `test/blood-parity/goosy/*.goose` — 13 positive and 5 rejection adaptations
  of the older `jkindrix/blood` 0.2.0 effect-system golden tests, with
  comparison notes in `test/blood-parity/README.md`.
- `samples/37_blood_memfs_defer.goose` through
  `samples/44_blood_nested_layers.goose` — adaptations of the Goosy-relevant
  examples in the installed Blood 0.0.27 toolchain and its standalone
  `easyracer` / `llm-gateway` layer patterns. Their matching Blood probes,
  runner, full inspection table, and non-equivalence notes are in
  `test/blood-examples/README.md`.
- `test/blood-examples/goosy/percent_trap.goose` — compile-time rejection
  counterpart to Blood 0.0.27's runtime `Percent(101)` trap.

Expected outputs are in `test/expected/goosy_*.out`; the sample runner's
expected outputs are in `samples/expected/`.

Direct checks:

```bash
cd goosy
cmake -B build -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build build
./build/goosy run test/typing/goosy_capabilities.goose
./build/goosy run test/typing/goosy_local_provide.goose
./build/goosy check --claims test/typing/goosy_local_provide.goose
./build/goosy check --claims-json test/typing/goosy_local_provide.goose
./build/goosy run test/typing/goosy_refinements.goose
./build/goosy run test/typing/goosy_explicit_handles.goose
./build/goosy run test/typing/goosy_effect_polymorphism.goose
./build/goosy run test/typing/goosy_effect_sets.goose
./build/goosy run test/typing/goosy_capability_interfaces.goose
./build/goosy run test/typing/goosy_contextual_bounds.goose
./build/goosy run test/typing/goosy_cap_refined_contract.goose
./build/goosy run samples/45_goosy_context_contracts.goose
./build/goosy --check test/errors_tc/goosy_cap_missing_use.goose   # exits 1
test/blood-parity/run.sh
test/blood-examples/run.sh
python3 test/run_tests.py --exe build/goosy --nocgen -j 4
```

## Implementation map

| Area | Files |
|---|---|
| AST declarations, clauses, refinement metadata | `src/ast.h` |
| Parser (contextual forms, alias `where`) | `src/parser.h` |
| Declaration validation and alias-chain linking | `src/resolve.h` |
| Refinement predicate validation/evaluator | `src/goosy.h` |
| Refinement checks at fit sites | `src/typecheck_exprs.h` |
| Capability checking, local scopes, `provide` redirection, audit records | `src/typecheck_calls.h`, `src/typecheck_flow.h`, `src/typecheck.h` |
| Capability audit in claims text/JSON | `src/claims.h` |
| Dump/roundtrip and `CapDecl` traversal stubs | `src/dump.h`, `src/clone.h`, `src/optimize.h`, `src/codegen_nodes.h`, `src/typecheck_nodes.h` |
| Header wiring | `src/main.cpp` |
