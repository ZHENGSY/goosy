# Goosy feature and library candidate assessment

**Author:** Simon Zheng

**Status:** assessment / backlog (no feature in this note is committed).
This note evaluates what is worth adding next under Goosy's current memory
model and language-feature restraint, and separates **language features** from
**library/tooling realizations**. It uses the existing admission rule
(inexpressibility, necessity, orthogonality, reducibility, cost,
semantic preservation) and the invariant that default Goosy contracts stay
compile-time-only.

Related: [`goosy-roadmap.md`](goosy-roadmap.md),
[`goosy-capability-system-spec.md`](goosy-capability-system-spec.md),
[`goosy-design-boundaries.md`](goosy-design-boundaries.md),
[`goosy-memory-bounds-assessment.md`](goosy-memory-bounds-assessment.md).

## 1. Starting position

After M0–M5 plus validation, the curated core (`cap`, `uses`, `provide`,
bundles, capability interfaces/refined contracts, `uses F`, contextual bounds,
block function values) covers the repeated capability scenarios without
runtime cost. The memory model is deliberately unchanged: no heap, no GC,
scope-owned data stacks, fixed/limited arrays for static capacity, growable
arrays for dynamic data.

Two consequences:

1. **New core capability syntax has a high bar now.** Most remaining ideas are
   either expressible by composition, belong in a library/tool, or were
   explicitly frozen (row variables, runtime handlers, implicit search,
   storable function types with `uses`, runtime refinement traps).
2. **Most near-term value is in libraries/tooling that make the existing
   guarantees usable**, especially where they improve resource explicitness,
   auditable authority boundaries, or testing without changing the language.

## 2. Recommended next: library/tooling candidates (no language change)

| Priority | Candidate | What it provides | Why it fits the model | Implementation notes / evidence |
|---|---|---|---|---|
| **P1 (implemented)** | **Memory report, profiling and budget gate** | Compile-time per-stack strict `bounded`/`unknown`/`unbounded` classification with reasons, stable `buildId`, region identity/contributors; opt-in runtime high-water/peak observation (`region_high_watermark`, `M(t)`, `program_peak_live_memory`); `tools/memreport.py` budget/gate workflow. | Tooling only; uses existing stack assignment/bump pointers; off by default; no ABI/codegen change. See [`goosy-memory-bounds-assessment.md`](goosy-memory-bounds-assessment.md), [`goosy-memory-report-schema.md`](goosy-memory-report-schema.md), [`memreport-tool.md`](memreport-tool.md). | M-MEM-1 and M-MEM-2 v1 implemented; default C byte-identical; bounded execution mode remains design-gated. |
| **P1** | **`packages/syscaps`** (working name: production capability wrappers for OS/IO) | Capability interfaces for a bounded set of system authorities (`Clock`, `Fs`, `Env`, `Stdio`, maybe `Proc`/`Net` subset) with default implementations delegating to the existing `std`/`os` layer, plus deterministic mocks compatible with `capkit`. | Turns Goosy's compile-time authority contracts into an application-visible boundary without changing stdlib or adding runtime DI. | Ordinary package; no heap; only subset of operations with clear contracts; docs/samples showing `provide` test wiring. Decide whether blessed/default; keep `std` direct APIs untouched for compatibility. |
| **P1** | **`packages/bounded`** | Fixed-capacity helpers built on `T[..N]`/`T[N]` and pools: ring buffer/queue, bounded text/sink, checked append returning `bool`/optional, bounded set/map wrapper or capped dictionary helper. | Makes "known capacity" explicit in code, complementing memory reports and design boundaries. No allocator or runtime dispatch. | Ordinary package with fixed-size values; explicit overflow behavior at API surface; tests for full/empty/wrap; no unbounded fallback. |
| **P2** | **Refinement boundary helpers (`packages/validate` or domain package pattern)** | Domain validation functions that check runtime input and only then return the refined alias (e.g. `parse_port`), plus documented guidance for untrusted-input boundaries. | Keeps refinements compile-time-only (no runtime traps) while making the trust boundary explicit and reusable. | No generic predicate reflection; domain-specific constructors returning optional/`bool` + value; docs/tests showing validation at boundary. |
| **P2** | **Capability audit/tooling polish** | Package-boundary capability surface/compat reports from existing `--claims-json`/`capaudit.py` (`interface-hash`, graph, `explain`, unused); clearer missing-capability call-path explanations; optional LSP inlay hints for `uses`/`provide`. | Consumes existing semantic facts; no new language semantics; improves auditability of static contracts. | Extend tools/tests; keep claims as the single source; no second semantic interpretation. |
| **P2** | **Testing helpers beyond `capkit`** | Bounded property/fuzz helper patterns, deterministic scenario harness, golden-output wrapper for tests over fixed arrays/slices. | Test support is ordinary fixed-capacity code; no language/runtime change. | May extend `capkit` or add a small package; document no production/security role. |
| **P3** | **Error/result ergonomics library** | Optional/`Result`-style helper conventions over Goose's trailing `bool`/optional/`return ... from`. | Removes boilerplate without adding exceptions or a second control-flow semantics. | Only if repeated real pain beyond `std/exception`; avoid duplicating existing idioms. |

These items are library/tooling realizations, so they should pass normal
package criteria (small, readable Goose, no heap, bounded state, docs, sample
or fixture) rather than the full language-feature admission rule.

## 3. Small language-feature candidates (admission-gated, later)

These keep the zero-runtime invariant and could be added only if a repeated
need is demonstrated. None is recommended to start before the library/tooling
lanes above.

| Candidate | Fit / value | Cost / risk | Recommendation |
|---|---|---|---|
| **Nested and struct patterns as pure desugaring** | Removes deeply nested `match` noise; compile-time-only sugar; no memory/layout impact. | Exhaustiveness/binding rules, parser/formatter/LSP/tree-sitter sync surface; guards complicate exhaustiveness and should stay out initially. | **Keep as candidate**; implement only nested/struct patterns if repeated real code shows read/error burden; do not add match guards yet. |
| **Package/namespace visibility** | Library ergonomics (private helpers/fields) have real value for package ecosystems. | Large resolution/format/dump surface; upstream Goose has a design note and owns this area; fork-specific syntax would increase sync conflict. | **Prefer upstream alignment**, not a Goosy-only feature; monitor upstream. |
| **Capability bundle shorthand/union syntax** | Small sugar for repeated bundle definitions. | Existing `cap Io = { ... }` and `provide` composition already cover it; would add syntax for little gain. | **Not recommended now**; keep as ordinary bundles/interfaces. |
| **Explicit checked conversion/validation syntax** | Could make runtime refinement boundaries more visible (`validate<T>(...)`). | Runtime check semantics and generic predicate reflection conflict with non-goal runtime traps; library helpers do the job. | **Reject for now**; use `packages/validate` / domain helpers. |
| **Storable function values carrying `uses`** | Dynamic callback tables might want runtime functions with capability annotations. | Requires runtime function representation/indirection and a new dispatch model; breaks zero-runtime default; current explicit handles/closed enums cover static cases. | **Defer / likely non-goal** unless a concrete non-static use case appears with an opt-in design. |
| **Capability requirement inference / implicit resolution** | Less annotation in large programs. | Hides authority; conflicts with explicit/auditable contract; diagnostics/suggestions can help without inference. | **Reject**; improve diagnostics/tooling instead. |
| **Effect/row polymorphism beyond `uses F` and bounds** | More generic higher-order signatures. | Frozen; explicit `uses F`, bundles, contextual bounds cover current cases; large semantic surface. | **Keep frozen** until a repeated inexpressible case is documented. |
| **Runtime effect handlers / DI layers / runtime refinement traps** | Familiar from algebraic-effect languages. | Break erasure/zero-cost invariant; explicitly non-goals. | **Non-goal**. |
| **Memory budget as `uses`/effect-row language feature** | Could make resource contracts part of signatures. | Conflates authority with resource bounds; impossible as general static promise; runtime enforcement would need opt-in mode. | **Do not add to `uses`**; keep memory analysis as tooling/opt-in mode per the assessment. |

## 4. Explicitly not candidates (keep out)

- Heap/GC/allocator, ownership/borrow/region system, arena replacing data
  stacks.
- Macros/comptime, type-level computation, trait/derive/typeclass systems,
  runtime reflection/DI containers.
- General capability-set algebra, runtime capability audit/security sandbox,
  dynamic capability minting/revocation.
- SMT-backed refinement checking or runtime `.check` traps.
- Guaranteeing every program is statically bounded or recoverable OOM in the
  default memory model.

## 5. Suggested sequence

1. **Memory report/profiling and budget gate** (M-MEM-1 and M-MEM-2 v1 are
   implemented; M-MEM-3 bounded execution mode only after separate design
   review).
2. **`packages/syscaps`** (authority boundary library) and **`packages/bounded`**
   (capacity-explicit containers), each with samples/tests and docs.
3. **Validation boundary helpers** + **capaudit/tooling polish**.
4. Re-evaluate language features only with evidence from real programs
   (starting with nested/struct patterns as sugar, if needed).

This keeps Goosy's language surface small while expanding what users can
actually build and verify under the current memory model.
