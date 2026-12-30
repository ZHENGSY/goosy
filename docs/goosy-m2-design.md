# M2 design note: refinement leverage

**Author:** Simon Zheng

**Status:** Under development

This note records the research, design, and shipped slice of milestone M2 in
[`goosy-roadmap.md`](goosy-roadmap.md). The goal is to get more compile-time
value from scalar refinement types while keeping every new check front-end-only
and free of runtime traps.

## 1. Soundness boundary

A refinement predicate is currently checked only where the value is decidable at
compile time. A non-constant value is accepted without a runtime check:

```goose
type Month = u8 where self >= 1 && self <= 12;

fn use_runtime(n: u8) {
    let m: Month = n;      // accepted: n may be anything at run time
    print(m);
}
```

This makes one tempting integration **unsound**: refinement predicates must not
be fed into Goose's `requires`/`ensures` proof facts as if every value of type
`Month` had been checked. `n` above is a runtime `u8`, so the compiler cannot
assume `1 <= n <= 12` in the proof engine. Doing so would either be wrong or
would require inserting runtime checks, which violates Goosy's zero-runtime
contract. That integration is therefore deferred until there is a separate
sound design (for example, an opt-in runtime-checking boundary), not attempted in
this milestone.

The safe direction is the opposite: improve what can be **decided statically**
without changing the runtime representation.

## 2. Shipped: wider compile-time evaluation at fit sites

Previously a refinement fit site inspected the value kind produced by the type
checker. Literals and named global constants were folded, but an annotated local
binding such as `let x: u8 = 13;` did not carry its constant value into a later
fit site.

The checker already records immutable local constants in `VarDef`
(`constknown`, `constval`, `constfval`, and the `constfrom` chain) for its own
constant-dependent checks. M2 reuses that knowledge in the refinement check:

- an immutable `let`/`const` whose initializer the checker folded is evaluated
  at later fit sites;
- expressions over literals and such immutable constants are evaluated with the
  same small compile-time evaluator (`+`, `-`, `*`, `/`, `%`, shifts, bitwise,
  comparisons, short-circuit logical operators);
- mutable `var` bindings, call results, and other runtime values remain accepted
  without a runtime check;
- a writable reference in the constant's `constfrom` chain disables folding
  conservatively;
- no generated C changes: this only feeds the existing compile-time refinement
  diagnostic.

Examples:

```goose
type Month = u8 where self >= 1 && self <= 12;

fn main() {
    let bad: u8 = 13;
    let x: Month = bad;        // error: value 13 does not satisfy Month
    let base: u8 = 12;
    let y: Month = base + 1;   // error: value 13 does not satisfy Month
    var late: u8 = 13;
    let z: Month = late;       // accepted: runtime value
}
```

## 3. Shipped: conservative predicate diagnostics

At alias resolution, M2 adds two conservative analyses:

1. **Numeric range analysis** for a conjunction of comparisons of `self`
   against a constant, intersected with the base scalar's storage range. It
   detects obviously empty predicates and contradictions with a refinement
   chain. The analysis is deliberately partial: unsupported subexpressions
   (for example `self % 2 == 0` or `||`) mark it incomplete and produce no
   false diagnostics.
2. **Boolean truth-table analysis** evaluates the predicate for `self = true`
   and `self = false` through the same evaluator. It detects predicates that
   accept nothing (`self && !self`) or accept both values (`self || !self`).

Diagnostics emitted:

- **Error:** `refinement type X has an unsatisfiable predicate for its base
  scalar type` (numeric), or `... has an unsatisfiable predicate (no boolean
  value satisfies it)` (boolean).
- **Warning:** `refinement type X predicate does not narrow base refinement
  type Y` when a derived alias adds no range restriction beyond its base chain.
- **Warning:** `refinement type X predicate accepts every value of its base
  scalar type` / `... of bool` when the predicate is tautological.

Only clearly decidable cases are reported; `Even` and other predicates whose
constraint is outside the simple conjunction/range fragment stay quiet.
Existing refinement fixtures emit no warnings.

## 4. Deliberately deferred

| Candidate | Decision | Reason |
|---|---|---|
| Feeding refinement predicates into Goose `requires`/`ensures` proof facts | Deferred | Non-constant values are accepted unchecked; treating a refined type as a runtime invariant would be unsound unless runtime checks or a full verifier were added. |
| Refinement-aware `match` exhaustiveness hints | Deferred | Match exhaustiveness operates on the base scalar type and currently has no sound, cheap way to use constant-only predicates without misleading diagnostics. |
| Runtime `.check` helpers / runtime traps / SMT solver | Non-goal for core M2 | They would add runtime code or a heavy proof engine and duplicate Goose's existing runtime validation and contract tools. |

## 5. Tests

New fixtures added with this slice:

- `test/typing/goosy_refinement_constants.goose` — immutable locals and
  constant expressions accepted, mutable runtime value accepted.
- `test/typing/goosy_refinement_diagnostics.goose` — warning-only diagnostics
  for redundant/tautological predicates, with exact `// warning:` markers.
- `test/errors_tc/goosy_refine_local_let.goose` — invalid constant through an
  immutable local.
- `test/errors_tc/goosy_refine_local_expr.goose` — invalid constant through an
  immutable local expression.
- `test/errors/goosy_refine_unsat.goose`,
  `goosy_refine_unsat_direct.goose`, `goosy_refine_unsat_bool.goose` —
  unsatisfiable predicate rejections.

Run from `goosy/`:

```bash
cmake --build build
./build/goosy run test/typing/goosy_refinement_constants.goose
./build/goosy check test/typing/goosy_refinement_diagnostics.goose
./build/goosy --check test/errors/goosy_refine_unsat.goose
./build/goosy --check test/errors_tc/goosy_refine_local_let.goose
test/blood-parity/run.sh
```

The implementation stays in `src/goosy.h` (evaluator and conservative bounds),
`src/resolve.h` (alias diagnostics), and `src/typecheck_exprs.h` (fit-site
evaluation). It does not modify code generation, runtime support, or data
layout.
