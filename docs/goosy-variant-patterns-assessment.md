# Variant types and pattern matching: assessment and plan

**Author:** Simon Zheng

**Status:** Assessment (core already exists in Goose; extensions admission-gated)

This note evaluates the recent Variant Type / Pattern Matching proposal
against the current Goose/Goosy implementation and records what belongs in
the language compiler, what is already covered, and what is intentionally
deferred.

## 1. What already exists in Goose

Goose already has a closed, inline algebraic data type and exhaustive pattern
matching in `enum` and `match`:

| Proposal concept | Goose/Goosy today | Status |
|---|---|---|
| Closed variant/sum type `type T = | A | B` | `enum T { A, B }` | Implemented |
| Inline tag + payload, no heap | `enum` tag + inline payload; fixed/variable modes | Implemented |
| Generic variants | `enum Opt<T> { None, Some { v: T } }` | Implemented |
| Constructor calls | `Shape.Circle { r: 1.0 }` / `Opt<i64>.Some { v: 1 }` | Implemented (named fields, `.` syntax) |
| Exhaustiveness for closed enum | every variant or `_`; missing variant error | Implemented |
| Unreachable duplicate arm | duplicate/already-covered variant error | Implemented |
| Match expression | `match` is an expression; arms join types | Implemented |
| Payload by value / by reference | `Variant v` / `Variant &v` (variable mode only) | Implemented |
| Integer range/list match | literals, ranges, comma lists, `_` required | Implemented |
| Nested/struct patterns | not supported beyond payload binder + nested match | **Gap** |
| Leading `|` and positional constructors | Goose uses comma arms, `.` constructors with named fields | Different syntax; not adopted |
| Refinement-aware exhaustiveness | deliberately deferred (refinements are constant-only) | Frozen |
| Inline recursive variant | rejected by fixed-size layout; recursion needs explicit optional/reference | By design |
| Guard patterns | not implemented | Deferred |

A runnable existing-capability example is `samples/51_goosy_variant_patterns.goose`.
A non-exhaustive match already produces a compiler error; see
`docs/reference.md` §9 (`Enums` and `match`).

## 2. Why not add a second `type ... = | ...` syntax?

Goose already has `enum` for the same closed sum-type semantics, including
fixed/variable layout modes, generics, exhaustiveness and unreachable-arm
checks. Adding a parallel `type` variant syntax would duplicate an existing
type constructor and violate the feature-admission rule:

1. **Inexpressibility** — existing `enum` already expresses the core sum type;
2. **Necessity** — no repeated case requires a second spelling;
3. **Orthogonality** — duplicates `enum`/`match`;
4. **Reducibility** — a syntax sugar around `enum` if ever wanted;
5. **Cost** — extra grammar, dump/LSP/tree-sitter and docs surface for no new
   semantic guarantee.

The same applies to mandatory leading `|` and `Result::Ok(...)` spelling:
Goose's `Shape.Circle { ... }` plus comma-separated arms are established
conventions. A sugar could be considered only after real demand.

## 3. Genuine gaps and classification

| Gap | Level | Recommendation |
|---|---|---|
| Nested constructor patterns (`Wrap(Some(v))`) | Language compiler | Candidate, admission-gated. Current composition uses nested `match`; adding nested patterns needs Pattern AST tree, decision-tree lowering, exhaustiveness/redundancy across nesting. |
| Struct/record field patterns (`User { id, age }`) | Language compiler | Candidate; same decision-tree work. Existing field access is explicit and lifetime-safe. |
| Guard patterns | Language compiler | Deferred; guards are not exhaustiveness proofs and need careful reachability rules. |
| Positional payload sugar | Language/sugar | Not now; `enum` named payload fields are clearer and match Goose syntax; struct wrapper can simulate. |
| Refinement-aware exhaustiveness | Language/type system | Frozen; refinements are compile-time constant contracts, not runtime proof facts. |
| Recursive inline variant | Type layout | Keep rejected; recursion must use an explicit optional/reference (`enum List { Nil, Cons { v: i64, next: List? } }` already works). |
| DSL decomposition | Package level | Logic/probability packages (`packages/logic`, `packages/prob`) provide structured relations/distributions without adding ADT syntax. |

## 4. Implementation plan if nested/struct patterns are admitted later

Only after a concrete repeated need and a separate design note:

1. **Pattern AST** — extend `Pattern`/`PatItem` to a recursive pattern tree
   (variant, wildcard, binder, literal, struct/record, nested) while keeping
   existing flat forms and diagnostics backward compatible.
2. **Parser & dump/format/LSP/tree-sitter** — support nested/struct patterns
   in match arms; preserve existing comma-arm syntax and line spans.
3. **Typecheck** — check each subpattern against payload/field types, bind
   pseudo-variables with normal ownership/copy/reference rules; reject
   resizable payload bindings as today.
4. **Exhaustiveness/redundancy** — use a pattern matrix / decision tree
   (Maranget-style) over closed enum constructors and records; guards do not
   count toward exhaustiveness unless decidable.
5. **Codegen** — lower to ordinary tag tests/field loads/branches without
   temporary heap objects; preserve data-stack lifetime rules and existing
   C ABI.
6. **Tests** — positive/negative fixtures for nesting, shadowing, by-ref
   payloads, variable/fixed enums, unreachable arms, missing constructors,
   and generated C parity.

Until then, the language-level recommendation is: **use existing `enum` +
`match`; do not add duplicate Variant Type syntax; keep nested/struct pattern
extension behind the admission rule.**

## 5. Example mapping (existing syntax)

```goose
enum Result { Ok { value: u64 }, Err { code: u32 } }
enum Inner { Some { value: u64 }, None }
enum Outer { Wrap { inner: Inner }, Empty }

fn result_value(r: Result) -> u64 {
    match r {
        Ok v => v,
        Err e => e.code as u64,
    }
}

fn nested_value(o: Outer) -> u64 {
    match o {
        Wrap i => match i {
            Some v => v,
            None => 0,
        },
        Empty => 0,
    }
}
```

This uses existing closed variants, inline payloads, exhaustive matching and
nested matches; no new compiler feature is required for the core proposal.
