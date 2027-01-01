# Goosy compiler IR and DSL hosting design

**Author:** Simon Zheng

**Status:** Design / staged proposal (no language syntax added)

**Revision note (2026-01-01):** The architectural selection in
[`goosy-compiler-tech-selection.md`](goosy-compiler-tech-selection.md)
settles the terminology overlap between this note and the Grace MIR
comparison: Stage 1 frontend IR/NIF-like representation is **Goosy HIR**
(Typed HIR); Stage 2 Common IR is **Goosy Core IR**, the single
MIR-equivalent execution hub; Stage 3 is only a backend/lowering boundary
(no separate Grace-style MIR is added). **Semantic Facts** are a sidecar
derived from HIR/Core IR, not a second IR; capability contracts are resolved
before Core IR and carried as facts, not as runtime structures. The
cross-layer review gate is
[`goosy-compiler-semantic-contract.md`](goosy-compiler-semantic-contract.md)
(P0.1), and the current AST/FnSpec/claims/codegen mapping audit is in
[`goosy-compiler-tech-selection.md`](goosy-compiler-tech-selection.md).

This note records the compiler-architecture and DSL-hosting ideas prompted by
Nim 3.0's NIF/NIR direction, and classifies where each piece belongs in Goosy.
It preserves Goose's existing AST, data-stack model, whole-program C backend,
capability/refinement front-end, and zero-runtime-cost guarantees.

## 1. Inspiration and terminology

Nim 3.0 separates two concerns that are easy to conflate:

- **NIF-like frontend representation**: a structured, serializable form of
  the program's syntax and metadata (source positions, names, scopes,
  expansion provenance) used by tooling, analysis and transformations.
- **Common IR**: a lower, typed computation representation intended for
  shared optimization and multiple backends (C/C++, LLVM, interpreters, etc.).

Goose already provides pieces of both informally:

- `src/ast.h` + parser/typechecker AST with source lines and declaration
  metadata;
- `--dump` / `--roundtrip` and the parser/format/LSP/tree-sitter tooling;
- typed `FnSpec`/specialization structures and the whole-program C backend;
- capability/refinement metadata in the front end and claims JSON reports.

The proposal is to make these boundaries explicit over time, not to replace
Goose's model with a universal IR.

## 2. Classification: where each part belongs

| Concern | Level | Decision |
|---|---|---|
| New language syntax for IR/macros | Language | **Not added**: IR is compiler infrastructure, not a feature users write. |
| NIF-like serializable frontend representation | Compiler-internal (language compiler) | Staged proposal; keep source AST authoritative until stable. |
| Common typed IR (types, control flow, memory class, capability requirement/resolution) | Compiler-internal | Staged proposal after frontend IR; must preserve zero-runtime/ABI guarantees. |
| Backend lowering (C first, optional LLVM/Wasm) | Compiler-internal | Keep C backend as baseline; new backends must match observable behavior. |
| Logic/Datalog-style primitives | Package-level | Implemented as `packages/logic/` in ordinary Goose (no heap). |
| Probability-modeling primitives | Package-level | Implemented as `packages/prob/` in ordinary Goose (fixed scalars/arrays). |
| DSL-specific IR/engines that retain domain semantics | Package/tool-level | A DSL may keep its own representation and engine; only selected kernels need lower to Common IR. |
| Capability/refinement/provenance metadata | Compiler-internal + `tools/capaudit.py` | Kept as report/tool data; not a runtime representation. |

**Not every DSL must lower to Common IR.** A logic engine may keep relations
and search inside its package; a probability model may keep distributions and
inference in its package. Shared infrastructure (types, fixed arrays,
compile-time constants, capability checks, diagnostics, C linking) is reused
without forcing all DSLs into one semantics.

## 3. Proposed staged implementation

### Stage 0 — Existing baseline (already available)

- AST + parser + typechecker + dump/roundtrip + format + LSP + tree-sitter;
- whole-program C backend and ABI rules;
- capability/refinement front-end, `--claims[-json]` audit, `capaudit.py`;
- package mechanism with `capkit`, `logic`, `prob`, `gui`.

### Stage 1 — Goosy HIR / NIF-like frontend IR (proposed, compiler-internal)

**Goal:** serialize the checked front-end representation with stable IDs and
source mapping for tools, analysis and future transformations.

Steps:

1. Define an explicit schema for declarations, expressions, types, generic
   bindings, capability declarations/requirements/provisions, refinement
   aliases and source spans. Keep current AST as the semantic source of truth.
2. Add stable symbol IDs (declaration/requirement/provision/context) rather
   than re-resolving by spelling in downstream tools.
3. Provide a deterministic serializer/deserializer (JSON first) with a schema
   version; reuse/align with `--dump` roundtrip invariants.
4. Preserve source positions, expansion provenance, original type names,
   generic parameters, provide lexical scopes and capability metadata before
   erasure.
5. Add roundtrip and differential tests (`AST -> IR -> dump/AST` equivalence;
   generated C unchanged).

**Acceptance:** tools can read frontend IR without re-parsing; all existing
dumps/claims/C outputs remain byte-identical for unaffected programs; no new
syntax.

### Stage 2 — Goosy Core IR (Common IR / MIR-equivalent hub; proposed, compiler-internal)

**Goal:** express normalized computation for shared analysis/optimization:
types and layouts, values, calls, control flow, data-stack/root lifetime
classes, capability requirements/provision resolution, and loop structures.

Steps:

1. Define typed nodes and invariants for values, stores/shrinks, calls,
   control flow, memory classes and capability contracts.
2. Implement Elaboration before Erasure: capability targets (`Cap::op` ->
   implementation) are resolved explicitly at the HIR/Semantic boundary before
   Core IR; never drop resolution information early.
3. Lower existing typechecked/optimized AST to Core IR while keeping the C
   backend as reference; verify semantic equivalence and ABI output.
4. Make capability/refinement facts an explicit **Semantic Facts** sidecar
   keyed by stable IDs (not runtime fields and not optimizer-carried
   capability semantics); Core IR carries direct resolved calls, while
   claims/audit/cache/explain tools consume the same facts.
5. Add differential tests comparing outputs, aborts, claims, and generated C
   for baseline programs and capability/refinement fixtures.

**Acceptance:** C backend can run from Common IR with identical observable
behavior; no runtime structures introduced; captures/memory rules unchanged.

### Stage 3 — Lowering / backend boundary (optional; no general LIR yet)

Steps:

1. Define the lowering/backend contract after Core IR (C lowering first;
   LLVM/Wasm as optional future backends only when justified; no general
   machine LIR or native backend is committed).
2. Keep C ABI/data-stack representation contract explicit; variant/enum
   layout and ownership rules remain compiler-owned.
3. Test each backend against semantic fixtures, erasure equivalence and
   diagnostic stability.

**Acceptance:** optional backend matches C baseline on supported subset; no
forced change to core language semantics.

### Stage 4 — DSL IR interface and package engines (incremental)

Steps:

1. Document a package-level DSL contract: a package owns its domain data
   model/engine; optional hooks may consume/produce Common IR for kernels.
2. Keep `packages/logic/` (binary relations + fixed-point closure) and
   `packages/prob/` (likelihood/posterior/weighted moments) as working
   examples of package-hosted DSL semantics.
3. Only later evaluate dedicated Logic IR / Probability IR frontends if a
   real need for cross-package optimization or shared engines appears.

**Acceptance:** package engines stay ordinary Goose libraries with no heap or
runtime interpreter requirement; no language syntax added merely to host a
DSL.

## 4. Research references and constraints

- Nim 3.0 NIF/NIR discussion (NIF for structured frontend representation;
  NIR for optimization/backends) — informs the two-layer separation.
- Maranget's pattern-matching decision-tree work — relevant if Goose later
  adds nested/struct patterns; not needed for IR baseline.
- Goose invariants: no heap/GC, data-stack lifetime discipline, whole-program
  C compilation, capability/refinement requirements erased at codegen, and
  the feature admission rule (`Minimal Semantic Surface, Maximum
  Composability`).

## 5. What is intentionally not promised here

- No macro system, type-level computation, incremental compilation guarantee,
  or runtime capability/effect dictionary. Incremental compilation and
  contract/interface hashes are designed and staged in
  [`goosy-compiler-tech-selection.md`](goosy-compiler-tech-selection.md).
- No rewrite of the current compiler into NIF/Common IR today; stages are
  independent architecture work with differential acceptance tests.
- DSL engines need not share a single semantics or lower everything to
  Common IR.
