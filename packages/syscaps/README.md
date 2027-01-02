# syscaps

`syscaps` is an ordinary Goose package of capability interfaces and
implementations for a small, explicit subset of system authorities. It adds no
language syntax, runtime dispatch, dictionaries, heap allocation, or ABI
changes. Callers wire providers statically with Goosy's `uses` and `provide`.

## Interfaces

All names live in the `syscaps` namespace:

```goose
import syscaps from "../packages/syscaps";
```

- `syscaps::Clock`
  - `now() -> u64` — wall-clock nanoseconds since the Unix epoch
  - `monotonic() -> u64` — monotonic nanoseconds
  - `delay_ms(ms: i64)`
- `syscaps::Fs`
  - `read(path: const u8[:], out: u8[>..]&) -> bool` — appends the whole file
  - `write(path: const u8[:], data: const u8[:]) -> bool`
- `syscaps::Env`
  - `get(key: const u8[:], out: u8[>..]&) -> bool`
  - `set(key: const u8[:], value: const u8[:]) -> bool`
- `syscaps::Stdio`
  - `write(text: const u8[:]) -> bool`
  - `readln(out: u8[>..]&) -> bool`
- `syscaps::Sys = { Clock, Fs, Env, Stdio }` — convenient bundle

## Default implementations

The default operations use the same names in `syscaps` (`syscaps::Clock::now`,
`syscaps::Fs::read`, ...) and delegate to `std/os`:

- Clock: `time_ns`, `clock_ns`, `sleep_ms` (global `os` module)
- Fs: `read_file`, `write_file` (global `os` module)
- Env: `get` uses `env` (global `os` module); `set` returns `false` because `std/os` exposes no
  environment mutation
- Stdio: `write` calls `write_stdout` (global `os` module) and returns `true`; `readln` uses
  `read_line` (global `os` module)

File paths are ordinary OS paths (relative to the process working directory);
`Fs::read` appends the entire file, so the caller's destination capacity bounds
what fits. Errors are reported with Goosy's trailing `bool` convention, not
exceptions.

## Deterministic mocks

Mock implementations are ordinary namespaces exported by the package:

- `syscaps::MockClock` — `now`/`monotonic` read `capkit::test_clock_now()`;
  `delay_ms` advances the capkit test clock by positive milliseconds
- `syscaps::MockFs` — single-slot file state from `capkit::fs_read/fs_write`
- `syscaps::MockEnv` — single-key state from `capkit::env_get/env_set`; `set`
  returns `false` for keys over 64 bytes or values over 128 bytes
- `syscaps::MockStdio` — captures output with `capkit::stdio_write`; mock
  `readln` is deterministic end-of-input (`false`) because capkit records
  output only

Every mock operation calls `capkit::record(cap, op, impl)`, so the bounded
`capkit` audit log shows which provider served each call. Call
`capkit::reset()` / `capkit::set_test_clock(...)` to seed deterministic state.

```goose
fn main() uses syscaps::Clock, syscaps::Fs, syscaps::Env, syscaps::Stdio {
    provide {
        syscaps::Clock = syscaps::MockClock,
        syscaps::Fs = syscaps::MockFs,
        syscaps::Env = syscaps::MockEnv,
        syscaps::Stdio = syscaps::MockStdio
    } {
        let ns = syscaps::Clock::now();
        let ok = syscaps::Fs::write("note.txt", "hello");
        print(ns, " ", ok);
    }
}
```

The default implementation can also be supplied explicitly (for example
`provide syscaps::Clock = syscaps::Clock`) or left in place as the lexical
binding. Provision is compile-time only; nested `provide` blocks and `uses`
propagation behave as documented by the capability system. There is no runtime
service locator or dependency-injection container.

Provenance logging is for tests and library-level tracing, not an OS security
sandbox; compile-time capability contracts remain the authority boundary.

See `samples/70_goosy_syscaps_package.goose`.
