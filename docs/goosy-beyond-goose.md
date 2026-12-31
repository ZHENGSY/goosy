# What Goosy can do that Goose cannot

**Author:** Simon Zheng.

Companion blogs: [Goosy: What You Gain on Top of Goose's Zero-Runtime-Cost Model](blog-goosy-beyond-goose-en.md) (English) and
[Goosy：在 Goose 的零运行时成本上，多得到的是什么](blog-goosy-beyond-goose.md) (Chinese).

This note is a practical comparison of Goose and Goosy. It asks two
questions for each Goosy extension:

1. What can Goosy enforce or express that Goose has no compiler-level way to
   express?
2. Where Goose can already achieve the same result, what becomes more direct
   or less error-prone in Goosy?

The comparison covers Goosy's extensions: capability contracts
(`cap`, `uses`), capability interfaces and contract refinement, static
provision (`provide`, local blocks, capability bundles), explicit and
effect-polymorphic handles, contextual function bounds, claims-integrated
audit, and scalar refinement aliases (`where`). Goose's own contracts, proofs,
linear handles, and memory model are unchanged and are still the right tool
for their jobs.

## At a glance

| Need | Goose | Goosy |
|---|---|---|
| State in a signature that a function may use a clock or filesystem | Convention, naming, or review; no compiler-enforced authority declaration | `fn f() uses { Clock, Fs }`; callers must declare or `provide` the capability |
| Prove a helper does not reach an external authority | Not expressible as a checked property | A missing `uses` entry is a typecheck error |
| Swap an implementation for a scope without runtime dispatch | Pass functions/structs through every layer, or use a global switch | `fn f() provide { Clock = FixedClock }` redirects `Clock::op` lexically at compile time |
| Reject an effectful function value passed to a pure higher-order function | No capability information on function values | Checked when the generic callee is instantiated |
| Give a scalar domain concept a reusable name and invariant | Per-function `requires` / `ensures`, assertions, or helper functions | `type Month = u8 where self >= 1 && self <= 12;`, checked at all constant fit sites |
| Narrow an existing domain type | Repeat the condition at each use site | `type SmallMonth = Month where self <= 6;` |
| Check array bounds, lengths, aliasing, and abort-freedom at compile time | `requires`, `ensures`, `checkfree`, `abortfree`, claims/proofs | Unchanged; Goosy does not replace these |

All Goosy additions are front-end metadata. They do not add a heap, change a
value layout, alter a function ABI, or generate dispatch tables, handler
frames, or runtime refinement checks. Goosy programs keep Goose's
no-heap/data-stack model and whole-program C backend.

## 1. Capability contracts: authority becomes visible and checked

Goose can express what a function takes and returns, and its `requires` /
`ensures` clauses describe values and lengths. It has no signature-level
statement of which external authority a body may use, and no call-site check
that a callee stays within that authority. A helper that calls a clock or
filesystem function compiles the same as a pure helper.

Goosy makes the authority part of the function contract:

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

Trying to call `Clock::now()` from a function that does not declare `Clock`
fails during type checking:

```text
error: call to Clock::now requires capability Clock, which is not declared in
the uses of main and not provided here
```

What this enables that Goose cannot express directly:

- **An auditable dependency boundary.** A domain or math module can be
  written with no `uses` clause and a reviewer knows the compiler rejected
  any clock, filesystem, network, or other capability call in its body.
- **Refactor alarms.** Adding `Clock::now()` deep inside a helper forces
  every caller up the chain to declare `uses { Clock }` or discharge it with
  `provide`. In Goose the same edit would compile silently.
- **Capability shape, not just "effectful".** `uses { Fs }` does not satisfy
  a call that requires `Clock`; capabilities are matched by name.
- **Effect checking at generic instantiation.** A capability-using function
  value passed to a generic parameter is checked when the callee is
  instantiated, including through overload/tag-dispatch arms.

The declaration is an explicit over-approximation: Goosy does not infer a
minimal capability bundle, and the clause has no runtime representation.

## 2. Static provision: lexical wiring without a runtime container

Goose can already parameterize code with function values or structs holding
function values. Doing that per dependency, however, means forwarding
handles through every intermediate signature; the other common option is a
mutable global switch, which is runtime state and can silently affect code
outside the intended test.

Goosy's `provide` clause binds capabilities to implementation namespaces for
a function body, including nested functions declared inside it:

```goose
cap Clock;
cap Fs;

fn Clock::now() -> u64 uses { Clock } { return 100; }
fn Fs::write(v: u64) -> u64 uses { Fs } { return v + 1; }

fn FixedClock::now() -> u64 { return 7; }
fn MemFs::write(v: u64) -> u64 { return v + 2; }

fn test_save(v: u64) -> u64 provide { Clock = FixedClock, Fs = MemFs } {
    return Fs::write(v) + Clock::now();       // statically resolves to the fakes
}

fn nested_mock() -> u64 provide { Clock = FixedClock } {
    fn inner() -> u64 uses { Clock } {
        return Clock::now();                  // outer provide applies to inner
    }
    return inner();
}
```

`main() uses { Clock, Fs }` can still call the real `save(5)`, while
`test_save(5)` prints the fake result without any runtime switch. The
resolution is compile-time name resolution:

- `Cap::op(...)` in the providing scope becomes `Impl::op(...)`;
- if `Impl` does not declare `op`, type checking fails instead of falling
  back to the real implementation;
- unknown capabilities or namespaces, duplicate clauses, and `provide` on an
  `extern fn` are rejected before code generation.

The practical gain over Goose is that a test boundary can replace
implementations for the code inside the provider without changing the
signatures of intermediate helpers, creating dictionaries, or dispatching at
runtime. The limit matters as much as the feature: `provide` is lexical, not
a dynamic DI container. It does not rewrite a separately checked top-level
callee. Use a nested function when the helper lives inside the provider, or
an explicit handle when the caller must choose the implementation.

## 3. Explicit handles: the caller picks, and purity stays checkable

Goosy does not implement full effect-set polymorphism. For "caller chooses
the implementation" APIs it supports an ordinary generic function value used
as an explicit handle, combined with the `uses` check:

```goose
cap Clock;

fn SystemClock::now() -> u64 uses { Clock } { return 10; }
fn MockClock::now() -> u64 { return 20; }

// The callee declares the capability any handle may need.
fn read_with<Read>() -> u64 uses { Clock } { return Read(); }

// A pure callee accepts only handles whose body needs no undeclared capability.
fn read_without<Read>() -> u64 { return Read(); }

fn main() uses { Clock } {
    print(read_with(SystemClock::now), " ",
          read_with(MockClock::now), " ",
          read_without(MockClock::now), "\n");   // 10 20 20
}
```

Goose has generic function values and whole-program instantiation, but its
function values carry types, not capability requirements. Goosy adds the
missing part of the contract:

- a pure function value can be passed where an effectful handle is expected
  (`read_with(MockClock::now)` is accepted);
- an effectful function value passed to a pure callee is rejected when the
  callee is instantiated (`read_without(SystemClock::now)` fails);
- the implementation is chosen explicitly at the call site, with no implicit
  search, dictionary, or dispatch table.

The conservative side is intentional: `read_with` still declares
`uses { Clock }` even when called with the pure `MockClock::now`. Full
effect-set polymorphism would infer or parameterize that set; it is deferred.

## 4. Scalar refinements: named domain invariants on constants

Goose's `requires` and `ensures` are excellent for function-level
obligations over indices, lengths, and results, and the compiler can prove
many of them or emit checks for the rest. They are not a reusable named
type constraint that follows a scalar value through every binding site.

Goosy adds refinement aliases over integer, float, and bool scalars:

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

The predicate is checked on compile-time constants at every fit site:
`let`/`var`/`const` initialization, assignment, arguments, returns, struct
fields, array elements, and parameter defaults. A constant that violates it
is a compile-time error, including inside a struct literal or a return
expression:

```text
error: value 0 does not satisfy the refinement of type Month
error: value 13 does not satisfy the refinement of type SmallMonth
```

Refinement chains require both predicates; a value failing the derived
predicate reports the derived alias, while a value that passes it but fails
the base reports the base alias. Layout, size, and type identity remain the
base scalar's.

What this adds over Goose's tools:

- a reusable domain vocabulary (`Month`, `SmallMonth`, `Ratio`) that survives
  through parameters, fields, and array elements without restating a
  `requires` list at every function;
- immediate rejection of invalid constants without inserting a runtime check;
- a deliberate compile-time counterpart to a runtime-checked type. Blood
  0.0.27 accepts `Percent(101)` and traps at runtime; Goosy rejects the same
  constant during type checking.

What it does not add: checks on non-constant values, a runtime `.check`
method, an SMT solver, or exhaustiveness integration. When an input arrives
at runtime, keep using ordinary checks, `requires`, or a validating helper.
For relational and length properties, Goose's contracts and proof machinery
remain stronger than a scalar `where` predicate.

## 5. A combined example

The extensions compose without changing the execution model:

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

## 5.1 Capability system update (M1–M5)

After the initial P0–P3 contracts, Goosy added the following capabilities.
None of them is expressible directly in Goose 2026.6's value/abort contract
system, and all remain compile-time-only and erased before code generation:

| Capability | Goosy syntax/mechanism | Why Goose 2026.6 does not cover it |
|---|---|---|
| Local lexical provision | `provide { Cap = Impl } { ... }` | Goose has no capability/namespace redirection; mocks require threaded function values or runtime switches. |
| Operation conformance | Interface/namespace operation checks even when uncalled | Goose `requires`/`ensures` describe value properties, not provider namespace operation completeness. |
| Claims-integrated audit | `uses`/`provide`/capability calls in `--claims` and `--claims-json` | Goose claims report runtime `effects` (prints, threads, C calls) and abort facts, not declared authority or lexical provider resolution. |
| Named capability bundles | `cap Io = { Clock, Fs };` and bundle `provide` | No capability set algebra or bundled provider binding in Goose 2026.6. |
| Effect-polymorphic handles | `fn apply<F>() uses { F }` expands per instantiation | Goose generic function values carry types, not capability requirements. |
| Capability interfaces | `cap Clock { fn now() -> u64; }` | No static trait/interface operation contract attached to authority declarations in Goose; no runtime dictionary is added either. |
| Contract refinement | refined types on interface operation parameters/returns | Refined named scalar contracts are not part of Goose provider conformance; implementations cannot silently weaken `Port` to `u32`. |
| Contextual function bounds | `F: fn(...) -> R uses { Clock }` | Goose function type bounds are documentation only; Goosy enforces the capability upper bound at instantiation. |

Remaining planned stages (M6–M10) are documented in
[`goosy-capability-system-spec.md`](goosy-capability-system-spec.md) and
[`goosy-roadmap.md`](goosy-roadmap.md): capability graph/provenance,
finite algebra/projection, conservative inference, effect-row research, and
ergonomics.

## 6. When to use Goose contracts instead

Goosy's additions are complementary to Goose's existing verification tools:

| Problem | Best tool |
|---|---|
| Index/length/range preconditions and postconditions | Goose `requires` / `ensures` |
| Proving bounds checks away, abort-free / check-free guarantees | Goose `checkfree`, `abortfree`, `--claims` |
| Exposing which external authority a call tree may use | Goosy `cap` + `uses` |
| Replacing implementations in a lexical test/provider scope with zero runtime dispatch | Goosy `provide` |
| Letting a caller choose an implementation while checking purity at instantiation | Goosy explicit handle + `uses` |
| Naming a scalar domain type and rejecting bad constants everywhere | Goosy `type ... where` |
| Validating runtime input values | Ordinary Goose code / `requires`; Goosy refinements are constants-only |

Remaining Goosy limits:

- `uses` is explicit, not inferred, and not full effect-set polymorphism;
- `provide` is lexical and does not rewrite separately checked top-level
  callees;
- refinements cover scalar constants only;
- there are no runtime algebraic-effect handlers, continuations, or layer
  lifecycles.

## 7. Verifying the behavior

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

Related references:

- [`goosy.md`](goosy.md): complete syntax, checking rules, and diagnostics;
- [`blog-scala-blood-goosy.md`](blog-scala-blood-goosy.md): the Blood/Scala
  design lineage and what was left out;
- [`../samples/36_goosy_contracts.goose`](../samples/36_goosy_contracts.goose)
  and [`../samples/44_blood_nested_layers.goose`](../samples/44_blood_nested_layers.goose):
  runnable end-to-end examples.
