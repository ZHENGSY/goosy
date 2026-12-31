# Goosy capability tutorial (English)

This tutorial covers Goosy's compile-time capability contracts, refinements,
interfaces, capability bundles, effect-polymorphic handles, and contextual function
bounds. All examples are compile-time-only: generated C contains no capability
dictionary, dispatch table, handler frame, or runtime refinement check.

Run examples from the `goosy/` directory with `./build/goosy run file.goose`.

## 1. Capabilities and `uses`

```goose
cap Clock;

fn Clock::now() -> u64 uses { Clock } { return 100; }

fn stamp() -> u64 uses { Clock } { return Clock::now(); }

fn main() uses { Clock } {
    print(stamp(), "\n"); // 100
}
```

A call to a function requiring `Clock` needs `Clock` in the caller's `uses`,
in a lexical outer function's `uses`, or discharged by `provide`. Missing it
is a compile error:

```goose
fn pure() -> u64 { return Clock::now(); } // error: requires capability Clock
```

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

## 3. `provide`: static implementation selection

```goose
cap Clock;
fn Clock::now() -> u64 uses { Clock } { return 100; }
fn MockClock::now() -> u64 { return 7; }

fn test_clock() -> u64 provide { Clock = MockClock } {
    return Clock::now(); // resolves at compile time to MockClock::now()
}

fn main() uses { Clock } {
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

## 4. Capability interfaces and contract refinement

```goose
type Port = u32 where self > 0 && self < 65536;

cap Network {
    fn connect(port: Port) -> Port;
}

fn Network::connect(p: Port) -> Port uses { Network } { return p; }
fn MockNetwork::connect(p: Port) -> Port { return p; }

fn test() -> Port provide { Network = MockNetwork } {
    return Network::connect(80);
}

fn main() uses { Network } {
    print(Network::connect(443), " ", test(), "\n");
}
```

- A provider namespace must expose every declared operation with a compatible
  signature and refinement contract, even if the provider never calls it.
- `MockNetwork::connect(p: u32)` is rejected because it weakens `Port`.
- `Network::connect(0)` is rejected by the `Port` refinement check.

## 5. Named capability bundles and bundles

```goose
cap Clock;
cap Fs;
cap Io = { Clock, Fs };

fn Clock::now() -> u64 uses { Clock } { return 100; }
fn Fs::write(v: u64) -> u64 uses { Fs } { return v + 1; }

fn MockIo::now() -> u64 { return 7; }
fn MockIo::write(v: u64) -> u64 { return v + 2; }

fn save(v: u64) -> u64 uses { Io } { return Fs::write(v) + Clock::now(); }
fn test_save(v: u64) -> u64 provide { Io = MockIo } {
    return Fs::write(v) + Clock::now();
}

fn main() uses { Io } {
    print(save(5), " ", test_save(5), "\n"); // 106 14
}
```

Capability bundles expand recursively in `uses`; bundle `provide` binds every member
to the same implementation namespace (`Io = MockIo` means `Clock = MockIo,
Fs = MockIo`).

## 6. Effect-polymorphic handles and contextual bounds

```goose
cap Clock;

fn Clock::now() -> u64 uses { Clock } { return 100; }
fn MockClock::now() -> u64 { return 7; }

// F's actual capability set is carried through uses { F }.
fn apply<F>() -> u64 uses { F } { return F(); }

// A contextual bound restricts what may be passed to F.
fn bounded<F: fn() -> u64 uses { Clock }>() -> u64 uses { F } {
    return F();
}

fn pure() -> u64 { return apply(MockClock::now); } // no capability needed

fn main() uses { Clock } {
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
rejected because it exceeds the bound `uses { Clock }`.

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

For opt-in runtime tracing inside mock implementations, the ordinary package
`packages/capkit` provides `capkit::record`, `reset_audit`, `count`, `report`
and a deterministic test clock; see `samples/47_goosy_capkit_trace.goose`.

## 8. What stays explicit and deferred

- `uses` is a capability requirement, not a computational effect row.
- Public API contracts stay explicit; no implicit Scala-style resolution.
- Refinement checks are compile-time constants only; runtime input validation
  stays in ordinary code / `requires`.
- Free effect-row variables, capability algebra/projection, graph provenance,
  and conservative inference are planned in M6–M9; see
  [`goosy-capability-system-spec.md`](goosy-capability-system-spec.md) and
  [`goosy-roadmap.md`](goosy-roadmap.md).

中文版：[`tutorial-capabilities-zh.md`](tutorial-capabilities-zh.md).
