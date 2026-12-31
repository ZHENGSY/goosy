# capkit

`capkit` is a small ordinary Goose package for **library-level** capability
support. It is not a language feature and adds no compiler syntax, runtime
dispatch, dictionaries, or ABI changes to Goosy.

It provides:

- `record(cap, op, impl)` — append one capability implementation call to a
  bounded runtime audit log (`cap::op impl` per line);
- `reset()` / `reset_audit()` / `count()` / `report(out)` — inspect the log;
- `set_test_clock` / `advance_test_clock` / `test_clock_now` — a deterministic
  test clock for mock implementations.

Use it from a capability implementation namespace when you want runtime
provenance in addition to Goosy's compile-time `--claims` audit, or a simple
deterministic clock for tests:

```goose
import capkit from "../packages/capkit";

cap Clock;
fn MockClock::now() -> u64 {
    capkit::record("Clock", "now", "MockClock");
    return capkit::test_clock_now();
}
```

The package is opt-in and uses Goose's data-stack memory model (fixed-capacity
buffers, no allocator). Compile-time capability contracts (`cap`/`uses`/
`provide`, effect parameters, contextual bounds) remain the authority; `capkit`
only helps implementations and examples that need runtime tracing or mocks.

See `samples/47_goosy_capkit_trace.goose` for a runnable example and
`docs/goosy-capability-system-spec.md` for how package-level helpers relate to
language-level capability contracts.
