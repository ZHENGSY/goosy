# Lean Goosy in Y minutes

A compact tour of Goosy — a Goose fork with compile-time-only capability
contracts, scalar refinements, static provision, and effect-polymorphic
handles. Everything here is checked by the front end and erased from generated
C: no heap, no runtime capability dictionary, no dispatch table, no handler
frame, and no runtime refinement trap.

Run snippets with `./build/goosy run file.goose` from the `goosy/` directory.
For the full language tour see [`../samples/01_tour.goose`](../samples/01_tour.goose);
for the capability reference see [`goosy.md`](goosy.md) and
[`tutorial-capabilities-en.md`](tutorial-capabilities-en.md).

## 1. Hello, values, and control flow

```goose
fn total(xs: i64[:]) -> i64 {
    var t = 0;
    for x in xs { t += x; }
    return t;
}

fn main() {
    let answer = 42;                 // immutable; `var` is mutable
    var xs: i64[>..] = [];           // grow-only inline array
    for i in 5 { xs.push(i * i); }   // 0, 1, 4, 9, 16
    let label = if answer > 10 { "big" } else { "small" };
    let level = match answer { 0 => "zero", 1..50 => "low", _ => "high" };
    print(label, " ", level, " ", total(xs)); // big low 30
}
```

- `let` is constant, `var` mutable; integer literals adapt to context (`i64`
  by default).
- Arrays are inline packed data: fixed `T[N]`, grow-only `T[>..]`,
  grow-shrink `T[>..<]`, limited `T[..N]`, variable `T[]`; `T[:]` is a
  non-owning slice.
- `if`, `match`, and `block` are expressions; `guard cond else { ... }` must
  leave through `break`/`return`.
- Structs are flat values (`struct Point { x: f64, y: f64 }`); enums are
  closed variants matched exhaustively by `match`.

## 2. Functions, generics, and memory

```goose
import std;

fn larger(a, b) { if a > b { a } else { b } }       // implicit generic
fn exchange<T>(var a: T, var b: T) { let t = a; a = b; b = t; }

struct Point { x: f64, y: f64 }

fn main() {
    var pts: Point[>..] = [];
    pts.push(Point { 1.0, 2.0 });                    // inline struct
    var p .= pts[0];                                 // reference, stable on growth
    p.x += 0.5;
    var text: u8[>..] = [];
    format(text, "points=", pts.len, " first x=", pts[0].x);
    print(text, " ", larger(3, 7));
}
```

- Untyped parameters are generic; `fn f<T>(...)` spells agreement explicitly.
- Data lives on a data stack; references stay valid while grow-only arrays
  grow. No `new`, no GC, no heap.
- Strings are `u8` arrays; `str`/`format` build text, `print` renders values.
- Function values are compile-time parameters (`F(...)`), not runtime pointers.

## 3. Capabilities and `uses`

```goose
cap Clock;
cap Fs;

fn Clock::now() uses Clock -> u64 { return 100; }
fn Fs::write(v: u64) uses Fs -> u64 { return v + 1; }

fn stamp() uses Clock -> u64 { return Clock::now(); }
fn save(v: u64) uses Fs, Clock -> u64 { return Fs::write(v) + Clock::now(); }

// Rejected: call to Clock::now requires capability Clock, which is not
// declared in the uses of pure and not provided here.
// fn pure() -> u64 { return Clock::now(); }

fn main() uses Clock, Fs {
    print(stamp(), " ", save(5)); // 100 106
}
```

- `cap` declares an authority boundary; `Cap::op(...)` is an operation.
- `uses` sits after the parameter list and before `-> Result`, comma-separated
  and non-empty: `fn f() uses Clock, Fs -> u64`.
- `uses` is an explicit over-approximation of required **authority**, not a
  runtime effect row. Runtime behavior stays in Goose `effects`/claims.
- A call is accepted only when the caller declares the capability in `uses` or
  an enclosing `provide` discharges it.

## 4. Scalar refinements

```goose
type Month = u8 where self >= 1 && self <= 12;
type SmallMonth = Month where self <= 6;
type Ratio = f64 where self >= 0.0 && self <= 1.0;

fn quarter(m: Month) -> u8 { return (m - 1) / 3 + 1; }

fn main() {
    let m: Month = 12;               // ok
    // let bad: Month = 13;          // compile error: value 13 does not satisfy ...
    let small: SmallMonth = 6;       // both Month and self <= 6 must hold
    let ratio: Ratio = 0.5;
    print(quarter(m), " ", m, " ", small, " ", ratio);
}
```

- Refinements apply to scalar bases (integers, floats, bool) and keep the exact
  base layout.
- Predicates are checked at compile time on constants, foldable immutable
  locals, and constant expressions; impossible predicates error, redundant ones
  warn.
- Runtime values, mutable variables, and capability results are accepted
  without a runtime trap. Validate untrusted input explicitly with ordinary
  code, `requires`/`ensures`, or `guard`.

## 5. Static provision: `provide`

```goose
cap Clock;

fn Clock::now() uses Clock -> u64 { return 100; }
fn MockClock::now() -> u64 { return 7; }
fn helper() uses Clock -> u64 { return Clock::now(); }

fn pure_now() provide Clock = MockClock -> u64 { return Clock::now(); }

fn main() uses Clock {
    let real = helper();
    var local: u64 = 0;
    provide { Clock = MockClock } {
        local = Clock::now();
        fn nested() uses Clock -> u64 { return Clock::now(); }
        local = local + nested();
    }
    print(real, " ", pure_now(), " ", local, " ", Clock::now()); // 100 7 14 100
}
```

- Function-header form: `fn f() provide Cap = Impl, ... uses ... -> T`; a
  provider must satisfy the capability interface even for uncalled operations.
- Local form keeps braces: `provide { Cap = Impl } { ... }` scopes redirection
  lexically and restores the outer binding afterwards.
- Lexical Provision Boundary: direct calls inside the block and nested
  functions declared in it are redirected; a separately checked top-level
  helper keeps its original binding. Nest providers in nested functions for
  layered adapters.

## 6. Capability interfaces and bundles

```goose
type Port = u32 where self > 0 && self < 65536;

cap Clock { fn now() -> u64; }
cap Net { fn connect(port: Port) -> Port; }
cap Io = { Clock };
cap Full = { Io, Net };

fn Clock::now() uses Clock -> u64 { return 100; }
fn Net::connect(p: Port) uses Net -> Port { return p; }
fn MockFull::now() -> u64 { return 7; }
fn MockFull::connect(p: Port) -> Port { return p; }

fn deploy(p: Port) uses Full -> u64 { return Net::connect(p) + Clock::now(); }

fn test_deploy(p: Port) provide Full = MockFull -> u64 {
    return Net::connect(p) + Clock::now();
}

fn main() uses Full {
    print(deploy(443), " ", test_deploy(443)); // 543 450
}
```

- An interface lists operation signatures; default implementations live in the
  capability namespace (`fn Clock::now`); provided namespaces are checked for
  conformance and refined contracts.
- Bundles flatten recursively to a duplicate-free capability set; member order
  is irrelevant. `provide Io = MockIo` binds every member to one namespace.
- A wider capability set satisfies a narrower requirement (`Full ⊇ Io`).
- Projection/forwarding is an ordinary interface forwarding to another
  capability — no extra syntax.

## 7. Explicit handles, effect polymorphism, and bounds

```goose
cap Clock;

fn Clock::now() uses Clock -> u64 { return 100; }
fn SystemClock::now() uses Clock -> u64 { return 10; }
fn MockClock::now() -> u64 { return 20; }

// Explicit handle: caller chooses the function value.
fn choose<Read>() uses Clock -> u64 { return Read(); }

// `uses F` expands to the captured capabilities of F at each instantiation.
fn twice<G>() uses G -> u64 { return G() + G(); }

// Contextual bound: the passed function's capabilities must stay within Clock.
fn bounded<F: fn() uses Clock -> u64>() uses F -> u64 { return F(); }

fn main() uses Clock {
    let a = choose(MockClock::now);
    let b = twice(SystemClock::now);
    let c = bounded() { Clock::now() }; // trailing block value
    print(a, " ", b, " ", c);           // 20 20 100
}
```

- Explicit handles are ordinary compile-time function-value parameters; there
  is no implicit capability search.
- `uses F` carries a handle's actual capabilities to callers and wrappers; a
  pure caller may pass a pure handle only.
- `F: fn() uses Bound -> T` is a capability upper bound on a generic parameter;
  only the `uses` part of a function type is enforced. Trailing-block values
  participate in the same checks.
- Deferred: free effect-row variables, standalone union/subset constraints, and
  storable function types carrying `uses`.

## 8. Namespaces and capability composition

```goose
namespace app;

cap Clock;

fn app::Clock::now() uses app::Clock -> u64 { return 10; }

fn ::main() uses app::Clock {
    print(app::Clock::now());
}
```

Capabilities, operations, and `provide` targets use Goose qualified names;
multi-segment names are supported.

The same static rules compose with Goose's other features:

```goose
cap Clock;
fn Clock::now() uses Clock -> u64 { return 10; }

coro fn tick() uses Clock yield u64 { yield Clock::now(); }

fn work() uses Clock -> u64 {
    defer { print("cleanup"); }      // capability calls follow enclosing `uses`
    return Clock::now();
}
```

- `coro fn` checks its body's `uses` and propagates requirements through
  construction/resume.
- `defer` bodies use the enclosing function's `uses`.
- Linear handles and capabilities combine: consuming a `linear` value and
  calling an operation both stay statically checked.
- `thread_fn worker() uses Clock { ... }` requires `Clock` at `thread_spawn`.

## 9. Testing with `capkit`

`capkit` is a blessed default package (`import capkit;`) written in ordinary
fixed-capacity Goose code:

```goose
import capkit;

cap Clock;
fn Clock::now() uses Clock -> u64 { return 100; }
fn MockClock::now() -> u64 {
    capkit::record("Clock", "now", "MockClock");
    return capkit::test_clock_now();
}

fn main() uses Clock {
    capkit::reset();
    capkit::set_test_clock(42);
    var t: u64 = 0;
    provide { Clock = MockClock } { t = Clock::now(); }
    var events: u8[>..] = [];
    capkit::report(events);
    print(t, " ", capkit::count(), " ", events[..]);
}
```

- Tracing: `record(cap, op, impl)`, `reset_audit()`, `count()`, `report(out)`.
- Deterministic clock: `set_test_clock`, `advance_test_clock`, `test_clock_now`.
- Mock state: `reset()`, `fs_write/fs_read/fs_writes`,
  `env_set/env_get/env_sets/env_gets`, `stdio_write/stdio_output/stdio_count`.
- It adds no capability data to generated C; state is ordinary package data.

## 10. Inspecting programs and compiler semantics

```bash
./build/goosy check --claims file.goose           # text contract report
./build/goosy check --claims-json file.goose       # JSON contract report
./build/goosy check --hir-json file.goose          # typed HIR + Semantic Facts

python3 tools/capaudit.py snapshot after.json --out surface.json
python3 tools/capaudit.py diff before.json after.json
python3 tools/capaudit.py graph after.json [--dot]
python3 tools/capaudit.py unused after.json
python3 tools/capaudit.py explain after.json save
python3 tools/capaudit.py interface-hash after.json
```

- Claims reports include `uses`, `usesDeclared` (pre-bundle-expansion spelling),
  `provides`, `capabilityCalls`, and `capabilityRedirects`.
- `--hir-json` emits the compiler's P0.2 typed HIR and Semantic Facts slice
  (`goosy-hir-v0`) for tooling, audit/cache integration, and future Core IR
  work; it does not change generated C.
- `tools/capaudit.py` consumes the same `--claims-json` facts for CI diffs,
  provenance explanation, unused-capability checks, and interface hashes.

## 11. What stays explicit or deferred

- `uses` is Authority, not Effect; public contracts stay explicit.
- Refinement predicates check compile-time constants only; no runtime
  refinement traps or SMT solving.
- No implicit capability resolution, runtime handlers/layers, or DI containers.
- Deferred/frozen: free effect-row variables, full row polymorphism, implicit
  inference, runtime input refinement guarantees, refinement-aware
  exhaustiveness, and storable function types carrying `uses`.

See [`goosy-capability-system-spec.md`](goosy-capability-system-spec.md),
[`goosy-roadmap.md`](goosy-roadmap.md), and
[`goosy-compiler-tech-selection.md`](goosy-compiler-tech-selection.md).

中文版：[`goosy-in-y-minutes-zh.md`](goosy-in-y-minutes-zh.md).
