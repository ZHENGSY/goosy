# Goosy language extensions

**Author:** Simon Zheng.

Technical blog: [From Scala contextual abstraction to Blood services: what
Goosy adopts and what it leaves out](blog-scala-blood-goosy.md) (Chinese).

Roadmap and milestones: [Goosy roadmap and milestones](goosy-roadmap.md).
Current refinement research and design: [M2 design note](goosy-m2-design.md).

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
| P2 | Capability provision (`provide { Cap = Impl }`) | Implemented (lexical static redirection) |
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
  subset of declared effects" rule correspond to Goosy's `uses { ... }` clause
  and call-site capability check.
- Blood's directional effect subtyping (`pure <: effectful`, not the reverse)
  is preserved for Goosy function values: a pure function is accepted where a
  capability-using callee expects a handle, but an effectful function passed to
  a callee lacking the capability is rejected at instantiation.
- Blood's `with Handler handle { ... }` discharges effects dynamically through
  handler frames and continuations. Goosy instead provides `provide { Cap = Impl }`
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

A function declares the capabilities its body may use with `uses { ... }`,
placed after its parameter/result list (and after any coroutine `yield` /
`resume` types) and before `requires` / `ensures`:

```goose
fn Clock::now() -> u64 uses { Clock } {
    return 100;
}

fn stamp() -> u64 uses { Clock } {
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
that lacks `uses { Clock }` is rejected at the instantiation). Builtins have
no capability requirements.

`uses { ... }` has no runtime representation and does not change a
function's calling convention or generated code.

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

fn Clock::now() -> u64 uses { Clock } {
    return 100;
}

fn MockClock::now() -> u64 {
    return 7;
}

fn pure_clock() -> u64 provide { Clock = MockClock } {
    return Clock::now();       // statically resolves to MockClock::now()
}

fn main() {
    print(pure_clock(), "\n"); // prints 7
}
```

The clause is placed after `uses` (if present) and before `requires` /
`ensures`. Multiple bindings are comma-separated:
`provide { Clock = MockClock, Fs = MockFs }`.

### Scoping and resolution

- `provide` is scoped to the annotating function's body, including nested
  functions lexically declared inside it (their outer-function chain is
  searched).
- It discharges `uses` requirements of calls made in that lexical scope.
- A qualified call `Cap::op(...)` in that scope is redirected at compile time
  to `Impl::op(...)` when the implementation namespace declares `op`.
- If the implementation namespace does not declare the operation leaf, type
  checking reports an error rather than falling back to the original
  implementation.
- `provide` on an `extern fn` is rejected (there is no body to scope it).
- Duplicate capabilities in one clause, unknown capabilities, and unknown
  implementation namespaces are rejected during declaration resolution.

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

## P3: explicit capability handles

Full effect polymorphism (effect sets as generic parameters with union and
subset constraints) is not implemented. The recommended interim pattern is
an ordinary Goose generic **function value** used as an explicit handle:

```goose
cap Clock;

fn SystemClock::now() -> u64 uses { Clock } { return 10; }
fn MockClock::now() -> u64 { return 20; }

// The handle is an explicit compile-time parameter. The `uses` clause is a
// conservative annotation: it covers any capability the callee may use.
fn read_with<Read>() -> u64 uses { Clock } {
    return Read();
}

// A pure handle needs no capability contract.
fn read_without<Read>() -> u64 {
    return Read();
}

fn main() uses { Clock } {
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
  must declare `uses { Clock }` even when called with `MockClock::now`, so
  effect sets are approximated by the programmer for now.
- A `provide` scope can discharge the callee's declared `uses` requirement
  at the call site.

This keeps the explicit, static character of Goose while leaving full
effect-set polymorphism open for a later iteration.

## Examples and tests

- `test/typing/goosy_capabilities.goose` — P0/P2 positive fixture.
- `test/typing/goosy_refinements.goose` — P1 positive fixture.
- `test/typing/goosy_refinement_constants.goose` — M2 immutable-local and
  constant-expression refinement fixture.
- `test/typing/goosy_refinement_diagnostics.goose` — M2 warning diagnostics
  fixture.
- `test/typing/goosy_explicit_handles.goose` — P3 explicit handle fixture.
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
./build/goosy run test/typing/goosy_refinements.goose
./build/goosy run test/typing/goosy_explicit_handles.goose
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
| Capability checking and `provide` redirection | `src/typecheck_calls.h` |
| Dump/roundtrip and `CapDecl` traversal stubs | `src/dump.h`, `src/clone.h`, `src/optimize.h`, `src/codegen_nodes.h`, `src/typecheck_nodes.h` |
| Header wiring | `src/main.cpp` |
