# Goosy: What You Gain on Top of Goose's Zero-Runtime-Cost Model

**Author:** Simon Zheng

**Date:** 2026-12-30

**Subject:** Goosy (the `goosy/` fork of Goose) and its upstream Goose

Reference documentation: [What Goosy can do that Goose cannot](goosy-beyond-goose.md).

## 0. The short version

Goosy adds no heap, GC, runtime dispatch table, or new calling convention to
Goose. What it adds is a set of **compile-time contracts**:

- `cap` + `uses`: write into a signature which external authorities a function
  may use, and let the compiler check callers against it;
- `provide { Cap = Impl }`: statically redirect a capability name to an
  implementation namespace inside a lexical scope;
- explicit capability handles: let a caller pass an implementation as an
  ordinary generic function value while keeping purity checkable;
- `type T = Base where ...`: give a scalar a reusable domain type name and
  check its invariant at every constant fit site.

Put more directly: **Goosy turns "what external world this code may touch",
"which implementation a test uses", and "whether this `u8` really is a month"
from comments and convention into facts the compiler checks and then erases
completely at runtime.**

This closes three classes of problems that Goose had no direct language-level
way to express:

1. **Authority is invisible.** Goose can check array bounds, lengths, and
   contracts, but it cannot make a function signature forbid calling a clock
   or filesystem, nor reject a call from inside a supposedly pure helper.
2. **Test wiring either pollutes signatures or introduces runtime state.**
   Goose can pass function values or flip global switches, but it has no
   zero-cost lexical substitution mechanism.
3. **Scalar domain invariants are scattered.** Goose has function-level
   `requires`/`ensures`, but no named type constraint that travels with a value
   through parameters, struct fields, and array elements.

At the same time, be clear from the start: Goosy is not a replacement for
Goose's contract machinery. Array bounds, length relationships, `abortfree` /
`checkfree`, and `requires`/`ensures` proofs should still use Goose's existing
tools.

## 1. What Goose already has

Goose is already strong on its own. It has:

- `requires` / `ensures`: function entry and exit contracts that the compiler
  can prove, check at runtime when it cannot prove them, or require to be
  proved in `checkfree` code;
- claims / bounds-check elimination: inspect proof boundaries and remove
  bounds checks;
- generic function values, overloading, tag dispatch, and whole-program
  monomorphization;
- a no-heap data-stack model, `defer`, `return ... from`, linear handles,
  coroutines, and threads;
- ordinary runtime validation with `if` / `assert`.

So the gap is not "Goose cannot do contracts." The gap is that Goose's
contract language does not cover certain kinds of facts. Goosy fills exactly
the subset of those facts that **can be erased entirely in the compiler
front end and need no runtime representation**.

## 2. Change one: a function's authority appears in its signature

In Goose, a pure arithmetic function and a function that reads the clock can
have almost identical signatures. A caller has to read the body, follow naming
conventions, or rely on code review to know the difference.

Goosy makes authority part of the function contract:

```goose
cap Clock;
cap Fs;

fn Clock::now() -> u64 uses { Clock } { return 100; }
fn Fs::write(v: u64) -> u64 uses { Fs } { return v + 1; }

// Pure by construction: calling Clock::now or Fs::write here is rejected.
fn elapsed(start: u64, end: u64) -> u64 {
    return end - start;
}

fn stamp() -> u64 uses { Clock } {
    return Clock::now();
}

fn save(v: u64) -> u64 uses { Fs, Clock } {
    return Fs::write(v) + Clock::now();
}
```

If `main` neither declares `Clock` nor sits inside a scope that provides it,
the compiler rejects the call:

```text
error: call to Clock::now requires capability Clock, which is not declared in
the uses of main and not provided here
```

Things this makes possible that Goose cannot express directly:

- **A compiler-checked purity proof for a helper.** In Goosy, a function with
  no `uses` clause that calls a capability-requiring function is a type error.
- **Refactor alarms.** Adding `Clock::now()` deep inside a helper forces every
  caller up the chain to declare `uses { Clock }` or discharge it with
  `provide`. The same edit in Goose would compile silently.
- **Capabilities match by name.** `uses { Fs }` does not satisfy a call that
  requires `Clock`.
- **Checking at generic instantiation.** Passing a capability-using function
  value into a generic parameter is checked when the callee is instantiated,
  including through overload and tag-dispatch arms.

The trade-off is that `uses` is an explicit over-approximation written by the
programmer. Goosy does not infer a minimal effect set, and the clause has no
runtime representation.

## 3. Change two: test substitution without a runtime container

In Goose, replacing a clock or filesystem typically has two shapes:

1. Pass function values or structs of function values down the call chain —
   every intermediate signature has to change;
2. Use global state or a global switch to choose the implementation at
   runtime — shorter, but it contaminates code beyond the intended test and
   the switch still happens at runtime.

Goosy's `provide` is a function-body lexical binding:

```goose
cap Clock;
cap Fs;

fn Clock::now() -> u64 uses { Clock } { return 100; }
fn Fs::write(v: u64) -> u64 uses { Fs } { return v + 1; }

fn FixedClock::now() -> u64 { return 7; }
fn MemFs::write(v: u64) -> u64 { return v + 2; }

fn test_save(v: u64) -> u64 provide { Clock = FixedClock, Fs = MemFs } {
    return Fs::write(v) + Clock::now();   // resolved statically to the fakes
}

fn nested_mock() -> u64 provide { Clock = FixedClock } {
    fn inner() -> u64 uses { Clock } {
        return Clock::now();              // outer provide applies to inner
    }
    return inner();
}
```

`main` can still call the real `save(5)`, while `test_save(5)` gets the fake
result without any runtime switch. If the implementation namespace lacks the
operation, compilation fails instead of silently falling back to the real
implementation.

Comparing the Goose alternatives:

| Approach | Call-chain signatures | Runtime cost | Scope |
|---|---|---|---|
| Pass function values / structs manually | Every layer gains a parameter | Indirect calls or extra monomorphized code | Caller-controlled |
| Global mock switch | Unchanged | A global-state check on every call | Global, prone to interference |
| Goosy `provide` | Unchanged | None; compile-time name resolution | Current body and nested functions |

The limit matters too: `provide` is not a dynamic dependency-injection
container. It only redirects `Cap::op` calls in the **current lexical scope**
and does not rewrite a separately checked top-level callee. When the caller
must choose the implementation, use the explicit handle pattern below; when a
helper must be inside the provided scope, declare the helper as a nested
function.

## 4. Change three: the caller picks the implementation, and purity stays checkable

Goosy does not implement full effect-set polymorphism, but it offers an
interim explicit-handle pattern:

```goose
cap Clock;

fn SystemClock::now() -> u64 uses { Clock } { return 10; }
fn MockClock::now() -> u64 { return 20; }

fn read_with<Read>() -> u64 uses { Clock } { return Read(); }
fn read_without<Read>() -> u64 { return Read(); }

fn main() uses { Clock } {
    print(read_with(SystemClock::now), " ",
          read_with(MockClock::now), " ",
          read_without(MockClock::now), "\n");   // 10 20 20
}
```

Goose could already pass generic function values, but a function value carried
only type information, not the capabilities its body might use. Goosy adds
exactly that missing piece:

- a pure function value may be passed where an effectful handle is expected
  (`read_with(MockClock::now)` is accepted);
- an effectful function value may not be passed to a pure callee; it is
  rejected at instantiation (`read_without(SystemClock::now)` fails to
  compile);
- the implementation is chosen explicitly at the call site, with no implicit
  search, dictionary, or dispatch table.

The conservative side is deliberate: even when passed the pure
`MockClock::now`, `read_with` must still declare `uses { Clock }`. Full effect
polymorphism would make effect sets generic parameters with subset inference;
that is deferred.

## 5. Change four: give a scalar a name and an invariant

Goose's `requires`/`ensures` are good at function-level constraints over
indices, lengths, and results, and the compiler can prove or check them. But
if you want "a month is 1 through 12" to become a name that travels through
parameters, struct fields, and array elements, you have to repeat the condition
on every function or write runtime code.

Goosy lets a scalar alias carry a `where` predicate:

```goose
type Month = u8 where self >= 1 && self <= 12;
type SmallMonth = Month where self <= 6;
type Ratio = f64 where self >= 0.0 && self <= 1.0;

struct Date { month: Month }

fn quarter(m: Month) -> u8 { return (m - 1) / 3 + 1; }

fn main() {
    let m: Month = 12;
    let s: SmallMonth = 6;
    let d = Date { month: 3 };
    print(quarter(m), " ", quarter(5), " ", s, " ", d.month, "\n");
}
```

Predicates are checked at every compile-time constant fit site: `let`/`var`/
`const` initialization, assignment, arguments, returns, struct fields, array
elements, and parameter defaults. These are rejected during type checking:

```text
error: value 0 does not satisfy the refinement of type Month
error: value 13 does not satisfy the refinement of type SmallMonth
```

Refinement chains check both layers: a failure in the derived predicate names
the derived alias, while a value that passes the derived predicate but fails
the base names the base alias. Layout, size, and type identity remain the base
scalar's; the predicate is compile-time metadata only.

What this adds in practice:

- **A reusable domain vocabulary.** `Month` works on function parameters,
  struct fields, and array elements without copying the same condition into
  every `requires` clause.
- **Bad constants do not wait until runtime.** Compare Blood 0.0.27:
  `Percent(101)` compiles and traps at runtime; Goosy rejects the same
  constant during type checking.
- **No runtime checking code.** That is the essential difference from a
  runtime validation helper.

It also has a clear boundary: **only compile-time constants are checked**.
`let x: Month = runtime_value;` does not trap; there is no `.check` method, no
SMT solver, and no integration with `match` exhaustiveness. Runtime inputs
still need ordinary `if` or validation helpers.

## 6. Putting it together

This program combines authority, static mock wiring, explicit handles, and
refinements:

```goose
import std;

cap Clock;
cap Fs;

fn Clock::now() -> u64 uses { Clock } { return 100; }
fn Fs::write(v: u64) -> u64 uses { Fs } { return v + 1; }
fn FixedClock::now() -> u64 { return 7; }
fn MemFs::write(v: u64) -> u64 { return v + 2; }

fn save(v: u64) -> u64 uses { Fs, Clock } {
    return Fs::write(v) + Clock::now();
}

fn test_save(v: u64) -> u64 provide { Clock = FixedClock, Fs = MemFs } {
    return Fs::write(v) + Clock::now();
}

fn read_with<Read>() -> u64 uses { Clock } { return Read(); }
fn read_without<Read>() -> u64 { return Read(); }

type Month = u8 where self >= 1 && self <= 12;
type SmallMonth = Month where self <= 6;

fn quarter(m: Month) -> u8 { return (m - 1) / 3 + 1; }

fn main() uses { Clock, Fs } {
    let m: Month = 12;
    let s: SmallMonth = 6;
    print("real ", save(5), " mock ", test_save(5), "\n");
    print("handle ", read_with(Clock::now), " ",
          read_with(FixedClock::now), " ",
          read_without(FixedClock::now), "\n");
    print("values ", m, " ", s, " ", quarter(5), "\n");
}
```

Output:

```text
real 106 mock 14
handle 100 7 7
values 12 6 2
```

The generated C contains no capability tables, mock containers, handler frames,
or refinement checks; function layout and calling convention remain Goose's.

## 7. Boundaries: when to use Goose's existing tools

| Need | Better tool |
|---|---|
| Index, length, and range entry/exit conditions | Goose `requires` / `ensures` |
| Removing bounds checks, `abortfree` / `checkfree` proofs | Goose `checkfree`, `abortfree`, `--claims` |
| Marking which external authorities a call tree uses | Goosy `cap` + `uses` |
| Zero-cost implementation replacement within a lexical scope | Goosy `provide` |
| Caller chooses implementation while blocking effectful handles from pure code | Goosy explicit handles + `uses` |
| Naming a scalar domain concept and rejecting bad constants | Goosy `type ... where` |
| Validating runtime input, complex relations, or mutable data | Ordinary Goose code / `requires`; refinements are constants-only |

What remains deliberately unimplemented: free effect-row variables and
effect-polymorphic function types independent of generic function values,
runtime refinement checks, algebraic-effect handlers and continuations, and
stateful layer lifecycles. Those either need runtime representation or a
larger semantics/type-system expansion; Goosy adopts only the parts that can
be statically erased.

## 8. Reproducing it

From `goosy/`:

```bash
cmake -B build -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build build

./build/goosy run samples/36_goosy_contracts.goose
./build/goosy run test/typing/goosy_capabilities.goose
./build/goosy run test/typing/goosy_refinements.goose
./build/goosy run test/typing/goosy_explicit_handles.goose

./build/goosy --check test/errors_tc/goosy_cap_missing_use.goose
./build/goosy --check test/errors_tc/goosy_cap_handle_missing_use.goose
./build/goosy --check test/errors_tc/goosy_refine_field.goose
./build/goosy --check test/errors_tc/goosy_refine_alias_chain.goose
```

Full rules are in [`goosy.md`](goosy.md), the detailed Goose/Goosy comparison
is in [`goosy-beyond-goose.md`](goosy-beyond-goose.md), and the design lineage
and trade-offs are in [`blog-scala-blood-goosy.md`](blog-scala-blood-goosy.md).
A Chinese edition of this post is at
[`blog-goosy-beyond-goose.md`](blog-goosy-beyond-goose.md).

## 9. Conclusion

Goose's value is a no-heap, predictable, zero-cost abstraction model; Goosy
does not break that foundation. Instead it turns three facts previously
maintained by convention into erasable compile-time checks:

> **Authority goes into the signature, implementations are wired statically at
> the boundary, and domain invariants hang off the type name.**

The direct benefits for users are: code review sees authority boundaries
immediately; test substitution does not pollute signatures or rewrite global
state; bad constants are rejected at compile time. And as for runtime cost,
all of it stops in the compiler front end.

## Update: what Goosy can now do that Goose 2026.6 cannot (or does less cleanly)

The capability system has grown past the first showcase. The new pieces stay
in the same erasable, front-end-only envelope, while making the boundary
between Goosy and Goose 2026.6 sharper:

- **Capability interfaces with explicit operation signatures.** Goose 2026.6
  has `requires`/`ensures` and claims for value/abort properties, but no way to
  declare an authority interface once and require every provider to expose
  matching operations. Goosy now supports
  `cap Clock { fn now() -> u64; }`, checks default and `provide` targets
  against every operation even when uncalled, and reports missing or
  incompatible operations at declaration time.
- **Capability contract refinement.** Refined scalar aliases
  (`type Port = u32 where ...`) are now part of interface operation
  parameters and returns. An implementation using plain `u32` cannot silently
  weaken a `Port` contract; calls through default/provided implementations keep
  the compile-time refinement check. Goose's `requires`/`ensures` cannot attach
  a reusable named scalar contract to every interface implementation this way.
- **Local lexical `provide` and capability bundles.** `provide { Clock = Mock } { ... }`
  scopes a static redirection to a block and lets nested functions inherit it;
  `cap Io = { Clock, Fs };` names reusable capability bundles, and
  `provide { Io = MockIo }` binds a whole bundle to one namespace after
  checking every member. Goose 2026.6 can only pass carefully threaded
  function values or use runtime switches for the same substitution.
- **Effect-polymorphic generic handles.** `uses { F }` expands per
  instantiation to the capabilities of the function value bound to `F`:
  `apply(MockClock::now)` can be called from a pure function while
  `apply(SystemClock::now)` requires `Clock`. Goose's generic function values
  carry types, not capability requirements.
- **Contextual function bounds.** `F: fn() -> u64 uses { Clock }` puts a
  capability upper bound on a generic function parameter; the bound is checked
  at instantiation and rejects a handle using undeclared capabilities. Because
  Goose function values are compile-time entities, this is the sound,
  zero-runtime form of Scala-style contextual function types in Goose.
- **Capability audit inside `--claims`.** Goosy extends the existing Goose
  `--claims` / `--claims-json` report with `uses`, `provide`, capability calls
  and redirects instead of creating a competing report. Goose 2026.6's
  `effects` column reports runtime effects such as printing/threads/C calls; it
  cannot answer which declared authority a function requires or which lexical
  provider resolved a call.
- **Refinement evaluation and diagnostics.** Immutable locals and constant
  expressions propagate into refinement fit sites; conservative range and
  boolean analyses reject clearly unsatisfiable predicates and warn on
  redundant/tautological ones. Goose's contract prover works on
  `requires`/`ensures` and array/abort facts, not reusable scalar domain
  aliases checked at every fit site.

None of these adds a heap, runtime dictionary, vtable, dispatch table, handler
frame, ABI change, or runtime refinement trap. The boundary is explicit:
Goosy is stronger at **static capability/context contracts and scalar domain
contracts**, while Goose remains stronger for array bounds, length and abort
proofs (`requires`/`ensures`, claims, `abortfree`/`checkfree`). Free effect-row
variables, capability algebra/projection, graph provenance, and conservative
inference are the next planned stages (M6–M9).

See the bilingual tutorial
([English](tutorial-capabilities-en.md), [中文](tutorial-capabilities-zh.md))
and the capability-system synthesis
[`goosy-capability-system-spec.md`](goosy-capability-system-spec.md).
