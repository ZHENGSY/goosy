<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/logo/logo_white_fg_black_bg_plus_text.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/logo/logo_black_fg_white_bg_plus_text.png">
    <img src="docs/logo/logo_black_fg_white_bg_plus_text.png" alt="Goosy" width="520">
  </picture>
</p>

# Goosy — A Goose Fork Tinged with Blood

*Goosy：一只染上 Blood 色彩的 Goose 分支*

[English](README.md) | [简体中文](README.zh-CN.md)

Goosy is authored and maintained by **Simon Zheng**. It is a systems language project forked from
[Goose](https://github.com/aardappel/goose). It keeps Goose's no-heap data-stack
memory model and whole-program C backend, and adds **compile-time-only
capability contracts, scalar refinement types, static capability provision, and
explicit capability handles**. None of these features allocates memory, adds a
runtime check, changes a value layout, or emits a dispatch table: they are
front-end metadata and checks only.

Goosy is inspired by the effect system of the
[Blood programming language](https://github.com/jkindrix/blood). See
[Inspired by Blood](#inspired-by-blood) and the runnable comparison fixtures
under [`test/blood-parity/`](test/blood-parity/README.md).

These features will also be submitted as language PRs to the official Goose
repository. If those PRs are merged into the mainline, I would be very happy
to use official Goose.

## Roadmap and milestones

Goosy's direction and acceptance gates are recorded in
[`docs/goosy-roadmap.md`](docs/goosy-roadmap.md):

- **M0 — Contracts baseline (Implemented):** `cap`/`uses`, scalar refinements,
  `provide`, explicit handles, Blood comparison suites.
- **M1 — Capability clarity and ergonomics (Implemented):** local static
  provision scope, capability operation conformance, capability audit folded
  into the existing `goosy check --claims` / `--claims-json` report,
  actionable diagnostics.
- **M2 — Refinement leverage (Under development):** wider compile-time
  constant evaluation, refinement diagnostics, integration with Goose proof
  facts deferred.
- **M3 — Full effect polymorphism (Under development):** effect parameters
  from generic function values (`uses F`) and named capability bundles
  (`cap Io = { Clock, Fs };`) with bundle provisioning are implemented; row
  variables, explicit union/subset constraints, and effect-polymorphic
  function types remain deferred.

- **M4 — Capability interfaces and explicit operation contracts (Implemented):**
  `cap Clock { fn now() -> u64; }` declares operation signatures; default and
  provided implementations are checked against them with no runtime trait
  dictionary.
- **M5 — Contextual contracts (Implemented):** capability-bounded generic
  function types (`F: fn(...) uses Clock`) and refinement contracts on
  capability operation parameters/returns.
- **Next stage (validation first, admission-gated):** validate the existing
  `cap`/`uses`/`provide` + function-type `uses` core on callbacks, blocks,
  generic forwarding, and local replacement; add compiler diagnostics only
  when needed. Graph/provenance and escape analysis are compiler-internal, not
  language features. Free effect rows, general algebra/constraint solving,
  implicit search, and full typeclass systems remain frozen/deferred.
  Every candidate feature must pass the inexpressibility/necessity/
  orthogonality/reducibility/cost/semantic-preservation admission rule ("Minimal Semantic Surface,
  Maximum Composability").

Runtime handlers, stateful layers, runtime refinement traps, `fails` rows,
and trait/derive systems are documented as deferred or non-goals in that file.

## Feature overview

| Priority | Feature | Syntax | Status |
|---|---|---|---|
| P0 | Named capabilities and `uses` contracts | `cap Clock;` / `fn f() uses Clock` | Implemented |
| P1 | Scalar refinement types | `type Month = u8 where self >= 1 && self <= 12;` | Implemented (compile-time constants only) |
| P2 | Static capability provision | `provide Clock = MockClock` | Implemented (lexical static redirection) |
| P3 | Explicit and effect-polymorphic capability handles | generic function-value parameters / `uses F` | Implemented (`uses F` expands per instantiation); full row polymorphism deferred |

### P0: capabilities and `uses`

```goose
cap Clock;
cap Fs;

fn Clock::now() uses Clock -> u64 { return 100; }
fn Fs::write(v: u64) uses Fs -> u64 { return v + 1; }

fn stamp() uses Clock -> u64 { return Clock::now(); }
fn save(v: u64) uses Fs, Clock -> u64 {
    return Fs::write(v) + Clock::now();
}
```

A call that requires a capability is accepted only when the caller (or a
lexically enclosing function) declares it in `uses`, or an enclosing `provide`
scope discharges it. Calls to capability-using function values are checked when
the generic callee is instantiated. Otherwise Goosy reports a compile-time
error:

```text
call to Clock::now requires capability Clock, which is not declared in the
uses of main and not provided here
```

### P1: scalar refinements

```goose
type Month = u8 where self >= 1 && self <= 12;
type SmallMonth = Month where self <= 6;
type Ratio = f64 where self >= 0.0 && self <= 1.0;

fn quarter(m: Month) -> u8 { return (m - 1) / 3 + 1; }

let m: Month = 12;       // accepted
let bad: Month = 13;     // compile-time error: value 13 does not satisfy ...
```

Refinements apply only to scalar bases (integers, floats, bool) and are checked
on compile-time constant values at `let`/`var`/`const`, assignment, argument,
return, field, array-element, and default-value fit sites. Non-constant values
are accepted without a runtime check. Predicates use `self`, literals,
arithmetic, bitwise, comparison, shift, and short-circuit logical operators.

### P2: static provision

```goose
cap Clock;

fn Clock::now() uses Clock -> u64 { return 100; }
fn MockClock::now() -> u64 { return 7; }

fn pure_clock() provide Clock = MockClock -> u64 {
    return Clock::now();       // resolved at compile time to MockClock::now()
}
```

`provide` is lexical and static. It permits calls needing the capability inside
the providing function's body and redirects `Cap::op(...)` calls in that scope
to `Impl::op(...)`. If `Impl` lacks the operation, type checking fails instead
of falling back. There is no runtime handler frame or dispatch.

### P3: explicit and effect-polymorphic handles

A generic function parameter named in `uses` expands to the capabilities of
the function value bound to it at instantiation:

```goose
fn apply<F>() uses F -> u64 { return F(); }

fn pure_caller() -> u64 { return apply(MockClock::now); }          // no capability requirement
fn effectful_caller() uses Clock -> u64 {
    return apply(SystemClock::now);                               // uses Clock
}
```

Full row variables, explicit union/subset constraints, and effect-polymorphic
function types independent of generic function values remain deferred. The
explicit-handle pattern passes an ordinary generic function value at the call
site:

```goose
fn read_with<Read>() uses Clock -> u64 {
    return Read();             // Clock is declared conservatively
}

fn read_without<Read>() -> u64 {
    return Read();             // only pure handles may be passed here
}
```

Inside `main`, `read_with(Clock::now)` and `read_with(MockClock::now)` are
accepted while `Clock` is in scope; passing `Clock::now` to `read_without` is
rejected at instantiation.

The complete reference, predicate rules, and diagnostics are in
[`docs/goosy.md`](docs/goosy.md).

## What Goose cannot do (or does less cleanly)

Goosy complements Goose's existing contracts (`requires`/`ensures`, claims,
`checkfree`/`abortfree`) rather than replacing them. It adds the class of facts
that can be erased entirely in the compiler front end:

| Need | Goose | Goosy |
|---|---|---|
| State in a signature that a function may use a clock or filesystem | Convention, naming, or review; no compiler-enforced authority declaration | `fn f() uses Clock, Fs`; callers must declare or `provide` the capability |
| Prove a helper does not reach an external authority | Not expressible as a checked property | A missing `uses` entry is a typecheck error |
| Swap an implementation for a scope without runtime dispatch | Pass function values/structs through every layer, or use a global switch (runtime state, prone to interference) | `fn f() provide Clock = FixedClock` redirects `Cap::op` lexically at compile time |
| Reject an effectful function value passed to a pure higher-order function | Function values carry types, not capability requirements | Checked when the generic callee is instantiated |
| Give a scalar domain concept a reusable name and invariant | Repeat `requires`/`ensures`, assertions, or helper functions at each site | `type Month = u8 where self >= 1 && self <= 12;`, checked at all constant fit sites |
| Narrow an existing domain type | Repeat the condition at each use site | `type SmallMonth = Month where self <= 6;` |

In short, three gaps in Goose's contract language are closed: **authority is
invisible in signatures**, **test wiring either pollutes signatures or
introduces runtime state**, and **scalar domain invariants are scattered**.
Array bounds, length relationships, `checkfree`/`abortfree` guarantees, and
runtime input validation remain Goose's job.

Full side-by-side discussion in the companion blogs:
[English: What You Gain on Top of Goose's Zero-Runtime-Cost Model](docs/blog-goosy-beyond-goose-en.md) /
[中文：在 Goose 的零运行时成本上，多得到的是什么](docs/blog-goosy-beyond-goose.md),
plus the [detailed comparison note](docs/goosy-beyond-goose.md).

## Inspired by Blood

Goosy's effect-related design was studied directly against
[`jkindrix/blood`](https://github.com/jkindrix/blood), a systems language with
algebraic effects, handlers, row polymorphism, linear types, and multiple
dispatch. The reference checkout used for this release is Blood commit
`3ceccbd2d0a57d43bf6d45a197fdc90d553eddf2` (2026-12-12), with its `blood 0.2.0`
bootstrap compiler built locally against Rust and LLVM 18.

What Goosy took from Blood:

- **Effects are part of a function's contract.** Blood writes
  `fn f() -> T / {Effect}` and checks that a function's inferred effects are a
  subset of its declared row. Goosy writes `fn f() uses Eff -> T` and
  rejects undeclared capabilities in the body.
- **Effect rows are directional.** In Blood, `pure <: effectful`, but not the
  reverse. Goosy likewise accepts a pure function value where a capability-using
  handle is expected, and rejects an effectful function value passed to a callee
  that does not declare (or provide) the capability.
- **Handlers discharge effects statically where possible.** Blood's
  `with Handler handle { ... }` discharges an effect for a dynamic region.
  Goosy's `provide Eff = Impl` discharges and redirects the capability at
  compile time, with no runtime evidence, continuation, or handler state.
- **Purity/effect checking is a type-level obligation.** Neither language
  permits an effectful function to masquerade as pure.

A second comparison suite targets the separately installed
`anomalyco/blood` 0.0.27 toolchain (`~/.blood/bin/blood`), whose service and
layer model is closer to Goosy's static capabilities. Its Goosy-relevant
examples are adapted as samples 37-44, matched against deterministic probes
executed by the real Blood 0.0.27 compiler, and documented with a complete
inspection table and non-equivalence notes in
[`test/blood-examples/README.md`](test/blood-examples/README.md).
That suite runs 10/10 checks: eight byte-for-byte output pairs plus Blood's
runtime refinement trap (exit 101) matched against Goosy's compile-time
rejection of the same invalid constant.

What Goosy deliberately does not implement:

- **No runtime algebraic-effect handlers, `perform`, `resume`, aborting
  handlers, or handler return clauses.** Blood's tests involving mutable
  handler state, resumed continuations, or return-clause transformations are
  adapted with lexical `provide`, nested helper functions, and ordinary static
  variables in the mock implementation. These adaptations preserve the test's
  observable result but are not runtime region semantics.
- **No row variables or qualified effect paths.** Goosy's `uses` sets are
  explicit; generic function-value parameters can carry capability bundles through
  `uses F`, while free row variables, explicit union/subset constraints,
  and effect-polymorphic function types remain deferred.
- **No effect-aware multiple dispatch or coroutine effects.** Blood tests that
  depend on modules, qualified rows, or dispatch on effect rows are outside the
  current Goosy subset.

The adapted fixtures and the exact Blood-vs-Goosy results are documented in
[`test/blood-parity/README.md`](test/blood-parity/README.md). The
fixture runner checks 18 adaptations (13 positive programs and 5 rejection
programs), and Goosy passes all 18. A locally built Blood bootstrap compiler
matched the golden output on 7 of the 12 runtime-positive cases, rejected the
case Blood itself marks `COMPILE_FAIL` as expected, and failed to compile the
other 5 cases with Blood compiler errors on that build; Goosy's expected
outputs for those 5 come from the `// EXPECT:` markers in Blood's own tests.
The adapted `t03_effect_scope_leak_cross` case is a documented Blood
`COMPILE_FAIL` (its GAP 3A); Goosy accepts it because its capability model
checks the provided lexical scope, which is an intentional difference rather
than a runtime-handler equivalence.

## Repository layout

- `src/` — compiler front end, type checker, C backend, and TinyCC runner.
  Goosy's extensions live in `src/ast.h`, `src/parser.h`, `src/resolve.h`,
  `src/goosy.h`, `src/typecheck_exprs.h`, `src/typecheck_calls.h`, and
  `src/main.cpp`.
- `docs/goosy.md` — Goosy feature reference and implementation map.
- `docs/tutorial-capabilities-en.md` / `docs/tutorial-capabilities-zh.md` —
  bilingual capability tutorial with advanced rules and scenarios.
- `docs/goosy-in-y-minutes-en.md` / `docs/goosy-in-y-minutes-zh.md` — compact
  bilingual "Lean Goosy in Y minutes" tour.
- `docs/goosy-roadmap.md` — roadmap, milestones, exit criteria, and
  explicit non-goals.
- `docs/goosy-compiler-tech-selection.md` and
  `docs/goosy-compiler-semantic-contract.md` — compiler architecture selection,
  HIR/Core IR/Semantic Facts plan, and cross-layer semantic contract.
- `docs/goosy-design-boundaries.md` /
  `docs/goosy-design-boundaries-zh.md` — what applications and domains are not
  design targets of Goose/Goosy, with the memory-model reality behind them.
- `docs/goosy-memory-bounds-assessment.md` — memory-bound assessment and
  implemented opt-in report/watermark/budget-workflow tracks (M-MEM-1/2 v1);
  bounded execution mode remains Proposed.
- `docs/goosy-memory-report-schema.md` — static memory report schema v2,
  three-state classification, watermark metrics/JSON, and compatibility policy.
- `docs/memreport-tool.md` — `tools/memreport.py` static/run/check budget gate
  and `budget-plan.json` v1 workflow.
- `docs/goosy-feature-candidates.md` — what is worth adding next under the
  current memory model and feature-restraint rules (library/tooling first,
  admission-gated language candidates).
- `docs/goosy-m2-design.md` — M2 research, soundness boundary, shipped
  refinement improvements, and deferred items.
- `docs/goosy-beyond-goose.md` — what Goosy can enforce or express that
  Goose cannot, with side-by-side examples and limits.
- `docs/blog-scala-blood-goosy.md` — technical blog on the Scala/Blood
  ideas behind Goosy's capabilities and refinements, and what was left out.
- `docs/blog-goosy-beyond-goose-en.md` — companion blog on what the new
  features let Goosy do on top of Goose (English).
- `docs/blog-goosy-beyond-goose.md` — companion blog on what the new
  features let Goosy do on top of Goose (Chinese).
- `docs/goosy-sync.md` — upstream Goose sync and merge runbook.
- `vscode/` — official Goosy VS Code extension (`goosy-language.vsix`, extension id `ZHENGSY.goosy-language`).
- `zed/` — official Goosy Zed extension (Goosy tree-sitter queries, snippets, run tasks and `goosy lsp`).
- `test/typing/goosy_*.goose` — 3 positive fixtures.
- `test/errors/goosy_*.goose` — 10 parse/resolution rejection fixtures.
- `test/errors_tc/goosy_*.goose` — 11 typecheck rejection fixtures.
- `test/blood-parity/goosy/` — 18 adaptations of `jkindrix/blood 0.2.0`
  effect-system tests, plus `run.sh` and the comparison report.
- `test/blood-examples/` — Blood 0.0.27 example probes, Goosy sample
  comparison runner (`run.sh`), and full inspection/mapping report.
- `samples/36_goosy_contracts.goose` — end-to-end Goosy contract sample.
- `samples/37_blood_memfs_defer.goose` through
  `samples/44_blood_nested_layers.goose` — Blood 0.0.27 example
  adaptations verified against actual Blood output.
- `samples/52_goosy_capabilities_uses.goose` through
  `samples/66_goosy_refinement_trust_boundary.goose` — one focused runnable
  sample per capability/refinement feature, plus
  `samples/67_goosy_showcase.goose` combining most features in one deployment
  harness.
- Upstream Goose docs (`docs/tutorial.md`, `docs/reference.md`,
  `docs/goose_spec.md`, `docs/stdlib.md`, `bench/`, `stdlib/`) describe
  the inherited language.

## Prerequisites

For Goosy itself (verified on macOS arm64 with Apple Clang; the upstream build
also supports Linux with a C++20 compiler):

- CMake 3.27 or later
- A C++20 compiler (Clang, GCC, or MSVC)
- Python 3 (for the Goose test and sample runners)
- Ninja is optional but used in the commands below (`-G Ninja`); omit it to use
  the platform's default generator
- TinyCC is bundled in `third_party/` and needs no separate install

Goosy's core build does not need LLVM, Rust, or Blood. Building Blood for the
reference comparison is optional and requires Rust/Cargo, LLVM 18, and a C
compiler; see the Blood report for the exact commands used.

## Build

```bash
cmake -B build -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build build
./build/goosy version
```

If Ninja is unavailable, configure with the default generator instead:

```bash
cmake -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build
```

The compiler locates Goosy's standard library relative to the source tree it
was built from. No installation step is needed for local runs.

## Run and test

All commands below start in the repository root unless noted.

### Positive Goosy fixtures

```bash
./build/goosy run test/typing/goosy_capabilities.goose
# 100 106 19 7 7

./build/goosy run test/typing/goosy_refinements.goose
# 12 5 8 -4 6 0.5 true

./build/goosy run test/typing/goosy_explicit_handles.goose
# 10 20 20
```

Compare against the blessed outputs in `test/expected/goosy_*.out`.

### Rejection fixtures

`test/errors/` fixtures fail during parsing or declaration resolution;
`test/errors_tc/` fixtures parse and fail during type checking. Each fixture
contains a `// error:` substring that must appear in the diagnostic.

```bash
./build/goosy --check test/errors_tc/goosy_cap_missing_use.goose; echo $?   # 1
./build/goosy --check test/errors_tc/goosy_refine_literal_arg.goose; echo $? # 1
./build/goosy --check test/errors/goosy_cap_duplicate.goose; echo $?          # 1
```

The full fixture runner checks every declaration, dump/reparse roundtrip,
typecheck rejection, generated C, and expected output when C generation is
enabled.

### Blood parity fixtures

```bash
test/blood-parity/run.sh
# blood parity: 18/18 passed
```

The script uses `build/goosy` by default; pass a compiler path as its argument
or set `GOOSE`. Positive fixtures are executed with `goosy run` and compared
against their `// EXPECT:` lines. Rejection fixtures are checked with
`goosy --check` and all `// error:` lines must appear in the diagnostic output.

### Blood 0.0.27 example comparison

With Blood 0.0.27 installed at `~/.blood/bin/blood` (override with `BLOOD`, or
pass Goosy's compiler path as the first argument):

Sample-to-probe mapping:

| Blood example(s) | Goosy program | Blood comparison probe |
|---|---|---|
| `hello.blood`, `memfs.blood`, `defer.blood` | [`samples/37_blood_memfs_defer.goose`](samples/37_blood_memfs_defer.goose) | [`test/blood-examples/blood/b37_memfs_defer/main.blood`](test/blood-examples/blood/b37_memfs_defer/main.blood) |
| `top3.blood` | [`samples/38_blood_top3.goose`](samples/38_blood_top3.goose) | [`test/blood-examples/blood/b38_top3/main.blood`](test/blood-examples/blood/b38_top3/main.blood) |
| `cli/main.blood` | [`samples/39_blood_cli.goose`](samples/39_blood_cli.goose) | [`test/blood-examples/blood/b39_cli/main.blood`](test/blood-examples/blood/b39_cli/main.blood) |
| `concurrency.blood`, `par_bytes_tests.blood` | [`samples/40_blood_tasks.goose`](samples/40_blood_tasks.goose) | [`test/blood-examples/blood/b40_tasks/main.blood`](test/blood-examples/blood/b40_tasks/main.blood) |
| `kqueue_server.blood`, `io.blood` | [`samples/41_blood_kv_protocol.goose`](samples/41_blood_kv_protocol.goose) | [`test/blood-examples/blood/b41_kv_protocol/main.blood`](test/blood-examples/blood/b41_kv_protocol/main.blood) |
| `filter.blood`, `byte_keys.blood`, `bytes.blood` | [`samples/42_blood_text_filters.goose`](samples/42_blood_text_filters.goose) | [`test/blood-examples/blood/b42_text_filters/main.blood`](test/blood-examples/blood/b42_text_filters/main.blood) |
| Blood guide `Percent` refinement | [`samples/43_blood_refinements.goose`](samples/43_blood_refinements.goose) | [`test/blood-examples/blood/b43_refinements/main.blood`](test/blood-examples/blood/b43_refinements/main.blood) |
| standalone `easyracer` / `llm-gateway` layer patterns | [`samples/44_blood_nested_layers.goose`](samples/44_blood_nested_layers.goose) | [`test/blood-examples/blood/b44_nested_layers/main.blood`](test/blood-examples/blood/b44_nested_layers/main.blood) |

Run comparison from the repository root:

```text
$ test/blood-examples/run.sh
PASS b37_memfs_defer <-> 37_blood_memfs_defer.goose
PASS b38_top3 <-> 38_blood_top3.goose
PASS b39_cli <-> 39_blood_cli.goose
PASS b40_tasks <-> 40_blood_tasks.goose
PASS b41_kv_protocol <-> 41_blood_kv_protocol.goose
PASS b42_text_filters <-> 42_blood_text_filters.goose
PASS b43_refinements <-> 43_blood_refinements.goose
PASS b44_nested_layers <-> 44_blood_nested_layers.goose
--- refinement trap/check pair ---
PASS b43_trap (Blood runtime trap, exit 101)
PASS goosy/percent_trap.goose (compile-time rejection)
---
blood examples: 10/10 checks passed
```

Each paired check runs an adapted Blood package with the actual Blood CLI and
compares its stdout byte-for-byte with the matching Goosy sample in
`samples/37_...` through `samples/44_...`. The report in
[`test/blood-examples/README.md`](test/blood-examples/README.md)
records every installed and standalone Blood example inspected, the Goosy
mapping for each, and the deliberate refinement difference: Blood traps at
runtime on `Percent(101)` while Goosy rejects the same constant at compile
time.

### Sample 36 (JIT and C backend)

```bash
./build/goosy run samples/36_goosy_contracts.goose
# month 12 small 6 quarter 2 ratio 0.5
# real 100 106 mock 19
# handle 100 7
# local 7

./build/goosy build samples/36_goosy_contracts.goose -o /tmp/goosy36
/tmp/goosy36
rm -f /tmp/goosy36
```

The Blood 0.0.27 adaptations 37-44 are likewise run as normal samples:

```bash
./build/goosy run samples/37_blood_memfs_defer.goose
./build/goosy run samples/44_blood_nested_layers.goose
python3 samples/run_samples.py --exe build/goosy
```

### Format, roundtrip, and dump

```bash
./build/goosy --roundtrip --check test/typing/goosy_capabilities.goose >/dev/null
./build/goosy format --verify test/typing/goosy_*.goose test/errors_tc/goosy_*.goose
```

The parse-error fixtures in `test/errors/` cannot be formatted because they do
not parse; `format --verify` skips them by design.

### Full Goose regression suite

```bash
python3 test/run_tests.py --exe build/goosy --nocgen -j 4
```

`--nocgen` runs the parse/resolve/typecheck/roundtrip checks without building
generated C. The upstream suite includes graphics, audio, UI, and physics
fixtures that may fetch external packages (`goose_gfx`, SDL, Nuklear/Box3D)
through `~/.goose` when they are not prebuilt; on an offline machine those
tests can block on network cloning. The Goosy fixtures, Blood parity programs,
format checks, and sample 36 are self-contained and do not need those packages.

## Test matrix

| Suite | Count | What it verifies |
|---|---:|---|
| `test/typing/goosy_*.goose` | 3 | Positive capability, refinement, and explicit-handle behavior with expected outputs |
| `test/errors/goosy_*.goose` | 10 | Parse/resolution rejection of malformed capabilities, provisions, and refinements |
| `test/errors_tc/goosy_*.goose` | 11 | Typecheck rejection of missing/duplicate capabilities, bad provision targets/ops, and refinement violations |
| `test/blood-parity/goosy/*.goose` | 18 | `jkindrix/blood 0.2.0` effect-system cases adapted to Goosy (13 positive, 5 rejection) |
| `test/blood-examples/run.sh` | 10 checks | Eight Blood 0.0.27 probe-vs-Goosy output pairs, Blood runtime refinement trap, Goosy compile-time rejection |
| `samples/36_goosy_contracts.goose` | 1 | End-to-end Goosy contract program run via JIT and native C backend |
| `samples/37_*` through `samples/44_*` | 8 | Blood 0.0.27 example adaptations with expected outputs run through the sample runner and Blood comparison runner |
| `test/run_tests.py --nocgen` | upstream | Full Goose front-end and roundtrip suite (package-dependent tests may need network) |

## Implementation notes

All Goosy behavior is implemented in the compiler front end (paths relative to the repository root):

| Area | Files |
|---|---|
| AST declarations, clauses, refinement metadata | `src/ast.h` |
| Parser (contextual `cap`/`uses`/`provide`/`where`) | `src/parser.h` |
| Declaration validation and refinement alias chains | `src/resolve.h` |
| Refinement predicate validation/evaluator | `src/goosy.h` |
| Refinement checks at value-fit sites | `src/typecheck_exprs.h` |
| Capability checking and `provide` redirection | `src/typecheck_calls.h` |
| Dump/roundtrip and traversal stubs | `src/dump.h`, `src/clone.h`, `src/optimize.h`, `src/codegen_nodes.h`, `src/typecheck_nodes.h` |
| Header wiring | `src/main.cpp` |

Generated C for capability and refinement programs contains no capability
tables, handler frames, mocks, refinement checks, or other runtime support.
Function signatures and data layout are unchanged from Goose.

## Upstream sync

See [`docs/goosy-sync.md`](docs/goosy-sync.md). The fork baseline is
Goose commit `7c8d016b` tagged `sync/goose-2026-12-30`; syncs use merge commits
from `upstream` and preserve the Goosy front-end hooks listed there.

## License

Goosy's original additions — its compiler extensions, documentation, tests,
samples, and comparison fixtures in this fork — are released under the
**MIT No Anthropic License (MITNA)** in [`LICENSE-MITNA`](LICENSE-MITNA). In
addition to the standard MIT permissions, MITNA does not grant rights to
Anthropic PBC or its affiliates/successors to use, copy, modify, train on,
evaluate, or exploit the software or derivative works.

Goosy is a fork of Goose, which is licensed under the Apache License 2.0.
The upstream Goose source and files derived from it remain under Apache
License 2.0, as stated in [`LICENSE`](LICENSE); the MITNA text is kept in
[`LICENSE-MITNA`](LICENSE-MITNA) for Goosy-original work. Retain both notices
and comply with Apache-2.0 when redistributing this checkout. The MITNA
condition applies to Goosy-original work and does not purport to add
restrictions to upstream Goose code.

The Blood 0.0.27 example probes and Goosy adaptations under
`test/blood-examples/` and `samples/37_*` through `44_*` are
derived from Blood's MIT-licensed examples (`Copyright (c) 2026 Anomaly`) and
retain that attribution; the full Blood MIT notice is preserved in
[`test/blood-examples/LICENSE-BLOOD-MIT.txt`](test/blood-examples/LICENSE-BLOOD-MIT.txt).
Goosy's original adaptation and documentation work is also released under
MITNA. See the header comment in each probe and
[`test/blood-examples/README.md`](test/blood-examples/README.md).

## Author

**Simon Zheng** is the author and maintainer of Goosy: the compile-time capability
and scalar-refinement extensions, tests, samples, documentation, and Blood
comparison work. Upstream Goose is authored by Wouter van Oortmerssen and
contributors; see [upstream Goose](https://github.com/aardappel/goose).

## Credits

Goose was created by Wouter van Oortmerssen and its upstream contributors.
Blood is created by `jkindrix` and its contributors; its effect-row and handler
tests in `jkindrix/blood 0.2.0` served as the reference for Goosy's capability
comparison. The separately installed `anomalyco/blood` 0.0.27 examples and
their MIT-licensed service/layer patterns served as the reference for samples
37-44 and `test/blood-examples/`.
