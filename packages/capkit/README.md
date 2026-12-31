# capkit

`capkit` is a small ordinary Goose package for **library-level** capability
support. It is not a language feature and adds no compiler syntax, runtime
dispatch, dictionaries, or ABI changes to Goosy.

It provides:

- `record(cap, op, impl)` — append one capability implementation call to a
  bounded runtime audit log (`cap::op impl` per line);
- `reset()` / `reset_audit()` / `count()` / `report(out)` — inspect the log;
- `set_test_clock` / `advance_test_clock` / `test_clock_now` — a deterministic
  test clock for mock implementations;
- Fs mock state: `fs_reset`, `fs_write`, `fs_read`, `fs_writes`;
- Env mock state: `env_reset`, `env_set`, `env_get`, `env_sets`, `env_gets`;
- Stdio capture: `stdio_reset`, `stdio_write`, `stdio_count`, `stdio_output`.

`reset()` resets the audit log, clock, Fs, Env, and Stdio state together.
Implementation namespaces wrap these helpers and call `record(...)` so mock
providers can expose both capability state and runtime provenance.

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

See `samples/47_goosy_capkit_trace.goose` (trace/clock) and
`samples/48_goosy_capkit_mocks.goose` (Fs/Env/Stdio mocks, build-variant
capability bundle, overloaded provider) for runnable examples, and
`docs/goosy-capability-system-spec.md` for how package-level helpers relate to
language-level capability contracts.
