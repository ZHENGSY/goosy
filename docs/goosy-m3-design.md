# M3 design note: effect-polymorphic handles and static composition

**Author:** Simon Zheng

**Status:** Under development (first slice implemented)

This note records the first implemented slice of M3 in
[`goosy-roadmap.md`](goosy-roadmap.md) and the remaining limits for full
effect-set polymorphism.

## 1. Implemented: effect parameters from generic function values

A function may list a generic parameter of function value type in its `uses`
clause:

```goose
cap Clock;

fn Clock::now() -> u64 uses { Clock } { return 100; }
fn SystemClock::now() -> u64 uses { Clock } { return 10; }
fn MockClock::now() -> u64 { return 20; }

fn apply<F>() -> u64 uses { F } { return F(); }
fn apply_both<F>() -> u64 uses { Clock, F } { return Clock::now() + F(); }

fn pure_caller() -> u64 { return apply(MockClock::now); }
fn effectful_caller() -> u64 uses { Clock } { return apply(SystemClock::now); }
```

`uses { F }` means: the capability set of this function includes the
capabilities of whatever function value is bound to the generic parameter
`F` at each instantiation.

- `apply(MockClock::now)` has effective `uses {}`: a caller with no capability
  (such as `pure_caller`) may call it.
- `apply(SystemClock::now)` has effective `uses { Clock }`: a caller must
  declare `Clock` or discharge it with `provide`.
- `uses { Clock, F }` is the union of the static capability and the handle's
  capabilities; the static `Clock` is still required even for a pure handle.
- Passing the effect-polymorphic function on to another generic function
  works through the same expansion (`wrap<F>() uses { F }` calling
  `twice<G>() uses { G }`).

The behavior is checked per specialization at compile time. No runtime
evidence, dictionary, or dispatch table is generated, and generated C does
not change.

### Implementation

- `CapUse` gains `effectvar`. During declaration resolution, a name in `uses`
  that is not a declared capability is accepted when it matches a
  non-integer generic parameter of that function and stored as an effect
  parameter; otherwise it remains an unknown-capability error (with edit
  distance suggestion).
- `GoosyCollectFnCaps` resolves a function's effective capability set from
  its static `uses` entries plus the `FnValBind` of each effect parameter in
  the current `FnSpec`/`MatchInfo`. Overload sets union their members' caps.
- `GoosyHasCap` uses the effective set of the current specialization when
  checking a body; `GoosyCheckCallCaps` uses the callee's effective set
  computed with the call's `MatchInfo.fnvals`. This is what makes a pure
  instantiation require nothing and an effectful instantiation require its
  capabilities.
- If an effect parameter is not bound to a function value at an
  instantiation (for example a type parameter `T` instantiated with `u8`),
  the call reports:
  `call to bad: uses references effect parameter T, which is not bound to a
  function value in this instantiation`.

## 2. Static composition and named capability bundles

`provide` nests lexically and can bind multiple capabilities
(`provide { Clock = MockClock, Fs = MockFs }`); an implementation's own
operations may themselves declare `uses`, and the provider then must declare
or provide those as well. This gives compile-time composition without layer
objects, dependency graphs, or cleanup lifecycle.

Named capability bundles compose capability sets statically:

```goose
cap Clock;
cap Fs;
cap Io = { Clock, Fs };
cap Full = { Io, Net };

fn save() uses { Io } { ... }       // expands to Clock and Fs
fn test() provide { Full = MockFull } { ... }
```

- `uses` recursively expands bundles, flattens nested bundles, normalizes
  duplicate members away, and rejects unknown capabilities and cycles.
- `provide` expands a bundle into one binding per member using the same
  implementation namespace (`Full = MockFull` checks every member's
  conformance). An empty bundle is accepted in `uses` but cannot be provided.
- Bundle expansion happens at resolution, so the typechecker and claims
  report see concrete capabilities; no runtime object is created.

This is a small static counterpart to Blood effect rows and Scala context
bundles without introducing row variables or runtime layer values.

## 3. Remaining M3 work

Not yet implemented:

- arbitrary effect-row variables independent of a generic function value,
  explicit set union/subset constraints, and effect-polymorphic function
  **types** (as opposed to generic values carrying inferred effects);
- full effect inference for a generic function template (the current model
  remains explicit in `uses` and expands the named effect parameters);
- effect-aware multiple dispatch and coroutine effects.

These remain deferred until a design keeps the zero-runtime invariant and
the monomorphization model intact.

## 4. Tests and documentation

New fixtures:

- `test/typing/goosy_effect_polymorphism.goose` — pure/effectful
  instantiations, union with static `uses`, and nested forwarding through two
  generic helpers.
- `test/typing/goosy_effect_sets.goose` — named capability bundles, nested
  expansion, and bundle provision.
- `test/errors_tc/goosy_effect_poly_missing_use.goose` — effectful
  instantiation rejected in a pure caller.
- `test/errors_tc/goosy_effect_poly_not_function.goose` — type generic used as
  an effect parameter diagnosed at instantiation.
- `test/errors/goosy_effect_set_*.goose` — unknown member, duplicate member,
  cycle, and empty-bundle provision rejections.

Verification from `goosy/`:

```bash
cmake --build build
./build/goosy run test/typing/goosy_effect_polymorphism.goose
./build/goosy run test/typing/goosy_effect_sets.goose
./build/goosy --roundtrip --check test/typing/goosy_effect_polymorphism.goose
./build/goosy --roundtrip --check test/typing/goosy_effect_sets.goose
./build/goosy format --verify test/typing/goosy_effect_polymorphism.goose test/typing/goosy_effect_sets.goose
./build/goosy --check test/errors_tc/goosy_effect_poly_missing_use.goose
./build/goosy --check test/errors_tc/goosy_effect_poly_not_function.goose
test/blood-parity/run.sh
```

Existing Goosy fixtures, rejection fixtures, samples, and the Blood comparison
suites remain green.
