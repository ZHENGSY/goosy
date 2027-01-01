# Blood 0.0.27 example adaptations

These Goosy adaptations and their comparison report were authored by
**Simon Zheng**. This suite adapts the examples shipped with the installed Blood 0.0.27
compiler to Goosy and checks them against outputs produced by that actual
compiler. It is separate from [`../blood-parity/`](../blood-parity/README.md),
which compares Goosy with the older `jkindrix/blood 0.2.0` algebraic-effect
test suite.

## Reference Blood

- CLI: `~/.blood/bin/blood`
- Version: `blood 0.0.27 (#fcb6d629, store vintage #b6a0044a)`
- Source repository: <https://github.com/anomalyco/blood> (`dev` branch)
- Example sources inspected:
  `~/.blood/toolchains/v0.0.27/share/skill/examples/` and
  `~/.blood/toolchains/v0.0.27/share/guide/{effects,language,testing}.md`
- The full `anomalyco/blood` repository was also cloned for a cross-check at
  `dev` commit `d2dadbd`; its `skills/blood/examples/` matches the installed
  0.0.27 skill examples byte-for-byte, and its `examples/` folder contains
  exactly the four standalone examples listed below. The everyday benchmark
  apps under `bench/everyday/` sit outside the examples folder and are
  application benchmarks, not Blood language/feature examples.
- License: Blood and its example files are MIT-licensed (`Copyright (c) 2026
  Anomaly`). The full notice is preserved in
  [`LICENSE-BLOOD-MIT.txt`](LICENSE-BLOOD-MIT.txt). The adapted probes under
  `blood/` and the derived Goosy samples 37-44 retain that attribution;
  Goosy's own changes remain under MITNA as described in the repository top
  level.

The new Blood lineage has a different syntax and runtime model from the older
`jkindrix/blood` fixtures. Its `needs { Service }` declarations and
`provide { Layer } { ... }` wiring are the closest counterparts to Goosy's
capabilities, while its `where` scalar refinements and `.check` are runtime
oriented.

## Running the comparison

From `goosy/` after building the Goosy compiler:

```bash
test/blood-examples/run.sh
```

The script uses `build/goosy` and `~/.blood/bin/blood` by default. Override
them with the `GOOSE` / `BLOOD` environment variables or pass a Goosy compiler
path as the first argument:

```bash
BLOOD=/path/to/blood test/blood-examples/run.sh /path/to/goosy
```

It runs eight paired probes (each probe is a small Blood 0.0.27 package with
`package.blood` and `main.blood`, plus `expected.out`) and compares the actual
Blood stdout with the matching Goosy sample byte-for-byte. It also checks the
refinement trap/rejection pair. All 10 checks pass on the reference setup:

```text
PASS b37_memfs_defer <-> 37_blood_memfs_defer.goose
PASS b38_top3 <-> 38_blood_top3.goose
PASS b39_cli <-> 39_blood_cli.goose
PASS b40_tasks <-> 40_blood_tasks.goose
PASS b41_kv_protocol <-> 41_blood_kv_protocol.goose
PASS b42_text_filters <-> 42_blood_text_filters.goose
PASS b43_refinements <-> 43_blood_refinements.goose
PASS b44_nested_layers <-> 44_blood_nested_layers.goose
PASS b43_trap (Blood runtime trap, exit 101)
PASS goosy/percent_trap.goose (compile-time rejection)
blood examples: 10/10 checks passed
```

## Paired adaptations

### Sample-to-probe map

| Blood example(s) | Goosy program | Blood comparison probe |
|---|---|---|
| `hello.blood`, `memfs.blood`, `defer.blood` | [`samples/37_blood_memfs_defer.goose`](../../samples/37_blood_memfs_defer.goose) | [`blood/b37_memfs_defer/main.blood`](blood/b37_memfs_defer/main.blood) |
| `top3.blood` | [`samples/38_blood_top3.goose`](../../samples/38_blood_top3.goose) | [`blood/b38_top3/main.blood`](blood/b38_top3/main.blood) |
| `cli/main.blood` | [`samples/39_blood_cli.goose`](../../samples/39_blood_cli.goose) | [`blood/b39_cli/main.blood`](blood/b39_cli/main.blood) |
| `concurrency.blood`, `par_bytes_tests.blood` | [`samples/40_blood_tasks.goose`](../../samples/40_blood_tasks.goose) | [`blood/b40_tasks/main.blood`](blood/b40_tasks/main.blood) |
| `kqueue_server.blood`, `io.blood` | [`samples/41_blood_kv_protocol.goose`](../../samples/41_blood_kv_protocol.goose) | [`blood/b41_kv_protocol/main.blood`](blood/b41_kv_protocol/main.blood) |
| `filter.blood`, `byte_keys.blood`, `bytes.blood` | [`samples/42_blood_text_filters.goose`](../../samples/42_blood_text_filters.goose) | [`blood/b42_text_filters/main.blood`](blood/b42_text_filters/main.blood) |
| Blood guide `Percent` refinement | [`samples/43_blood_refinements.goose`](../../samples/43_blood_refinements.goose) | [`blood/b43_refinements/main.blood`](blood/b43_refinements/main.blood) |
| standalone `easyracer` / `llm-gateway` layer patterns | [`samples/44_blood_nested_layers.goose`](../../samples/44_blood_nested_layers.goose) | [`blood/b44_nested_layers/main.blood`](blood/b44_nested_layers/main.blood) |

### Adaptation details

| Goosy sample | Blood source examples | Probe | Goosy adaptation | Observed result |
|---|---|---|---|---|
| `37_blood_memfs_defer.goose` | `hello.blood`, `memfs.blood`, `defer.blood` | `blood/b37_memfs_defer` | Capabilities `Fs`, `Stdio`, `Clock`, `Env`; `MemFs`, `Capture`, `TestClock`, `TestEnv` mocks; nested helper under lexical `provide`; `defer` LIFO cleanup and failure-conditioned cleanup | Identical output |
| `38_blood_top3.goose` | `top3.blood` | `blood/b38_top3` | Dictionary/sort implementation with `Env`, `Fs`, `Stdio` capabilities and fresh in-memory test layers for the nested program entry | Identical output |
| `39_blood_cli.goose` | `cli/main.blood` | `blood/b39_cli` | Explicit `-n`/`--count` and positional parser under `Env`/`Stdio` capabilities, test capture, exit codes | Identical output |
| `40_blood_tasks.goose` | `concurrency.blood`, `par_bytes_tests.blood` | `blood/b40_tasks` | `Tasks` capability provided as `DeterministicTasks` or `PoolTasks`; `par for` parallel popcount; order-preserving results | Identical output |
| `41_blood_kv_protocol.goose` | `kqueue_server.blood`, `io.blood` | `blood/b41_kv_protocol` | Testable protocol core: line framing, `SET`/`GET`/`DEL` replies, word count, HTTP response framing; socket/event-loop code is omitted because Goose's standard library has no sockets | Identical output |
| `42_blood_text_filters.goose` | `filter.blood`, `byte_keys.blood`, `bytes.blood` | `blood/b42_text_filters` | Raw `u8` slices for numbered lines, ASCII shout, byte-key counts, first-field grouping and right-aligned report; the `std.os.Libc` wrapper is omitted | Identical output |
| `43_blood_refinements.goose` | Blood guide's `Percent` refinement example | `blood/b43_refinements` | Compile-time `type Percent = u64 where self <= 100`; a helper explicitly mirrors the observable `.check` result because Goosy has no runtime check | Identical output for valid `.check`/constructor cases |
| `44_blood_nested_layers.goose` | standalone `easyracer` and `llm-gateway` layer patterns | `blood/b44_nested_layers` | Nested lexical `provide` scopes: outer `Host` layer and inner `Http` layer inside a nested helper, with live and mock namespaces | Identical output |

## Refinement non-equivalence

Blood and Goosy intentionally differ on invalid runtime values:

- **Blood `blood/b43_trap`**: `Percent(101)` compiles; running it prints
  `before`, then `blood trap: assertion_failed in blood43trap:blood43trap.main`
  and exits `101`. Blood skips user defers on a trap.
- **Goosy `goosy/percent_trap.goose`**: the same constant is rejected while
  typechecking with `value 101 does not satisfy the refinement of type
  Percent`, exit `1`. Goosy emits no runtime refinement check.

The paired `43_blood_refinements` probe shows the intersection where both
languages agree on observable results: `Percent.check(50)` is a success,
`Percent.check(101)` is a miss, and constructing `Percent(75)` succeeds.
Goosy models the runtime boolean with an ordinary helper and documents that
this is an emulation, not a language-inserted check.

## Inspection of all Blood 0.0.27 examples

The installed toolchain's skill examples were inspected and run with the real
`blood test --dev --no-color` command. Dispositions:

| Blood file | Goosy-relevant feature | Actual Blood test/check | Disposition in Goosy |
|---|---|---|---|
| `hello.blood` | `needs { Stdio }` | 1/1 passed | Greeting adapted inside Goosy sample 37; probe `b37` |
| `memfs.blood` | `needs { Fs }`, `provide { MemFs, Stdio.Capture, Clock.Test, Env.Test }` | 2/2 passed | Adapted in sample 37; fresh test layers via explicit resets in provider wrappers |
| `defer.blood` | `needs { Fs }`, `provide { MemFs }`, `defer`/`errdefer` | 2/2 passed | Adapted in sample 37; Goosy `defer` runs on return, conditional cleanup flag mirrors `errdefer` |
| `io.blood` | `needs { Stdio }`, `needs { Net }`, `provide { Stdio.Capture }` | 3/3 passed | Word count and HTTP response in sample 41; socket server not portable |
| `top3.blood` | `needs { Env, Fs, Stdio }`, test `provide` layers | 3/3 passed | Adapted in sample 38 and probe `b38` |
| `concurrency.blood` | `needs { Tasks }`, `provide { Tasks.Deterministic }` | 2/2 passed | Adapted in sample 40 and probe `b40` |
| `par_bytes_tests.blood` | `needs { Tasks }`, `provide { PoolTasks }` | 2/2 passed | Byte lengths and ordered parallel popcount/widen in sample 40 and probe `b40` |
| `cli/main.blood` | `needs { Env, Stdio }`, `provide { Stdio.Capture }`, derived CLI | 2/2 passed | Parser/greeting behavior adapted in sample 39 and probe `b39`; manual parser replaces the derive |
| `kqueue_server.blood` | `needs { Poll, Net, Env, Stdio }`, `provide { Arena }` in tests | 2/2 passed | Line protocol and reply store in sample 41 and probe `b41`; non-blocking socket loop omitted |
| `byte_keys.blood` | `needs { Libc }` (FFI) | 1/1 passed with `ffi: Ffi {}` manifest | Raw-byte counting logic in sample 42 and probe `b42`; Libc output wrapper omitted |
| `bytes.blood` | `needs { Libc }` (FFI) | 2/2 passed with `ffi: Ffi {}` manifest | Grouping/ranking/report logic in sample 42 and probe `b42`; Libc stdin/stdout wrapper omitted |
| `filter.blood` | `needs { Libc }` (FFI) | 3/3 passed with `ffi: Ffi {}` manifest | Numbering and shout filters in sample 42 and probe `b42`; Libc wrapper omitted |
| `tour.blood` | `needs { Arena }` only (memory arena layer) | 8/8 passed | Not a capability contract mapping; Goose language tour/material is covered by existing samples |
| `smoke.blood` | `needs { Arena }` only | 4/4 passed | Not a capability contract mapping; general language smoke features covered by existing Goosy/Goose samples |
| `ints.blood` | None (no `needs`, `provide`, or refinement) | 9/9 passed | Not Goosy-relevant |
| `idioms.blood` | `needs { Arena }` only; example is broken under 0.0.27 | Check fails: `unbound_name: abi.C is not bound` | Not adapted; no Goosy-relevant feature and the shipped source does not compile |

Standalone repository examples were inspected through the GitHub contents API
because their external packages were not built in this environment:

| Standalone example | Goosy-relevant feature | Disposition |
|---|---|---|
| `examples/c-host` | `extern service Visitor`, `@export`, `@repr`, C host | FFI-specific, not capability/refinement checking; Goosy's C interop is already demonstrated by sample 24 |
| `examples/c-library` | `extern service Stats`, `needs { Stats }`, root `provide { Stats }` | Blood's C service layer is not Goosy's lexical `cap`/`provide` (`extern fn` cannot carry `provide`); FFI is covered by sample 24 |
| `examples/easyracer` | Many `needs` rows and nested `provide` layers for HTTP/TLS/tasks/clock/fs | Contract pattern condensed into sample 44 and probe `b44`; actual HTTP client scenarios need `pkg/http` and a live server, which Goosy does not provide |
| `examples/llm-gateway` | Nested HTTP/task/host layers and route dispatch | Nested Host/Http static layering pattern in sample 44 and probe `b44`; streaming proxy runtime not portable without the Blood HTTP package |

## Mapping summary

| Blood 0.0.27 | Goosy |
|---|---|
| `service Name` + `needs { Name }` | `cap Name;` + operation functions with `uses Name` |
| `provide { Layer } { ... }` at a root/test | `provide Cap = Impl` lexically on a function (header) or `provide { Cap = Impl } { ... }` block; nested helpers for nested scopes |
| Stateful layer/Fresh `provide` block | Ordinary static variables reset by the mock namespace/provider wrapper |
| `std.tasks.Tasks` with `Deterministic`/`PoolTasks` layers | `cap Tasks;` with mock namespaces and Goosy `par for` where parallel behavior is wanted |
| `type Percent = u64 where self <= 100`; `.check`/runtime trap | Same `where` alias, but only compile-time constant checking; runtime helper only emulates observable `.check` in samples |
| Network, poller, server, Libc FFI operations | Protocol/data logic adapted; OS/FFI wrappers left out because Goose's no-heap standard library has no portable socket/FFI layer for these examples |

The Goosy side generates no runtime capability table, handler frame, dispatch
record, or refinement check for any of these samples; the only added runtime
data are the ordinary static buffers used by the explicit sample mocks.
