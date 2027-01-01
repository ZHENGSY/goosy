# Goosy Compiler Semantic Contract

**Status:** P0.1 adopted contract (2026-01-01)

**Purpose:** Cross-layer semantic contract shared by Frontend, Goosy HIR,
Goosy Core IR, Semantic Facts, optimization passes, backend/lowering, and
compiler caches. It is a review gate, not a new language layer and not a new
Goosy language feature.

**Parent design record:**
[`goosy-compiler-tech-selection.md`](goosy-compiler-tech-selection.md)

## 1. Contract rows

Every pass, new language feature, diagnostic change, and cache-format change
must state which rows it relies on and preserves.

| Contract | Must guarantee | Review evidence / owner |
|---|---|---|
| **Name Resolution** | Names are resolved only in the designated resolution/semantic stage; downstream IR does not re-resolve names. | Resolve/typecheck owner; Core IR invariant "all names resolved"; AST/HIR mapping tests. |
| **Capability Resolution** | Capability requirements, bundle expansion, and provider targets are resolved statically at the HIR/semantic boundary; no runtime capability search/dispatch. | `resolve.h`/`typecheck_calls.h` owner; `--claims`, `cap_props`, erasure tests. |
| **Provide Scope** | A caller's `provide` scope must not retroactively rewrite an independently declared function body; local/header provide affects only its owning body resolution. | Lexical boundary tests; fact provenance; hash ownership rules. |
| **Refinement** | Declaration, assumption, runtime validation, and compiler proof are not conflated; only proven/validly-validated facts within scope may eliminate checks. | Semantic Facts `epistemic_status`/`validation`/`scope`; refinement trust-boundary tests. |
| **Erasure** | Goosy Core IR contains no runtime capability object, dictionary, handler frame, or dynamic capability dispatch; calls are statically resolved direct calls. | Core IR invariant; C output/JIT parity; claims/Core IR differential check. |
| **Semantic Facts** | Facts are traceable to origin/scope/derivation/status; facts are a sidecar and never become a second executable semantics or re-enter Core IR as runtime data. | Fact schema validation; claims/capaudit consume same facts; no duplicate AST re-parse. |
| **Lowering** | HIR -> Core IR -> C/backend lowering preserves observational semantics; capability metadata erasure does not lose audit facts. | Lowering preservation tests: observable behavior, diagnostics, facts, ABI. |
| **Optimization** | Every optimization pass preserves observational semantics (`P ≡ P'`), including failures/termination/IO/external interactions/state/capability resolution/scope/binding, not only computed return values. | Pass contract + per-pass metamorphic/differential tests; Analysis Fact Database provenance. |
| **Cache** | Incremental compilation is equivalent to clean compilation: `CompileIncremental(P) ≡ CompileFull(P)` over diagnostics, Semantic Facts, Core IR, observable behavior and generated C/ABI; conservative invalidation on doubt. | Hash model, Semantic Dependency Graph, cache soundness tests; compiler/pass/schema versions in keys. |
| **ABI** | External calls, exported functions, data layout, and backend boundaries obey explicit target ABI constraints. | ABI stability tests; lowering/backend contract; C baseline comparison. |
| **Generic Instantiation** | Generic representation/instantiation state is explicit at HIR/Core IR boundary; no implicit semantic derivation in Core IR/optimizer/backend. | HIR/Core IR schema; specialization identity in facts/cache keys; generic preservation tests. |

## 2. Observation semantics for Semantic Preservation

For program/IR transformation `P -> P'`, `P ≡ P'` means equivalence under the
selected observation semantics, covering at least:

1. return values and observable state changes;
2. failure/abort/exception and termination behavior;
3. IO and other external interactions;
4. capability resolution results (requirements, provider routing, audit facts);
5. lexical scope and binding behavior;
6. concurrency/scheduling semantics where applicable.

A transformation that only preserves computed return values is not
automatically admissible (e.g. merging calls with observable IO effects is
not legal solely because return values match).

## 3. Core IR validity invariants

Core IR is valid only when:

1. all name references are resolved;
2. all capability calls are statically resolved;
3. no unexpanded capability bundle remains;
4. no undetermined provider binding remains;
5. generic instantiation has an explicit state/representation policy;
6. all control-flow edges are valid;
7. all value/definition types and relationships are consistent;
8. every retained semantic fact has a traceable origin/stable ID.


## 4. Adapter extraction and migration gates

- **Adapter Extraction Rule:** adapters/HIR extraction read semantic results
  already determined by the existing compiler; they must not re-run name
  resolution, capability resolution, typechecking, realization/refinement
  evaluation, or generic semantic derivation. HIR is a product of semantic
  analysis; Core IR is the execution representation after semantics are fixed.
- **Generic policy:** HIR must represent Generic Definition -> Generic
  Application -> Instantiation State -> Concrete Specialization without forcing
  all generics to be monomorphized on entry; Core IR declares allowed generic
  representation and the owning instantiation stage.
- **Semantic Facts flow:** Compiler semantic decisions -> Semantic Facts ->
  claims / capaudit / explain / hashes / diagnostics / cache. Tools are
  consumers, not independent semantic interpreters.
- **P0.2 transition gate:** the same program's existing compiler results and
  HIR adapter must agree on types/names, generic instantiation state,
  declared/effective uses, provide scope/bindings, bundle expansion,
  refinement declaration/validation state, function-value capability
  propagation, and FFI ABI metadata. Identical generated C is not required at
  this gate.
- **Core IR migration gate:** M1 AST -> HIR -> Core IR with existing backend;
  M2 Optimizer consumes Core IR; M3 CodeGen consumes Core IR and AST no longer
  carries execution representation. Core IR is not the execution hub before M3.
- **Fingerprint/cache separation:** Semantic Fingerprint identifies normalized
  semantic content; Cache Key adds compiler/schema/pass/target/environment
  factors. Canonical serialization order and version rules are part of the
  contract.

## 5. Review and versioning rules

- **P0.1 gate:** no HIR/Core IR implementation starts before this contract is
  accepted by the maintainers.
- Every compiler pass has explicit input/output and must list preserved
  contract rows; analysis and transformation passes remain separate.
- Every cache schema/hash-normalizer change increments its version and adds a
  cache-soundness test mutation.
- Every new language feature answers the feature admission rule (including
  Semantic Preservation) and identifies affected contract rows.
- Current AST remains authoritative until HIR/Semantic Facts are validated;
  migration adds adapters and differential tests before replacing any
  existing path.
- **P0.2 slice status:** the minimal HIR adapter + Semantic Facts slice
  (`--hir-json`, `src/goosy_hir.h`) reads existing compiler decisions and is
  checked against `--claims-json` by `tools/hir_check.py`; full P0.2 body HIR
  and fact completeness remain staged. Optimizer/CodeGen are untouched, so
  Core IR is not yet the execution hub.
