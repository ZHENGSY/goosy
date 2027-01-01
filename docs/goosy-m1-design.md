# M1 design note: capability clarity and ergonomics

**Author:** Simon Zheng

**Status:** Implemented

This note records the design and verification of milestone M1 in
[`goosy-roadmap.md`](goosy-roadmap.md).

## 1. Local lexical `provide`

### Syntax and semantics

`provide` can now introduce a nested lexical scope as a statement:

```goose
provide { Clock = MockClock, Fs = MockFs } {
    // Clock::op and Fs::op here redirect to MockClock / MockFs
}
```

The rule is the same as function-body `provide`: `Cap::op(...)` calls in the
scope resolve at compile time to `Impl::op(...)`, and calls requiring a
provided capability are discharged. The scope ends at the closing brace.
Ordinary `provide` on a function header remains supported, written without braces as `fn f() provide Cap = Impl uses ... -> T` (or before the result type when there is no `uses` clause).

Nested functions declared inside the block inherit the local provision
(`SFunction::inheritedprovides`, set when the nested function is declared).
Lookup order is innermost block, then inherited block provisions, then
function-header provisions, then outer functions. Local provision is
front-end metadata only: the block generates the same C as an ordinary block
and is cloned/optimized with its bindings preserved for diagnostics.

### Validation

Local bindings are resolved in their enclosing function/global namespace:
unknown capabilities (with edit-distance suggestion), unknown implementation
namespaces, and duplicate capabilities within one clause are rejected during
resolution. `provide` remains rejected on `extern fn`.

## 2. Capability operation conformance

In Goose, a capability's operations are the functions declared in the
capability's namespace:

```goose
cap Clock;
fn Clock::now() uses Clock -> u64 { ... }
```

When resolving any header `provide Clock = Impl` or local
`provide { Clock = Impl } { ... }` block, the compiler checks that `Impl` exposes at least one compatible
overload for each operation name in `Clock`'s namespace. Overloads of one leaf
name are treated as one parametric operation (matching the Blood-adapted
`Emit::emit(i32) / Emit::emit(i64)` pattern); only one compatible overload is
required per implementation namespace, and actual call types are still
checked at call sites. Mismatched parameter/return arity or non-generic type
rendering is reported as incompatible. This catches a missing operation even
when the provider never calls it.

## 3. Capability audit in the existing claims report

The upstream claims implementation (`--claims`, `--claims-json`,
`--claims-since`) is already part of the baseline (`7c8d016b`). Rather than
adding a separate `--capabilities` command, M1 extends the claims report:

- Text report adds, when present:
  - `uses      Clock, Fs`
  - `provide   Clock = MockClock, Fs = MockFs`
  - `cap call  <callee> requires <cap> (<via>) at file:line`
  - `cap op    Clock::now -> MockClock::now at file:line`
- JSON report adds optional fields per function only when present:
  - `"uses": ["Clock", ...]`
  - `"provides": [{"cap": "Clock", "impl": "MockClock"}]`
  - `"capabilityCalls": [{"file", "line", "callee", "cap", "via"}]`
  - `"capabilityRedirects": [{"file", "line", "cap", "impl", "op"}]`

`via` is `uses` or `provide Cap = Impl` (or `missing` on a rejected call).
Entries are recorded during typechecking and deduplicated by source
location/callee/cap/kind in the report, since specialization can check the
same source call more than once. Functions with no capability metadata emit
no extra fields, so existing claims golden outputs are unchanged. The fields
are optional to `--claims-since`'s JSON reader.

The capability contract is a declared authority dimension beside the existing
runtime `effects` field; it does not replace `requires`/`ensures`, abort
checks, or `abortfree`.

## 4. Actionable diagnostics

- Unknown capability declarations in `uses` or `provide` append
  `; did you mean <Cap>?` when a close edit-distance match exists.
- Missing-capability call errors append the exact repair:
  `; add Clock to the uses of main or provide Clock = <Impl> in the enclosing function header`
  (or the global-initializer equivalent), while preserving the existing
  stable substring.
- Missing provided operations name the implementation namespace, leaf, and
  capability operation; incompatible signatures say they are not compatible.
- Duplicate/unknown/namespace diagnostics retain their previous messages.

## 5. Tests

New fixtures:

- `test/typing/goosy_local_provide.goose` — positive local provide, nested
  function inheritance, and restoration after the block.
- `test/errors/goosy_local_provide_unknown_cap.goose` — typo suggestion.
- `test/errors/goosy_local_provide_unknown_ns.goose` — unknown namespace.
- `test/errors/goosy_local_provide_duplicate.goose` — duplicate binding.
- `test/errors/goosy_provide_missing_uncalled.goose` — conformance on an
  uncalled operation.
- `test/errors/goosy_provide_bad_sig.goose` — incompatible operation signature.
- `test/errors/goosy_cap_typo.goose` — capability suggestion in `uses`.

Verification from `goosy/`:

```bash
cmake --build build
./build/goosy run test/typing/goosy_local_provide.goose
./build/goosy check --claims test/typing/goosy_local_provide.goose
./build/goosy check --claims-json test/typing/goosy_local_provide.goose
./build/goosy --roundtrip --check test/typing/goosy_local_provide.goose
./build/goosy format --verify test/typing/goosy_local_provide.goose
test/blood-parity/run.sh
```

All Goosy positive and rejection fixtures pass, and Blood parity remains
18/18.
