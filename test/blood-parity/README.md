# Blood effect-system parity fixtures

These Goosy adaptations and their comparison report were authored by
**Simon Zheng**. They adapt Blood's effect-system golden tests to Goosy's compile-time
capability model. They are not a claim that Goosy implements Blood's runtime
algebraic-effect handlers: they test that Goosy's static `uses` / `provide` /
function-value checks preserve the observable outcomes (and rejection behavior)
of the corresponding Blood tests wherever the two models overlap.

## Reference checkout

- Repository: <https://github.com/jkindrix/blood>
- Commit tested: `3ceccbd2d0a57d43bf6d45a197fdc90d553eddf2` (2026-12-12)
- Compiler: Blood `0.2.0` bootstrap (`cargo build --release -p bloodc` with
  Rust and LLVM 18, plus `blood-runtime` and a locally compiled
  `runtime/runtime.o`).
- Golden tests: `tests/golden/<name>.blood` in that checkout.

## Running the Goosy side

From `goosy/`:

```bash
test/blood-parity/run.sh
```

or with an explicit compiler path:

```bash
test/blood-parity/run.sh /path/to/goosy
```

The script checks 18 fixtures: 13 positive programs compared against their
`// EXPECT:` lines, and 5 rejection fixtures whose `// error:` substrings must
appear in `goosy --check` output. All 18 pass.

## Running Blood for comparison

With the Blood checkout at the reference commit and a bootstrap build already
present (LLVM 18 required):

```bash
cd /path/to/blood
cargo build --release -p blood-runtime
clang -c runtime/runtime.c -o runtime/runtime.o

# Positive tests compile and run; check the printed lines against the
# // EXPECT: comments in the original test.
src/bootstrap/target/release/blood run tests/golden/t03_effect_counter.blood --quiet --color never

# Rejection tests fail compilation/typechecking.
src/bootstrap/target/release/blood check tests/golden/t06_err_undeclared_effect.blood --quiet --color never
```

The result below was captured from the bootstrap compiler on macOS arm64. It is
reported as observed: six positive Blood tests fail to compile under this
bootstrap build even though their source files carry `// EXPECT:` markers, so
the Goosy fixtures for those cases use the golden marker output, not a
successful Blood binary run.

## Comparison results

### Positive adaptations (13)

| Test | Blood golden expectation | Blood `0.2.0` bootstrap result | Goosy result |
|---|---|---|---|
| `t03_effect_accumulator` | `15` | Compile error `E0201` (return clause type mismatch: expected `i32`, found `()`) | `15` |
| `t03_effect_counter` | `3` | `3` | `3` |
| `t03_effect_fn_generic_pure_to_effectful` | `42` | Compile error `E0306` (`` `unknown` is not an effect `` at handler header) | `42` |
| `t03_effect_parametric_handlers` | `30`, `300` | Compile error `E0201` (return clause type mismatch: expected `i32`, found `()`) | `30`, `300` |
| `t03_effect_scope_leak_cross` | `// COMPILE_FAIL: undeclared effect` (Blood GAP 3A) | Rejected as expected: `E0308` function performs undeclared effects: `Log` | Accepted: `logged:42`, `emitted:42` (deliberate Goosy divergence) |
| `t03_effect_stateless` | `42` | `42` | `42` |
| `t03_effect_subtype_pure` | `99` | Compile error `E0306` (`` `unknown` is not an effect `` at handler header) | `99` |
| `t05_closure_effect_row` | `42`, `7` | `42`, `7` | `42`, `7` |
| `t05_effect_handler_swap` | `3`, `7` | `3`, `7` | `3`, `7` |
| `t05_effect_return_advanced` | `25` | `25` | `25` |
| `t05_effect_return_transform` | `20`, `3` | Compile error `E0201` (return clause type mismatch: expected `i32`, found `()`) | `20`, `3` |
| `t05_effect_state_loop_many` | `1000` | `1000` | `1000` |
| `t05_effect_three_effects` | `42` | `42` | `42` |

Summary for positives: Blood's bootstrap binary matched **7/13** golden
outputs, rejected 1/13 as its own `COMPILE_FAIL` case, and failed to compile the
remaining 5/13 with the errors shown above. Goosy matched the runtime golden
output for all **12** runtime-positive tests and accepted the cross-effect
scope case (`t03_effect_scope_leak_cross`) by design.

### Rejection adaptations (5)

| Test | Blood `0.2.0` bootstrap result | Goosy result |
|---|---|---|
| `t06_err_effect_fn_generic_effectful_to_pure` | `E0308` function performs undeclared effects: `IO` | Rejected: `apply_pure` does not declare `IO` |
| `t06_err_effect_row_mismatch` | `E0308` function performs undeclared effects: `Log` | Rejected: `needs_state` does not declare `Log` |
| `t06_err_effect_subtype_wrong_direction` | `E0308` function performs undeclared effects: `IO` | Rejected: `apply_pure` does not declare `IO` |
| `t06_err_undeclared_effect` | `E0308` function performs undeclared effects: `Logger` | Rejected: `pure_function` does not declare `Logger` |
| `t06_err_unhandled_effect` | `E0301` unhandled effect `Logger` | Rejected: `main` does not declare `Logger` |

Blood and Goosy both reject all five ill-typed programs; only the diagnostic
wording differs.

## How the adaptations map Blood features to Goosy

| Blood feature | Goosy adaptation |
|---|---|
| `effect E { op ... }` | `cap E;` plus `fn E::op(...) uses E` declarations |
| `fn f() / {E}` | `fn f() uses E` |
| `with Handler { state: ... } handle { ... }` | `provide E = MockNamespace` in a function header or local `provide { E = MockNamespace } { ... }` scope |
| Mutable handler state | Static variable in the mock namespace implementation (ordinary data, reset by the provider wrapper) |
| Handler `return(x) { expr }` transformation | Arithmetic performed explicitly in the provider wrapper after the effectful helper returns |
| `resume(value)` / `perform E.op(...)` | Ordinary qualified call redirected statically by `provide`; operation returns a normal value |
| Parametric effect `Emit<T>` with two handlers | Overloaded `Emit::emit(i32)` / `Emit::emit(i64)` with matching mock namespaces |
| `pure <: {IO}` function subtyping | Generic function-value caller with a `uses` contract; pure producers accepted, effectful producers rejected when the caller lacks the capability |
| Cross-handler effect scope leak (`t03_effect_scope_leak_cross`) | All capabilities provided in the enclosing lexical scope, so Goosy accepts the combined effect chain (unlike Blood's documented GAP 3A) |

Because Goosy has no runtime continuation or handler stack, the `provide`
adaptations only preserve results by expressing the same computation with
ordinary static state and helper functions. Runtime-handler tests that rely on
aborts, multi-shot resumption, re-performing effects, or nested dynamic handler
state are intentionally not claimed as equivalent; see the untried candidates
listed in the Blood test tree if runtime effects are added to Goosy later.
