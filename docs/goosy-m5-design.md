# M5 design note: contextual function bounds and capability contract refinement

**Author:** Simon Zheng

**Status:** Implemented

This note records the M5 implementation slice in
[`goosy-roadmap.md`](goosy-roadmap.md) and the broader synthesis in
[`goosy-capability-system-spec.md`](goosy-capability-system-spec.md).

## 1. Contextual function bounds

Goose function values are compile-time entities: they are passed as generic
arguments, blocks, or named functions and cannot be stored or returned as
runtime values. Goosy therefore realizes the Contextual Function Type idea on
generic function bounds:

```goose
cap Clock;

fn Clock::now() -> u64 uses { Clock } { return 100; }
fn MockClock::now() -> u64 { return 7; }

fn apply<F: fn() -> u64 uses { Clock }>() -> u64 uses { F } {
    return F();
}

fn pure() -> u64 { return apply(MockClock::now); }
```

### Semantics

- `F: fn(...) -> R uses { Clock }` is a **capability upper bound** on the
  function value bound to `F`.
- At instantiation, `GoosyCheckGenericFnBounds` collects the effective
  capabilities of the actual function value (handling overload sets and
  `uses { F }` expansion) and requires them to be a subset of the bound.
  Exceeding it reports:
  `function value passed to F uses capability Fs, which exceeds its bound uses { Clock }`.
- `uses { F }` in the function's own `uses` remains the effect-polymorphic
  carrier: a pure caller can instantiate `apply` with a pure handle and need
  no capability; an effectful handle requires its capabilities at the call
  site. A contextual bound alone does not implicitly add capabilities to the
  caller; `uses { F }` or explicit `uses { ... }` is still required.
- `fn(...)` parameter/result signatures remain shape documentation in Goose;
  this slice adds enforcement of the `uses` portion of the bound.
- Bound capability names resolve in the declaring function's namespace,
  support effect-set bundles (`cap Io = { Clock, Fs }`), and reject unknown or
  duplicate capabilities with the same diagnostics as `uses`.
- Type equality includes the bound's resolved capability list, and dump /
  roundtrip / format preserve `uses { ... }` inside the bound.

This is the Goosy-compatible slice of Scala-style contextual function types:
capability requirements are checked at function-value boundaries without
runtime closures, function pointers, or dictionaries.

## 2. Capability contract refinement

A capability interface may use refined scalar types in operation signatures:

```goose
type Port = u32 where self > 0 && self < 65536;

cap Network {
    fn connect(port: Port) -> Port;
}

fn Network::connect(p: Port) -> Port uses { Network } { return p; }
fn MockNetwork::connect(p: Port) -> Port { return p; }
```

The refined type alias is part of the interface contract:

- `provide` targets and default implementations must match the refinement
  contract, not only the base scalar. Comparing `MockNetwork::connect(p: u32)`
  against `connect(port: Port)` is rejected as incompatible.
- Calls routed through the default or provided implementation retain the
  normal Goosy refinement checks (`Network::connect(0)` is rejected with
  `value 0 does not satisfy the refinement of type Port`).
- This is intentionally conservative: matching refinement contracts is
  required rather than attempting general predicate implication or SMT. A
  later algebra/contract stage can relax this with explicit variance rules.
- Non-constant runtime values remain unchecked by refinement; interface
  contracts do not create unsound proof facts.

## 3. Relation to the research synthesis

- Capability Declaration / Requirement / Provision / Context roles are
  documented in `goosy-capability-system-spec.md`.
- Contextual function bounds close the function-value boundary part of M5
  without introducing stored function types (which Goose prohibits).
- Refined operation contracts close the interface/implementation contract
  part of M5 without a full typeclass dictionary or proof engine.
- Validation of trailing-block callbacks found and fixed a concrete gap:
  block function values now contribute their direct capability calls to
  `uses { F }` expansion and contextual-bound checking, and blocks inside
  local `provide` redirect correctly.
- Following the contracted roadmap, candidate work is admission-gated:
  graph/provenance, projection/forwarding, inference, capability algebra, and
  effect rows are not pre-committed as language features. Compiler-internal
  analysis may be added when a concrete diagnostic need arises; free
  effect-row variables and general constraint solving remain frozen.

## 4. Tests

New fixtures:

- `test/typing/goosy_contextual_bounds.goose` — bound accepted for a
  capability-exact handle and a pure handle; effect polymorphism preserved.
- `test/errors_tc/goosy_context_bound_exceeded.goose` — function value
  exceeding its bound rejected.
- `test/typing/goosy_cap_refined_contract.goose` — refined interface
  parameter/return contract with default and provided implementations.
- `test/errors/goosy_cap_refined_param_mismatch.goose` — provider weakening a
  refinement contract rejected.
- `test/errors_tc/goosy_cap_refined_call.goose` — refined operation argument
  rejected at the call site.
- `test/typing/goosy_contextual_block_values.goose` — trailing-block
  callbacks under `uses { F }`, contextual bounds, and local `provide`.
- `test/errors_tc/goosy_context_block_missing_use.goose` and
  `goosy_context_block_bound_exceeded.goose` — block callback capability
  rejection.
- `samples/45_goosy_context_contracts.goose` — end-to-end sample.

Verification from `goosy/`:

```bash
cmake --build build
./build/goosy run test/typing/goosy_contextual_bounds.goose
./build/goosy run test/typing/goosy_cap_refined_contract.goose
./build/goosy run samples/45_goosy_context_contracts.goose
./build/goosy --roundtrip --check test/typing/goosy_contextual_bounds.goose
./build/goosy format --verify test/typing/goosy_contextual_bounds.goose test/typing/goosy_cap_refined_contract.goose
./build/goosy --check test/errors_tc/goosy_context_bound_exceeded.goose
./build/goosy --check test/errors/goosy_cap_refined_param_mismatch.goose
./build/goosy --check test/errors_tc/goosy_cap_refined_call.goose
test/blood-parity/run.sh
test/blood-examples/run.sh
python3 samples/run_samples.py --exe build/goosy --nocgen -j 8
```
