# Goosy capability tutorial (English)

This tutorial covers Goosy's compile-time capability contracts, refinements,
interfaces, capability bundles, effect-polymorphic handles, and contextual function
bounds. All examples are compile-time-only: generated C contains no capability
dictionary, dispatch table, handler frame, or runtime refinement check.

Run examples from the `goosy/` directory with `./build/goosy run file.goose`.

## Which mechanism to use

| Need | Mechanism | Valuable scenario |
|---|---|---|
| Declare external authority boundaries | `cap`, `uses`, capability interfaces | Keep host/IO/database/network authority explicit and auditable at API boundaries |
| Swap implementations for tests or a scope | Function-header `provide Cap = Impl`, local `provide { ... } { ... }` | Deterministic mocks, layered test wiring, static adapters without runtime DI |
| Reuse requirement sets or build profiles | Capability bundles `cap Io = { Clock, Fs };` | Platform profiles (`Io`, `Full`) and `Test`/`Prod` build variants |
| Pass a strategy chosen by the caller | Generic function-value handles, `uses F`, contextual bounds | Higher-order callbacks/wrappers that do not hard-code a concrete capability |
| Give a capability a narrower view | Ordinary capability interface forwarding to another capability | Read-only `Fs` projection exposed as a library boundary |
| Express domain constraints on scalars | Scalar refinements (`where`) + runtime validation where needed | Units/ranges/ports/ratios at constant construction and API contracts |
| Verify what a program may do externally | `--claims`, `--claims-json`, `tools/capaudit.py` | CI API-surface diff, unused-capability checks, provenance explanation |
| Observe mock calls and deterministic state | Blessed `capkit` package (`import capkit;`) | Test-only runtime trace and deterministic clock/Fs/Env/Stdio mocks |
| Consume compiler semantics in tools | `--hir-json` + Semantic Facts JSON | Tooling, audit/cache integration, compiler architecture experiments |

## 1. Capabilities and `uses`

```goose
cap Clock;

fn Clock::now() uses Clock -> u64 { return 100; }

fn stamp() uses Clock -> u64 { return Clock::now(); }

fn main() uses Clock {
    print(stamp(), "\n"); // 100
}
```

A call to a function requiring `Clock` needs `Clock` in the caller's `uses`,
in a lexical outer function's `uses`, or discharged by `provide`. Missing it
is a compile error:

```goose
fn pure() -> u64 { return Clock::now(); } // error: requires capability Clock
```

Placement: `uses` sits after the parameter list and before the result type
(`fn f() uses Clock, Fs -> u64`). The capability list is comma-separated and
non-empty; no braces are used. `uses` is an explicit over-approximation, not
inferred from the body. It models authority, not runtime behavior: keep
runtime `effects`/claims separate. Valuable cases are module/API boundaries
where a caller or reviewer must see every external authority a function may
reach without paying for runtime evidence.

## 2. Scalar refinements

```goose
type Month = u8 where self >= 1 && self <= 12;

fn main() {
    let m: Month = 12;       // ok
    // let bad: Month = 13;  // error: value 13 does not satisfy Month
    print(m, "\n");
}
```

Refinements check compile-time constants at all fit sites, including
immutable locals and constant expressions. Clearly impossible predicates are
errors, and redundant/tautological predicates are warnings.

Advanced rules:

- Chains (`type SmallMonth = Month where self <= 6;`) require both predicates;
  the diagnostic names the failing alias.
- The predicate language is deliberately small and compile-time; runtime
  inputs are accepted without a runtime trap. Use `requires`/`ensures` or
  ordinary validation for untrusted runtime values (see section 10).
- Refinement contracts on capability operations must match structurally; this
  is conservative alias matching, not a general SMT/implication checker.

## 3. `provide`: static implementation selection

```goose
cap Clock;
fn Clock::now() uses Clock -> u64 { return 100; }
fn MockClock::now() -> u64 { return 7; }

fn test_clock() provide Clock = MockClock -> u64 {
    return Clock::now(); // resolves at compile time to MockClock::now()
}

fn main() uses Clock {
    print("real ", Clock::now(), " mock ", test_clock(), "\n");
    var local: u64 = 0;
    provide { Clock = MockClock } {
        local = Clock::now(); // local lexical provide
    }
    print("local ", local, "\n");
}
```

Output:

```text
real 100 mock 7
local 7
```

`provide` is lexical name resolution, not a runtime layer. It does not rewrite
a separately checked top-level helper called from inside the scope.

Canonical syntax:

```goose
fn f() provide Clock = MockClock, Fs = MockFs uses Clock, Fs -> u64 { ... }
```

- Function-header `provide` bindings come after the parameter list and before
  `uses` and `-> ReturnType`; multiple bindings are comma-separated.
- The local statement form stays `provide { Clock = MockClock } { ... }`;
  its braces are the lexical scope boundary.
- Provider conformance is checked statically; a provider missing an operation,
  or using an incompatible signature, is rejected even when the operation is
  never called.
- Valuable scenarios: deterministic test clocks/filesystems, replacing a
  network or storage adapter around a test scope, and compile-time wiring of
  nested provider layers (see section 9). Avoid wrapping a separately checked
  helper when you expect the helper body itself to be redirected: use a
  nested function or an explicit function-value handle instead.

## 4. Capability interfaces and contract refinement

```goose
type Port = u32 where self > 0 && self < 65536;

cap Network {
    fn connect(port: Port) -> Port;
}

fn Network::connect(p: Port) uses Network -> Port { return p; }
fn MockNetwork::connect(p: Port) -> Port { return p; }

fn test() provide Network = MockNetwork -> Port {
    return Network::connect(80);
}

fn main() uses Network {
    print(Network::connect(443), " ", test(), "\n");
}
```

- A provider namespace must expose every declared operation with a compatible
  signature and refinement contract, even if the provider never calls it.
- `MockNetwork::connect(p: u32)` is rejected because it weakens `Port`.
- `Network::connect(0)` is rejected by the `Port` refinement check.

Interface details:

- Default implementations live in the capability namespace (`fn Network::connect`).
- Operation parameter names are documentation; overloads of one operation name
  form one parametric operation, and every operation is checked for provider
  conformance even if uncalled.
- An interface may have no default implementation and rely on `provide`.
- Valuable scenario: stable capability boundaries across packages and
  test/prod implementations while preserving refined contracts such as `Port`.

## 5. Named capability bundles and bundles

```goose
cap Clock;
cap Fs;
cap Io = { Clock, Fs };

fn Clock::now() uses Clock -> u64 { return 100; }
fn Fs::write(v: u64) uses Fs -> u64 { return v + 1; }

fn MockIo::now() -> u64 { return 7; }
fn MockIo::write(v: u64) -> u64 { return v + 2; }

fn save(v: u64) uses Io -> u64 { return Fs::write(v) + Clock::now(); }
fn test_save(v: u64) provide Io = MockIo -> u64 {
    return Fs::write(v) + Clock::now();
}

fn main() uses Io {
    print(save(5), " ", test_save(5), "\n"); // 106 14
}
```

Capability bundles expand recursively in `uses`; bundle `provide` binds every member
to the same implementation namespace (`Io = MockIo` means `Clock = MockIo,
Fs = MockIo`).

Detailed bundle behavior and scenarios:

- Nested bundles flatten to a flat, duplicate-free capability set; member order
  does not matter (`cap N1 = { A, B, C };` and `cap N2 = { C, A, BC };` are
  equivalent when `BC = { B, C }`).
- Cycles and unknown members are rejected; an empty bundle (`cap Pure = {};`)
  can be used in `uses` but cannot be provided.
- Bundle provide expands conformance checks to every member implementation.
- Valuable scenarios: a platform bundle (`cap Io = { Clock, Fs };`) reused by
  many functions, or build-variant bundles (`cap Test = { Clock, Fs };`,
  `cap Prod = { Test };`) selecting mocks in tests with one `provide` binding.
- Projection/forwarding can be expressed as an ordinary capability interface
  without new syntax:

  ```goose
  cap ReadOnlyFs { fn read(v: u64) -> u64; }
  fn ReadOnlyFs::read(v: u64) uses Fs -> u64 { return Fs::read(v); }
  ```

  `ReadOnlyFs` exposes only the read authority; a mock can later replace it
  with `provide ReadOnlyFs = MemReadOnlyFs`.

## 6. Effect-polymorphic handles and contextual bounds

```goose
cap Clock;

fn Clock::now() uses Clock -> u64 { return 100; }
fn MockClock::now() -> u64 { return 7; }

// F's actual capability set is carried through uses F.
fn apply<F>() uses F -> u64 { return F(); }

// A contextual bound restricts what may be passed to F.
fn bounded<F: fn() uses Clock -> u64>() uses F -> u64 {
    return F();
}

fn pure() -> u64 { return apply(MockClock::now); } // no capability needed

fn main() uses Clock {
    print(apply(Clock::now), " ", pure(), " ",
          bounded(Clock::now), " ", bounded(MockClock::now), "\n");
}
```

Output:

```text
100 7 100 7
```

`apply(SystemClock::now)` in a pure caller is rejected because the
instantiation needs `Clock`. Passing a function using `Fs` to `bounded` is
rejected because it exceeds the bound `uses Clock`.

Details that matter for advanced use:

- `uses F` expands to the capabilities of the function value bound to `F` at
  each instantiation; pure handles need no permission, effectful handles
  fail at pure call sites.
- A contextual bound `F: fn() uses Clock -> u64` is a **capability upper
  bound**: the actual function value's effective capabilities must be a
  subset of `Clock`. The parameter/result shape remains documentation in Goose
  function types; only the `uses` portion is enforced.
- The contextual bound does not add capabilities to the caller implicitly:
  `uses F` (or an explicit `uses`) is still what carries the instantiation's
  requirements to the caller.
- Block/trailing function values and nested generic forwarding participate in
  the same checks; this is the first pragmatic slice of effect polymorphism.
- Valuable scenarios: retry/logging/transaction-style wrappers that accept the
  capability-using strategy from the caller, higher-order library helpers that
  must not demand more authority than allowed, and explicit strategy handles
  where no runtime function pointers or dictionaries exist.
- `provide` can discharge the effective requirements of an effectful
  instantiation at the call site; full row variables, union/subset constraints,
  and storable function types carrying `uses` remain deferred.

## 7. Inspecting contracts with claims

```bash
./build/goosy check --claims test/typing/goosy_local_provide.goose
./build/goosy check --claims-json test/typing/goosy_local_provide.goose
```

Functions with capability metadata include `uses`, `uses decl` (source
spelling before bundle expansion), `provide`, `cap call`, and `cap op` in text
(or `uses`, `usesDeclared`, `provides`, `capabilityCalls`,
`capabilityRedirects` in JSON). Existing runtime `effects` and abort/claim
information stay in the same report.

External tooling in `tools/capaudit.py` can snapshot and diff this capability
surface between versions:

```bash
./build/goosy check --claims-json file.goose > after.json
python3 tools/capaudit.py snapshot after.json --out surface.json
python3 tools/capaudit.py diff before.json after.json
```

External tooling supports the whole audit workflow:

```bash
python3 tools/capaudit.py graph after.json             # text graph
python3 tools/capaudit.py graph after.json --dot       # DOT for Graphviz
python3 tools/capaudit.py unused after.json            # unused declarations
python3 tools/capaudit.py explain after.json save      # resolution/provenance
python3 tools/capaudit.py interface-hash after.json    # stable interface hashes
```

Valuable scenarios: CI reports when a function contract changes (`diff`),
reviewing why a function requires a capability (`explain`), finding declared
capabilities with no capability call/redirect (`unused`), and tracking
capability-interface compatibility (`interface-hash`). These tools consume the
same `--claims-json` facts; they do not add a second semantic interpretation.

### Typed HIR and Semantic Facts

`goosy check --hir-json file.goose` emits the compiler-internal P0.2 slice:
Typed HIR declarations/capability/refinement metadata plus Semantic Facts
(`goosy-hir-v0` JSON). It is for tools, audit/cache integration, and future
Core IR work; it is not a runtime feature and does not change generated C.
`tools/hir_check.py` validates it against `--claims-json` and the transition
fixture. See
[`goosy-compiler-tech-selection.md`](goosy-compiler-tech-selection.md).

## 8. Namespaced capabilities and multi-module boundaries

```goose
namespace app;

cap Clock;

fn app::Clock::now() uses app::Clock -> u64 { return 10; }

fn ::main() uses app::Clock {
    print(app::Clock::now(), "\n");
}
```

Capability names and operations follow Goose qualified names: a capability can
live in a namespace, calls use qualified `ns::Cap::op(...)`, and `uses`/`provide`
use the same qualified capability/provider names. Multi-segment chained names
are supported.

Valuable scenarios: a shared library owns `app::Clock` while the application
uses `::Clock`; separate subsystems avoid name collisions; qualified provider
namespaces keep adapter identity explicit in large multi-module programs.

## 9. Lexical provision boundary and layered providers

```goose
cap Clock;
fn Clock::now() uses Clock -> u64 { return 100; }
fn MockClock::now() -> u64 { return 7; }
fn helper() uses Clock -> u64 { return Clock::now(); }

fn main() uses Clock {
    let real = helper();
    var redirected: u64 = 0;
    var inherited: u64 = 0;
    provide { Clock = MockClock } {
        redirected = Clock::now();
        fn nested() uses Clock -> u64 { return Clock::now(); }
        inherited = nested();
    }
    print(real, " ", redirected, " ", inherited, " ", Clock::now(), "\n");
}
```

Output:

```text
100 7 7 100
```

The boundary rules are semantic, not implementation details:

- Direct calls inside the local block are redirected.
- A nested function declared inside the block inherits the binding.
- A separately checked top-level helper (`helper`) keeps its original binding
  `Clock::now`; a caller's `provide` never retroactively rewrites it.
- After the block ends, the outer binding is restored.
- Header `provide` binds for the function body and nested functions declared in
  it, but not for independently checked external helpers.

For layered adapters, nest providers in nested functions. For example an outer
function can `provide Host = MockHost` while its nested `route` helper adds
`provide Http = MockHttp`; each provider implementation may itself require
capabilities, so declare or provide those in the enclosing scope as well.
Valuable scenarios: layered test doubles (host/transport/TLS/task layers),
static adapters without runtime service containers, and isolating mock wiring
to one lexical scope.

## 10. Refinement trust boundary and runtime validation

```goose
type PositiveInt = i32 where self > 0;

cap Source { fn read() -> PositiveInt; }

fn Source::read() uses Source -> PositiveInt {
    var runtime_value: i32 = -1;
    return runtime_value; // accepted: refinements check compile-time constants only
}
```

Read the boundary carefully:

- Refinements check compile-time constants, immutable locals whose values fold,
  and constant expressions at fit sites. Literal mistakes such as `Port = 0`
  are rejected.
- Runtime values, mutable variables, call results, and external inputs are
  accepted by the refined type without a runtime trap. A capability operation
  returning a refined result is a trusted contract assertion, not a runtime
  proof.
- Interface contract matching checks structural equality of refinement
  contracts, not general implication/subtyping between predicates.
- Valuable scenarios: use refinements for domain modelling at documented
  constant sites and API contracts (ports, months, ratios, units), while using
  ordinary runtime checks, `requires`/`ensures` clauses, `guard`, or explicit
  validation for untrusted runtime input. Do not treat refinements as a
  sandbox or runtime input validator.
- If a runtime value must satisfy a predicate before use, validate it
  explicitly and return/assign a value of the refined type only at a trusted
  boundary; document that boundary in `requires`/`ensures` or surrounding code.

## 11. Testing and mocking with `capkit`

`capkit` is a blessed default package (`import capkit;`) made of ordinary
fixed-capacity Goose code. It offers deterministic test support for providers
without adding capability data to the generated runtime:

```goose
import capkit;

cap Clock { fn now() -> u64; }
fn Clock::now() uses Clock -> u64 { return 100; }
fn MockClock::now() -> u64 {
    capkit::record("Clock", "now", "MockClock");
    return capkit::test_clock_now();
}
fn stamp() uses Clock -> u64 { return Clock::now(); }

fn main() uses Clock {
    capkit::reset();
    capkit::set_test_clock(42);
    var mock: u64 = 0;
    provide { Clock = MockClock } { mock = Clock::now(); }
    var events: u8[>..] = [];
    capkit::report(events);
    print(stamp(), " ", mock, " ", capkit::count(), "\n");
    print(events[..]);
}
```

Key APIs:

- Tracing: `record(cap, op, impl)`, `reset_audit()`, `count()`, `report(out)`.
- Deterministic clock: `set_test_clock`, `advance_test_clock`, `test_clock_now`.
- Mock state: `reset()` resets all; `fs_write/fs_read/fs_writes`,
  `env_set/env_get/env_sets/env_gets`, `stdio_write/stdio_output/stdio_count`.

Valuable scenarios: asserting which provider namespace answered a redirected
call (`capkit::report`), deterministic time-dependent tests, reproducing
multi-step Fs/Env/Stdio mock interactions, and testing production vs test
bundles with one provider namespace (`samples/47_goosy_capkit_trace.goose`,
`samples/48_goosy_capkit_mocks.goose`). The buffer state is ordinary fixed-size
package data and uses resettable state; it is not a capability dictionary or
runtime dispatch layer.

## 12. What stays explicit and deferred

- `uses` is a capability requirement (authority), not a computational effect
  row; runtime behavior remains in ordinary `effects`/claims.
- Public API contracts stay explicit; no implicit Scala-style resolution or
  global capability search.
- Refinement checks are compile-time constants only; runtime input validation
  stays in ordinary code / `requires` / `ensures` / `guard`.
- Implemented advanced pieces on the curated model: capability interfaces and
  provider conformance, capability bundles and forwarding interfaces, local
  lexical `provide`, effect-parameter `uses F`, contextual function bounds,
  refinement contracts on operations, claims/capaudit, blessed `capkit`, and
  the compiler HIR/Semantic Facts slice.
- Deferred/frozen: free effect-row variables, full row polymorphism outside
  generic function values, implicit capability inference, runtime handlers/DI
  layers, runtime refinement traps/SMT solving, refinement-aware
  exhaustiveness, and storable function types carrying `uses`. See
  [`goosy-capability-system-spec.md`](goosy-capability-system-spec.md),
  [`goosy-roadmap.md`](goosy-roadmap.md), and
  [`goosy-compiler-tech-selection.md`](goosy-compiler-tech-selection.md).

中文版：[`tutorial-capabilities-zh.md`](tutorial-capabilities-zh.md).
