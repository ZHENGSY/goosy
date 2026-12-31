# M4 design note: capability interfaces and explicit operation contracts

**Author:** Simon Zheng

**Status:** Implemented

This note records M4 in [`goosy-roadmap.md`](goosy-roadmap.md): giving a
capability an explicit operation interface, like a static trait/contract,
while keeping all resolution and conformance compile-time-only.

## 1. Motivation

Previously a capability's operations were inferred from the functions declared
in its namespace:

```goose
cap Clock;
fn Clock::now() -> u64 uses { Clock } { ... }
```

That convention is sufficient for simple mocks, but has two gaps:

1. The expected signature of an operation is implicit until someone writes a
   provider implementation; an uncalled provider was checked only against
   whatever functions happened to exist in the capability namespace.
2. Renaming or moving implementations is constrained by the namespace
   convention; there is no explicit contract object to document or compare.

## 2. Syntax

A capability may declare its operation interface in braces:

```goose
cap Clock {
    fn now() -> u64;
    fn sleep(ms: u64);
}

cap Fs {
    fn write(path: u8[:], data: u8[:]) -> bool;
}
```

Parameter names are optional documentation (`fn write(data: u8[:])` or
`fn write(u8[:])`), multiple returns use parentheses (`-> (A, B)`), and each
operation ends with `;`. Bare `cap Clock;` remains valid and uses the original
namespace convention. Bundle declarations (`cap Io = { Clock, Fs };`) remain
separate and may include interface capabilities.

## 3. Semantics

- **Default implementations** live in the capability's namespace as before
  (`fn Clock::now() -> u64 uses { Clock } { ... }`). If such a function has
  the same name as a declared operation, its signature must match one
  declared overload; otherwise resolution reports:
  `capability default implementation Clock::now is not compatible with its
  declared operation Clock::now`.
- **Provider conformance** for `provide { Clock = MockClock }` uses the
  declared interface when present: every operation name needs at least one
  compatible overload in `MockClock`, even if never called. Overloads share
  one operation name; call-site types are still checked normally.
- When no interface is declared, the existing namespace-of-functions
  convention is used unchanged (backward compatible).
- Capability bundles expand to their member capabilities for `uses` and
  `provide` as in M3; interface checks then run per member capability.
- An interface may declare operations without a default implementation; calls
  to `Cap::op(...)` then need an active `provide` scope, or resolve to a
  default implementation if one exists in the capability namespace.
- All of this is compile-time metadata: no trait dictionary, vtable, dispatch
  table, or runtime operation lookup is generated.

## 4. Relation to Scala/Blood

This is a small static counterpart to Scala `trait` + `given`/`using` method
contracts and Blood `service` operation declarations: the interface states
which operations and signatures an implementation must provide, while
`provide` chooses the implementation at a lexical boundary with no runtime
dictionary. It intentionally does not introduce a general nominal trait
system, coherence rules, or `@derive` code generation (those remain deferred
non-goals in the roadmap).

## 5. Tests

New fixtures:

- `test/typing/goosy_capability_interfaces.goose` — two interface capabilities,
  default implementations, a bundle, and one provider namespace implementing
  both members.
- `test/errors/goosy_cap_interface_bad_impl.goose` — incompatible provider
  signature.
- `test/errors/goosy_cap_interface_missing_op.goose` — missing provider
  operation on an uncalled provider.
- `test/errors/goosy_cap_interface_bad_default.goose` — mismatched default
  implementation.

Verification from `goosy/`:

```bash
cmake --build build
./build/goosy run test/typing/goosy_capability_interfaces.goose
./build/goosy --roundtrip --check test/typing/goosy_capability_interfaces.goose
./build/goosy format --verify test/typing/goosy_capability_interfaces.goose
./build/goosy --check test/errors/goosy_cap_interface_bad_impl.goose
./build/goosy --check test/errors/goosy_cap_interface_missing_op.goose
./build/goosy --check test/errors/goosy_cap_interface_bad_default.goose
```
