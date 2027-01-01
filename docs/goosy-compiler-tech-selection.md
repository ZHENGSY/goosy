# Goosy compiler architecture and technical selection

**Status:** Adopted design decision record (2026-01-01)

**Scope:** Compiler-internal architecture, IR, analysis, caching, verification,
and explainability. This document adds no new Goosy language syntax and does
not change the capability/refinement semantic model.

**Related documents:**
- [`goosy-capability-system-spec.md`](goosy-capability-system-spec.md) —
  capability semantics and feature admission rule.
- [`goosy-ir-dsl-design.md`](goosy-ir-dsl-design.md) — staged IR and DSL
  hosting proposal.
- [`goosy-roadmap.md`](goosy-roadmap.md) — roadmap and validation status.
- [`goosy-m5-design.md`](goosy-m5-design.md) — contextual bounds and
  capability contract refinement.
- [`goosy-compiler-semantic-contract.md`](goosy-compiler-semantic-contract.md)
  — P0.1 cross-layer semantic contract and review gate.

## 1. Final decisions at a glance

1. **Keep the four semantic dimensions separate** — Capability (authority),
   Effect (runtime behavior), Constraint (value contracts), and Provenance
   (derivation) are distinct. Capability is not an effect; authority is not
   behavior.
2. **Preserve lexical provision semantics** — independently resolved function
   bodies are not retroactively rewritten by a caller's `provide` scope. This is
   a language invariant, not an implementation detail.
3. **Extend the feature admission rule with Semantic Preservation** — a new
   mechanism must keep existing programs' semantics and must not reinterpret
   existing constructs in place.
4. **Adopt Grace's compiler-engineering ideas selectively, not its feature
   scale.** In particular: layered IR, Semantic Facts as a sidecar, contract /
   interface / body hashes, query-graph incremental cache design, pass
   contracts, differential verification, and explainability.
5. **Resolve the MIR / existing IR overlap by merging, not stacking layers:**
   - Grace-style **MIR** is realized as **Goosy Core IR** (the existing
     Common IR), the single executable optimization hub.
   - Existing **frontend IR / NIF-like representation** is **Goosy HIR**
     (Typed HIR): typed, resolved, serializable semantically, with stable IDs
     and source mapping.
   - Grace's lower MIR/LIR is not a separate committed layer; Goosy keeps an
     explicit **lowering/backend boundary** (C lowering first; future
     LLVM/Wasm only through that boundary). No general machine LIR or native
     backend is committed.
   - **Semantic Facts** are an independent sidecar keyed by stable IDs, not a
     second IR and not runtime capability data. Capability resolution is
     completed before Core IR; Core IR contains direct resolved calls and the
     optimizer does not carry capability semantics.
6. **Priority order (review-adjusted baseline):**
   - **P0.1:** Goosy Compiler Semantic Contract (cross-layer review gate).
   - **P0.2:** Goosy HIR / Typed HIR + Semantic Facts.
   - **P0.3:** Goosy Core IR + lowering contract (single execution hub).
   - **P1.1:** Contract/capability/body hash model.
   - **P1.2:** Property/metamorphic/differential tests.
   - **P1.3:** Semantic Dependency Graph data model and tests (not full
     incremental build yet).
   - **P2.1:** Analysis Fact Database; **P2.2** basic static analyses;
     **P2.3** incremental cache implementation after performance evidence.
   - **P3:** optional backend expansion; self-built native backend deferred.
7. **Rejected or deferred language-feature imports from Grace:** general
   algebraic effect handlers, implicit global capability search, general
   trait/typeclass systems, complex lifetime parameter systems, Copy/Affine/
   Must markers as new language syntax, comptime/macros, and a self-built
   native machine-code backend.
8. **Never duplicate semantics for tools.** `--claims`, `--claims-json`,
   `capaudit.py`, future hashes, diagnostics, and explain commands must derive
   from the same semantic facts, not re-parse the AST independently.

## 2. Semantic invariants and protection rules

### 2.1 Four dimensions

| Dimension | Question | Goosy mechanism |
|---|---|---|
| Capability | What authority may this call use? | `cap` / `uses` / `provide` |
| Effect | What runtime behavior may occur? | Runtime effect claims / `--claims` |
| Constraint | What value conditions must hold? | `requires` / `ensures` / refinements |
| Provenance | Where did this fact/authority come from? | Derived compiler/tool metadata |

`uses Io` is an authority contract, not a computational effect
row. A function may declare `Fs` without calling it, and a C FFI call may
produce runtime IO behavior outside the declared capability name. Therefore:

```text
Authority(f) ≠ Behavior(f)
```

### 2.2 Lexical provision invariant

`provide` is a compile-time environment transformation
`Context + Binding → Context'`. A callee's body resolves capability calls in
its own declaration/lexical environment; entering a caller's `provide` block
does not retroactively rewrite an independently declared function. Any future
compiler pass, incremental cache, or IR transformation must preserve this.

### 2.3 Semantic Preservation clause

Added to the feature admission rule: a candidate mechanism must not alter the
meaning of existing constructs or existing programs. Write `P ≡ P'` for
observational equivalence under a specified observation semantics. At minimum,
observations cover:

- return values and observable state changes;
- failure, abort/exception, and termination behavior;
- IO and other external interactions;
- capability resolution results;
- lexical scope and binding behavior;
- concurrency/scheduling semantics where applicable.

Syntax sugar or a compile-time expansion that preserves `P ≡ P'` is
admissible; changing `provide` scope semantics, capability checking rules, or
existing construct meaning needs a much higher justification and explicit
migration plan. An optimization that preserves only computed values is not
automatically legal: it must preserve observable behavior (for example, two
calls with potentially different IO effects may not be merged solely because
their return values match).

## 3. Grace MIR and existing Goosy IR/IL overlap: selection and reasons

### 3.1 Layer mapping and responsibilities

| Layer | Core responsibility | What it must retain |
|---|---|---|
| Frontend AST / source representation | Syntax and source expression | Original source syntax, comments/spans, unresolved names and parse-time structure |
| Goosy HIR (Typed HIR / serializable frontend IR) | Semantics already determined by language analysis | Types, resolved names, generic instantiations/bindings, capability contracts and provisions, refinements, source spans and fact IDs |
| Goosy Core IR (Common IR / MIR-equivalent hub) | Canonical executable semantics | Resolved direct calls, control flow, data flow, memory/data-stack/coroutine/thread/defer/FFI operations, necessary layout and execution info |
| Lowering / backend boundary | Translate Core IR to target code | Target ABI and platform constraints; C baseline first, optional future backends through the same boundary |
| Semantic Facts sidecar | Traceable semantic record, not an IR | Source/semantic/derived facts with stable IDs, origin, scope, derivation, epistemic/validation status; shared by claims, audit, hashes, diagnostics, cache, explain |

HIR is a product of semantic analysis; Core IR is the execution representation
after semantics are fixed. HIR must not be merely a typed AST, and Core IR must
not redo name resolution, capability search, or generic semantic derivation —
otherwise there are two competing semantic authorities.

### 3.2 Core IR invariants and generic policy

Core IR is valid only if:

1. all name references are resolved;
2. all capability calls have been statically resolved;
3. no unexpanded capability bundles remain;
4. no undetermined provider binding remains;
5. generic instantiation has an explicit state/representation policy;
6. all control-flow edges are valid;
7. every value has consistent type and definition relationships;
8. every retained semantic fact has a traceable origin/stable ID.

Generic functions need not all be monomorphized at HIR time, but Core IR must
declare what generic representation is allowed and which stage owns
instantiation; otherwise cache keys, optimization, and ABI handling have
ambiguous boundaries. (Today's Goosy baseline specializes bodies into
`FnSpec` per instantiation; the HIR/Core IR boundary must make that explicit
rather than implicit in mutable AST clones.)

### 3.3 Grace concept mapping

| Grace concept | Goosy selection | Reason / responsibility |
|---|---|---|
| Frontend AST + Typed HIR | **Goosy HIR** (= frontend IR / NIF-like schema) | Typed, name-resolved, generic-instantiated semantic representation; source maps, capability contracts, refinements, stable IDs; serializable for tools/cache. Keeps current AST as transitional source of truth. |
| MIR / Common IR | **Goosy Core IR** (= Common IR / MIR-equivalent hub) | One executable/optimization IR: values, control flow, calls, explicit data-stack/memory/ownership/coroutine/thread/defer/FFI semantics. Capability resolution already done; direct calls only. |
| Lowered MIR / LIR | **Lowering/backend boundary** | A contract for C lowering now; optional future LIR/WASM/LLVM only when needed. No general machine IR or own register allocator/ELF/Mach-O/PE work now. |
| Semantic Facts / metadata | **Semantic Facts sidecar** | Source, semantic, and derived facts with stable IDs and origin/status; used by claims, audit, hashes, diagnostics, cache, explain. Deliberately not part of the executable IR. |

### 3.4 Why not add Grace's MIR as another layer

The existing IR/DSL note already defines a NIF-like frontend representation,
a Common IR, and a backend boundary. Adding a separate Grace-style MIR would
duplicate the same responsibilities and create two competing hubs for
invariants, lowering, optimization tests, and caching. The selected design
therefore has one executable hub:

```text
Lexer / Parser / AST + Module Loader + Source Map
        ↓
Semantic Layer: Name Resolution, Typecheck, Generic Instantiation,
                Capability Resolution (bundle expansion, provide),
                Refinement, Control Flow
        ↓
Goosy HIR (Typed HIR / serializable frontend IR)
        ├── Semantic Facts (sidecar: source / semantic / derived)
        ↓
Goosy Core IR (Common IR / MIR-equivalent; capability-erased direct calls;
                explicit memory/data-stack/coroutine/thread/defer/FFI)
        ↓
Lowering / Backend Boundary (C lowering contract; optional future LIR)
        ↓
C Backend (baseline) / optional future LLVM or WASM
        ↓
Runtime / Platform (memory, coroutine, thread, FFI, OS)
```

The current compiler is transitional: typed AST + `Optimizer` + direct C
codegen, with claims/audit derived from AST metadata. The target stack is
extracted incrementally from this baseline, preserving byte-identical C output
for unaffected programs at each acceptance gate.

### 3.5 Elaboration-before-erasure rule

Capability requirements/provisions/redirects must be fully resolved at the
semantic/HIR boundary. Goosy Core IR must not contain runtime capability
objects, dictionaries, or dynamic dispatch constructs. Core IR contains the
resolved direct call target (e.g. `MemFs::write`, `VirtualClock::now`), while
the original requirement, expanded bundle set, provider binding, and
resolution provenance remain in Semantic Facts for diagnostics, `--claims`,
audit, hashes, cache, and `explain`.

### 3.6 Adapter-extraction strategy (selected implementation path)

Goosy already has a working compiler pipeline (Source -> AST/Node/SFunction ->
FnSpec specialization -> Optimizer/BCE -> CodeGen -> C). The target HIR/Core IR
architecture is therefore reached by **adapter extraction, not rewriting**.

**Adapter Extraction Rule:** an adapter must read the semantic results the
existing compiler already determined, not reimplement them. In particular,
capability resolution stays in `resolve.h`/`typecheck_calls.h`; the HIR adapter
extracts resolved capabilities/provisions/types/refinements from the existing
AST/typechecker. This avoids a second semantic authority producing a different
verdict from the compiler or semantically inconsistent facts/C output.

Staged extraction workflow:

1. Read existing compiler semantic results (post-typecheck AST, capabilities,
   provisions, FnSpecs, claims metadata).
2. Convert those results into structured HIR nodes.
3. Validate HIR invariants/structure and fact cross-references.
4. Keep the existing Optimizer and CodeGen unchanged initially.
5. Gradually switch optimization and codegen inputs to Core IR.

### 3.7 Semantic authority map and generic HIR policy

| Information | Authority / source | HIR treatment |
|---|---|---|
| Syntax, original spellings, comments, parse-time structure | Parser / Frontend AST | Preserved as source facts/source spans; unresolved names remain outside HIR |
| Resolved declarations, names, scopes, aliases | Resolver (`resolve.h`) | Read resolved results; HIR never re-resolves |
| Types, layouts, generic bounds, checks | Typechecker (`typecheck*.h`) | Typed HIR values are extracted from annotated nodes/`FnSpec` |
| Generic applications and concrete specializations | `FnSpec` specialization + generic bindings/fn-values | Generic definition -> application -> instantiation state -> concrete specialization; `FnSpec` is not blindly the whole HIR and HIR need not force every generic to be monomorphized on entry |
| Capability contracts/provisions/bundle expansion | `resolve.h`/`typecheck_calls.h` + `SFunction::caps`/`provides`/`uses_written`/audit entries | Semantic requirements/provisions/resolutions become facts; Core IR only direct calls |
| Refinement declaration/evaluation | `resolve.h`/`goosy.h` (`SAlias::where`, `refinebase`, `TypeExpr::refine`) | Alias/base/predicate/validation-state facts; runtime values still respect trust boundary |
| Derived analysis (call paths, bounds, cache deps) | Later analysis/fact database | Derived facts; never redefines core language semantics |

Generic HIR representation policy: represent the chain

```text
Generic Definition -> Generic Application -> Instantiation State -> Concrete Specialization
```

without requiring full monomorphization at HIR entry. Today's `FnSpec`
specialization metadata (`argtypes`, `bindings`, `fnvals`, results) is the
existing observation of concrete instantiations; Core IR must state which
generic forms remain allowed and which stage owns instantiation.

### 3.8 Semantic Facts generation flow (single source)

Semantic Facts must originate from compiler semantic decisions, not from
independent tool logic:

```text
Compiler Semantic Decisions
           │
           ▼
     Semantic Facts
       /    |    \
   claims  capaudit  explain / hashes / diagnostics / cache
```

Not `Compiler -> claims.h`, `Compiler -> capaudit.py`, `Compiler -> explain`
as independent semantic interpreters. Source generation timing, stable IDs and
consumer contract are P0.2 acceptance items; tools consume the same facts.

### 3.9 Core IR migration milestones (avoid export-only Core IR)

Generating Core IR as an extra export while Optimizer still mutates AST and
CodeGen still reads AST does not make Core IR the execution hub. Required
milestones:

| Milestone | State | Acceptance |
|---|---|---|
| **M1** | AST -> HIR -> Core IR; existing Optimizer/CodeGen keep working | Core IR extraction + differential tests; no backend switch yet |
| **M2** | Optimizer consumes Core IR instead of mutating AST | optimization passes have explicit Core IR contracts; C output preserved |
| **M3** | CodeGen consumes Core IR; AST no longer execution representation | AST ends at HIR/Semantic layer; Core IR is the unique execution/optimization hub |

Only at M3 is the Core IR architecture claim satisfied.

## 4. Decision table for all material recommendations

| Topic | Decision | Reason / phase |
|---|---|---|
| Four semantic dimensions | **Adopt as invariant** | Protect authority/effect/constraint/provenance separation; core identity of Goosy capability design. |
| Authority ≠ Behavior | **Adopt as invariant** | Capability is compile-time authority; runtime behavior is reported separately by channels/claims. |
| Lexical provision non-retroactive | **Adopt as semantic invariant** | Preserves local, predictable resolution; add tests and IR/fact checks. |
| Semantic Preservation admission clause | **Adopt** | Prevents feature growth from changing existing program meanings; add to admission rule docs. |
| Layered IR + Lowering | **Adopt selectively (P0)** | Merge MIR into Goosy Core IR; HIR and Core IR boundaries only; no six-layer big-bang rewrite. |
| Semantic Facts / Typed HIR | **Adopt (P0)** | Unifies claims/audit/hash/diagnostic/cache source; sidecar separated from IR. |
| Static validation connected to optimization | **Adopt architecture principle; staged** | Facts database with trust levels; only proven/validated facts may eliminate checks. DBM/Octagon deferred. |
| Content hashes + incremental dependency | **Adopt design (P1); implement later** | Grace signature firewall is valuable, but strengthen completeness and use a query dependency graph, not timestamps. |
| Compile-time metadata vs runtime separation | **Adopt (already an invariant)** | Zero-runtime capability/refinement erasure; no dictionary/dispatch. |
| Deterministic diagnostics + composition tests | **Adopt (P1)** | Extend existing `cap_props.py` into formal property/metamorphic/differential harness. |
| Provenance graph | **Adopt as derived model** | Compiler/tool analysis from semantic facts; not new language semantics. Existing `capaudit.py` is the seed. |
| Copy / Affine / Must types | **Defer / reject now** | Different memory model; separate memory reclamation from resource protocol completion. No new syntax without admission evidence. |
| DBM / Octagon abstract interpretation | **Defer** | Start with simple interval/constant/definite-assignment/bounds facts; add domains only on real need. |
| Fine-grained borrow analysis | **Defer** | Existing linear/data-stack rules stay; no new borrow checker project now. |
| Comptime / compile-time code generation | **Reject as language feature** | Macros/type-level computation violate feature admission; package/tooling/IR transformation suffices. |
| General algebraic effect handlers | **Reject** | Not needed for Goosy's authority model; would add runtime/handler semantics. |
| Implicit global capability search | **Reject** | Capability is explicit; `uses` explicit over-approximation and lexical `provide` only. |
| General Trait / Typeclass system | **Reject** | Capability Interface + bundles + contextual bounds already cover intended composition. |
| Complex lifetime parameter system | **Reject** | Goose data-stack/scope model already owns lifetime discipline. |
| Self-built native backend (x86/ARM/ELF/Mach-O/PE/WASM) | **Defer / P3** | C baseline provides optimization/ABI/register allocation; stabilize IR first; no machine backend project now. |
| Bootstrap Stage0→1→2 | **Adopt differential verification, not self-hosting goal** | Compare host/candidate on tests (accept/reject, diagnostics, C, outputs, claims, ABI); no byte-identical requirement; add bootstrap trust boundary. |
| `goosy explain ...` CLI family | **Adopt principle; phase after Facts** | Existing `--claims` / `capaudit` already explain capability/resolution; new subcommands only when stable fact IDs exist; optimization/cache explain later. |
| Avoid monolithic lower/opt modules | **Adopt pass contract policy** | Independent passes, explicit inputs/outputs/preconditions, analysis separated from transformation, pass-level tests. |
| Contract/interface hash cache | **Adopt design (P1)** | Three hashes: contract, capability interface, body/implementation; cache soundness tests. |

## 5. Hash and incremental cache design decision

### 5.0 Semantic Fingerprint Model versus Cache Key

Do not immediately turn every hash into independent cache-system machinery.
First define a unified **Semantic Fingerprint Model**: canonical identifiers of
normalized semantic content:

```text
Semantic Fingerprint
├── Source Fingerprint
├── Contract Fingerprint
│   ├── Signature
│   ├── Effective Capabilities
│   ├── Refinements
│   └── ABI
├── Capability Fingerprint
├── Body Fingerprint
└── Dependency Fingerprint
```

A **Cache Key** is a Fingerprint plus environment factors: compiler semantic
version, HIR/Core IR schema versions, pass implementation/version, target
platform/ABI, optimization/check configuration, package dependency versions,
toolchain version. Keep the two concepts separate so "program semantics
changed", "compiler implementation changed" and "target changed" remain
distinguishable in invalidation reasons. Canonical serialization order,
normalization rules and schema/version rules must be specified; a correct
formula with unstable serialization is not stable. The P0.2 `--hir-json` slice
does not imply fingerprint/cache implementation yet.

### 5.1 Hash dependency structure

Hash dependencies are explicit, not one flat digest:

```text
Function Contract H_contract(f)
  ├── H_signature(f)   // params, results, type params/bounds, ABI shape
  ├── H_cap-set(f)     // H(Normalize(Expand(usesEffective(f))))
  ├── H_refinement(f)  // parameter/result refinement contracts
  └── H_ABI(f)         // external ABI/calling/layout contract

Capability Contract H_cap(C)
  ├── operation signatures
  ├── operation refinements
  └── normalized bundle/interface form (normalizer schema version)

Function Body H_body(f)
  ├── checked body/implementation
  ├── resolved provider bindings/local provide blocks
  └── body-local dependencies (captures, globals, generic bindings)
```

Therefore:

```text
H_contract(f) = H(H_signature(f), H_cap-set(f), H_refinement(f), H_ABI(f))
H_cap(C)      = H(Normalize(CapabilityInterface(C)))   // versioned normalizer
H_body(f)     = H(checked body + local provide resolutions + body-local deps)
```

### 5.2 `usesDeclared` versus `usesEffective`

`usesDeclared` is the source-level interface expression; `usesEffective` is the
normalized capability set after bundle expansion. They are not equivalent:

```goose
fn save() uses Storage { ... }        // Storage = { Fs, Database }
fn save() uses Fs, Database { ... }  // same effective capabilities
```

Selection:

- Both facts are retained (`usesDeclared` / source spelling and
  `usesEffective` / expanded normalized requirement).
- Audit and diagnostics may use both; compatibility checks use
  `usesEffective`.
- `H_contract(f)` uses the normalized effective set for semantic
  compatibility so equivalent bundle spellings do not churn semantic caches.
- A separate optional source-level interface fingerprint
  (`H_declared(f)`/`usesDeclared`) is retained in Semantic Facts/reports for
  public API textual expression, review and audit. Version policy: a change
  to normalization rules/schema changes the normalizer/schema version and
  invalidates caches; source fingerprint does not enter `H_contract`.

### 5.3 `provide` hash ownership

| Content | Hash ownership |
|---|---|
| Call-site `provide` outside a function body | Call site's containing implementation/module implementation hash |
| Function-header `provide` bindings | Own function's `H_body(f)` (implementation-local resolution; not public contract) |
| Function-local `provide { ... } { ... }` block | Enclosing function's `H_body(f)` |
| Function `uses` requirement | `H_contract(f)` via `H_cap-set(f)` |
| Capability interface/operation/refinement change | `H_cap(C)` |
| Provider namespace implementation change | Provider function/implementation's `H_body` |

Reason: independently declared function bodies are not retroactively rewritten
by a caller's `provide`; therefore caller-site provisions cannot enter callee
contract hashes. Conversely local/header provide bindings alter body
resolution and belong to the body hash. Consequently the incremental graph is
a **semantic dependency graph**, not merely a call graph; provider binding
dependencies, generic instantiation dependencies, layout/ABI dependencies,
imports and package source keys are edges too.

### 5.4 Cache keys and soundness

Cache keys always include:

- compiler semantic version;
- HIR schema version;
- Core IR schema version;
- pass implementation/version (passes whose semantics changed invalidate
  even when input/output schemas did not);
- target platform/ABI;
- optimization/check configuration;
- package dependency versions/source cache keys;
- generic instantiation arguments/constant values;
- layout-affecting attributes and external declarations;
- toolchain version.

Cache correctness takes priority over performance:

```text
CompileIncremental(P) ≡ CompileFull(P)
```

Equivalence compares at least semantic diagnostics, Semantic Facts, Core IR,
observable program behavior, generated C/ABI under the selected configuration.
When in doubt, invalidate conservatively rather than reuse a possibly stale
entry. Reuse is forbidden unless query-graph dependencies and versions prove
validity.

Cache soundness is tested by mutating every semantic input category and
requiring invalidation: signatures, capability requirements/source fingerprint,
interface ops/refinements, body AST, provider bindings, generic args, layout
attributes, external declarations, options, target, compiler/pass/schema
versions.

### 5.5 Cache structure (staged target)

```text
Compiler Cache
├── Parse Cache
├── Module Cache
├── Semantic Cache
│   ├── Type Facts
│   ├── Capability Facts
│   └── Contract Hashes
├── IR Cache
├── Optimization Cache
└── Backend Cache
```

Not all caches are implemented now. The design record prevents a future
incremental implementation from becoming a timestamp-based shortcut.

## 6. Semantic Facts model

Conceptual schema (not language syntax):

```text
SemanticFact {
  id
  subject
  predicate
  object
  origin        // SourceDeclaration | NameResolution | GenericInstantiation
                // | CapabilityExpansion | ProvisionResolution | StaticAnalysis
  derivation    // how this fact was produced (rule/pass/evidence)
  scope
  span?
  epistemic_status: Proven | Assumed | Unknown
  validation: NotValidated | RuntimeValidated | ExternallyValidated
}
```

Epistemic status and validation are separate dimensions: a fact can be
runtime-validated and later proven, or externally validated only in a limited
scope. Never collapse them into one mutually exclusive enum.

Three fact tiers are preserved:

1. **Source Fact** — what the programmer declared (`uses Io`, `provide Io = Mock`).
2. **Semantic Fact** — what resolution/typecheck produced (`Io = {Clock, Fs}`,
   `Clock::now -> Mock::now`, generic binding expansion).
3. **Derived Fact** — what a later analysis inferred (call path, unused
   capability, bounds proof, cache dependency).

Trust rules:

- Only `Proven` facts, or facts with explicit runtime/validation evidence
  inside their valid scope, may eliminate runtime checks or justify unsafe
  optimizations.
- `Assumed` facts (for example a refinement trust boundary at runtime) are
  not unconditional proofs.
- `Unknown` facts cannot justify optimization.
- Capability resolution facts are compile-time proven facts; refinement facts
  must still respect the documented refinement trust boundary.
- `validation` must carry its scope; a runtime validation outside its scope
  does not prove a check elsewhere.

Existing `CapAuditCall`, `CapAuditRedirect`, `usesDeclared`, `provides`,
capability calls, and `--claims-json` are seeds of these facts, not a separate
parallel model. Future `--claims`, `capaudit.py`, hashes, diagnostics, cache,
and `explain` consume the same facts.

## 7. Verification and property testing decision

Expand `cap_props.py` thinking into a formal three-tier verification system:

1. **Semantic tests** — accepted/rejected programs and exact diagnostics.
2. **Metamorphic tests** — behavior-preserving transformations:
   - Alpha-renaming invariance;
   - Declaration-order invariance where order is semantically irrelevant;
   - Capability Erasure (static resolution vs direct call equivalence);
   - Scope Independence / lexical provision boundary;
   - Generic Preservation;
   - Optimization equivalence `Obs(P) = Obs(Optimize(P))`;
   - IR/Lowering preservation `Obs(IR₁) = Obs(IR₂)`;
   - ABI Stability for unrelated edits;
   - Incremental/full equivalence;
   - Cache Soundness.
3. **Differential tests** — C vs JIT / future backends / host vs candidate
   compiler: observable output, diagnostics category, generated C, runtime
   claims, ABI.

Existing capability properties already cover monotonicity, lexical provision
boundary, bundle normalization, generic forwarding pure/effectful, erasure
equivalence, coroutine/thread capability checks, and namespaced capability
roundtrip (`tools/cap_props.py`, 10/10). New properties are added with the
corresponding architecture stage, not as speculative stubs.

## 8. Pass contract and modularity policy

Learned from Grace's large lowering/optimization modules without copying:

- Each IR pass has an explicit input IR, output IR, preconditions, and
  preservation/behavioral tests.
- Analysis passes and transformation passes are separate; an optimization
  consumes facts from an Analysis Fact Database rather than recomputing hidden
  assumptions.
- Every semantic fact retains origin/derivation/scope plus separate epistemic and validation status.
- Avoid one monolithic `mir_lower` / `mir_opt` equivalent; Goosy pass files
  remain independently runnable/testable.
- Passes are staged behind differential tests against the C baseline.

## 9. Explainability decision

Adopt explainability as a design goal but do not add broad CLI stubs yet:

- **Now (already exists):** `--claims`, `--claims-json`,
  `capaudit.py explain`, `snapshot`, `diff`, `graph`, `unused`, `interface-hash`.
- **Next (after stable Semantic Facts/HIR):** add read-only explanations for
  capability requirements, expansion, provision resolution, and provenance
  from the same fact IDs.
- **Later:** optimization/cache explanation commands (`bounds_check_elimination`,
  cache hit/miss reasons) after the Analysis Fact Database and incremental
  cache exist.

A future CLI such as `goosy explain capability save` should answer from stable
Semantic Facts and must not alter language semantics or re-run ad hoc analysis.

## 10. Staged implementation plan and acceptance gates

The review-adjusted implementation baseline:

| Phase | Deliverable | Acceptance focus |
|---|---|---|
| **P0.1** | Goosy Compiler Semantic Contract | Semantic invariants explicit and reviewable (`goosy-compiler-semantic-contract.md`) |
| **P0.2** | Goosy HIR / Typed HIR + Semantic Facts | Names, types, capabilities, refinements, generics have explicit semantic results + traceable facts |
| **P0.3** | Goosy Core IR + lowering contract | Single execution/optimization hub; Core IR invariants satisfied; elaboration before erasure |
| **P1.1** | Hash Model | Contract/Capability/Body hashes correctly separated and versioned |
| **P1.2** | Property Tests | Semantic preservation, scope isolation, erasure, generic preservation, optimization/IR equivalence |
| **P1.3** | Semantic Dependency Graph | Covers call/provider/generic/layout/import dependencies; data model + tests (not full incremental build) |
| **P2.1** | Analysis Fact Database | Analysis results traceable to semantic facts with epistemic/validation status |
| **P2.2** | Basic static analyses | Constant propagation, intervals, definite assignment, bounds/escape facts |
| **P2.3** | Incremental Cache | Implemented after performance evidence; incremental ≡ full |
| **P3** | Backend expansion | Optional, demand-driven; C baseline remains |

### Stage 0 — current baseline

- Parser/typechecker/AST, Optimizer, C backend, JIT, claims/capaudit,
  `cap_props.py`, package system, blessed `capkit`.
- Current AST remains authoritative until HIR is stable.

### P0.1 — Semantic Contract

- Publish the cross-layer contract in
  [`goosy-compiler-semantic-contract.md`](goosy-compiler-semantic-contract.md);
  every pass, feature, and cache-schema change is reviewed against it.
- Acceptance: all contract rows have owners, test/evidence mapping, and a
  version/review rule; no implementation rewrite required.

### P0.2 — Goosy HIR / Typed HIR + Semantic Facts

- Define deterministic schema with schema version, stable IDs, source spans,
  declarations, types, generics, capability contracts/provisions/expansions,
  refinement aliases/contracts, and facts sidecar (source/semantic/derived)
  with separated `epistemic_status` and `validation`.
- Serialize to JSON first; preserve dump/roundtrip invariants; no new syntax.
- Acceptance: tools read HIR/facts without re-parsing; unaffected programs
  produce identical dumps/claims/C; fact schema has documented origin/scope/
  derivation/status; current AST adapter produces it.

#### P0.2 transition acceptance gate (existing flow vs HIR adapter)

Before P0.3, the same program's existing compiler results and HIR Adapter must
agree on semantics. First matrix (does not require identical generated C yet):

| Test target | Consistency check |
|---|---|
| Ordinary functions | types and name resolution agree |
| Generic functions | instantiation state/bindings agree |
| `uses` | capability requirement (declared/effective) agrees |
| `provide` | scope and binding/provision results agree |
| Bundle | normalized expansion agrees |
| Refinement | base/predicate/validation state agrees |
| Function value | capability/contextual-bound propagation agrees |
| FFI | ABI metadata (symbol/dylib/pure/export) agrees |

The minimal P0.2 slice implements this matrix in `test/hir/p0_2_slice.goose`
and `tools/hir_check.py` (comparing `--hir-json` with `--claims-json` and
checking facts/catalog/specialization/FFI/refinement/bundle coverage).

### P0.3 — Goosy Core IR + lowering contract

- Define core nodes for values, calls/control flow, memory/data-stack classes,
  ownership/linear/defer, coroutine/thread, FFI, and loops.
- Elaborate capability resolution before Core IR; store only direct resolved
  calls in Core IR; keep contracts in facts; state generic instantiation
  representation/ownership explicitly.
- Enforce Core IR invariants; lower existing typed/optimized AST incrementally;
  C output baseline checks.
- Acceptance: C backend preserves observable behavior and ABI; no runtime
  capability structures; differential tests compare outputs/claims/C/aborts.

### P1.1 — Contract/capability/body hashes

- Implement `H_signature`, `H_cap-set`, `H_refinement`, `H_ABI`,
  `H_contract`, `H_cap`, `H_body` normalization schemas and `usesDeclared` /
  `usesEffective` separation; integrate with `capaudit.py interface-hash` where
  applicable; version normalizer/schema.

### P1.2 — Property / metamorphic / differential testing

- Build reusable harness beyond capability-only tests; wire into `tools/` and
  verification gates.

### P1.3 — Semantic Dependency Graph

- Model nodes/edges for calls, provider bindings, generic instantiation,
  layout/ABI, imports/packages and facts; test dependency completeness.
- Do not implement full incremental build yet; cache correctness requires this
  graph first.

### P2.1 — Analysis Fact Database; P2.2 — simple analyses

- Start with constant propagation, interval analysis, definite assignment,
  bounds facts, escape analysis; epistemic/validation statuses enforced.
- DBM/Octagon only after demonstrated need.

### P2.3 — Incremental Cache

- Implement after performance evidence; query-graph based, no timestamps;
  cache soundness and incremental/full equivalence tests; conservative
  invalidation when in doubt.

### P3 — Explain optimization/cache and optional backends

- Explanation of proof/optimization/cache based on facts/cache.
- Future WASM/LLVM/native only through the backend boundary; no self-built
  machine backend planned now.

## 11. Explicit non-goals / rejection boundaries

- No new language syntax for IR/macros/comptime/type-level computation.
- No runtime capability/effect dictionary, handler frame, or dispatch table.
- No general algebraic effect handlers, implicit capability search, general
  trait/typeclass/lifetime system, or Copy/Affine/Must marker system.
- No claim of incremental compilation before the hash/query design,
  cache-soundness tests, and implementation exist.
- No self-hosted bootstrap or byte-identical compiler binary requirement in
  the near term; host/candidate differential validation and trust-boundary
  checks are the selected bootstrap verification model.
- No self-built native backend as a goal; C is the baseline target, future
  backends are optional work behind a stable Core IR/lowering boundary.

## 12. Why this selection serves Goosy

Goosy's distinctive asset is a small, orthogonal, zero-runtime-cost semantic
core: capability authority, static lexical provision, refinements, erasure.
The compiler engineering adopted here strengthens implementation quality,
incrementality, auditability, and diagnostics without expanding the language
surface. Grace's compiler organization is borrowed as engineering structure;
Grace's feature breadth and native-backend scale are deliberately not copied.

Implementation order, final decision:

> **P0.1 Semantic Contract → P0.2 Typed HIR/Semantic Facts →
> P0.3 Core IR + lowering contract → P1.1 hash model →
> P1.2 property/differential testing → P1.3 Semantic Dependency Graph →
> P2.1 Analysis Fact Database → P2.2 simple analyses →
> P2.3 incremental cache → P3 optional backends and explanatory
> optimization/cache tooling.**


## 13. P0 pre-work: current implementation mapping audit

Reviewed against the Goosy source baseline (`src/ast.h`, `src/resolve.h`,
`src/typecheck*.h`, `src/optimize*.h`, `src/codegen*.h`, `src/claims.h`,
`tools/capaudit.py`, `tools/cap_props.py`). Key finding: **the repository has
no explicit serializable frontend IR/NIF-like object and no explicit Common IR
object yet**; the executable reality is typed/mutable AST + `FnSpec`
specializations + in-place Optimizer + direct C codegen. HIR/Core IR must
therefore be additive extraction layers, not a big-bang rewrite.

| Target artifact | What exists now | Status / gap | Migration disposition |
|---|---|---|---|
| Frontend source AST / HIR adapter | `Ast`, `Node` hierarchy, `TypeExpr`, `SFunction`, `Line` record/end positions, source buffers/imports in `src/ast.h`; parser/dump in `parser.h`/`dump.h`; **P0.2 slice:** `src/goosy_hir.h` emits `goosy-hir-v0` JSON + Semantic Facts via `--hir-json` | **Present (mutable AST in place) + declaration-level HIR adapter slice**; stable IDs + versioned JSON for capabilities/refinements/functions/generic declarations/specializations/facts; not yet a full expression/statement HIR tree or persistent lossless frontend store; checkers/optimizers still mutate AST in place | Keep current AST authoritative transitionally; P0.2 slice reads existing semantics without re-resolving; next add full body/type facts and source-spelling completeness; do not rewrite parser |
| Name/type/generic resolution | `resolve.h` rewrites unresolved type names in place; `typecheck*.h` fills node types/`VarDef`/`FnSpec`/`StructInst`/`CoroInst`/`EnumInst`; `Namespace`/`Package`/`SFunction`/`TypeFn` metadata | **Present in-place**; specialization clones bodies per instantiation in `FnSpec`; no separate typed HIR snapshot; generic instantiation representation implicit in mutable AST/specialization | Extract an immutable typed HIR view + explicit generic-instantiation policy in P0.2/P0.3; preserve existing specialization behavior |
| Capability contracts/provisions | `CapDecl`/`CapUse`/`CapProvide`, `SFunction::caps`/`uses_written`/`provides`/`inheritedprovides`, `Block::provides`, `TypeFn::caps`; resolution/checks in `resolve.h`, `typecheck_calls.h`, `goosy.h`; claims in `claims.h` JSON/text | **Partial seed present** (`usesDeclared` exists, `provides` and redirects recorded); no unified fact IDs/origin/derivation/epistemic+validation status/graph edges; tools derive from claims JSON independently | Build Semantic Facts sidecar adapter in P0.2 from existing metadata; preserve `--claims`/`capaudit` output compatibility; avoid a parallel parser |
| Execution IR / optimization / backend | `Optimizer`/`Inliner`/`BCE` act in place on typechecker's `FnSpec`/`Node` trees; `CodeGen` emits C directly from optimized AST; codegen headers cover data stacks, roots/views, coroutines, threads, defer, linear handles, FFI, ABI | **C baseline strong; explicit Core IR missing**; memory/execution semantics live in AST annotations + codegen logic; optimizer decisions carry implicit AST facts | P0.3 define Core IR + invariants + lowering contract; extract incrementally; preserve byte-identical C for unaffected programs via differential tests |
| Hash/incremental cache | `tools/capaudit.py` normalizes capability catalog and computes SHA-256 `interface-hash` for capability declarations; no compiler semantic cache/content hash for functions/contracts/bodies or dependency graph (`test/native_cache.py` is runtime/native package cache, not semantic incremental compiler cache) | **Partial tool seed; missing hash model/Semantic Dependency Graph/query cache**; no timestamp-based compiler cache exists | P1.1 extend canonical hash model (`H_signature`, `H_cap-set`, `H_refinement`, `H_ABI`, `H_contract`, `H_cap`, `H_body`, `usesDeclared`/`usesEffective`); P1.3 dependency graph; P2.3 cache only after evidence |
| Property/differential testing | `tools/cap_props.py` 10 capability/composition properties; `test/run_tests.py` semantic/error/C/JIT tests; `tools/sync_check.py` Goosy regression gate | **Good capability property seed**; missing unified metamorphic harness for alpha-renaming/declaration-order/IR-optimization equivalence/ABI/cache soundness | P1.2 expand into three-tier harness without breaking existing checks |
| Explainability | `--claims`, `--claims-json`, `tools/capaudit.py snapshot/diff/graph/unused/explain/interface-hash` | **Present capability/resolution subset**; no unified stable Fact IDs for all layers or optimization/cache explanation | Keep existing commands; add fact-ID-backed explanations after P0.2; defer optimization/cache explain until P2 |
| Bootstrap/repeatability | `tools/sync_check.py`, clean-build/test workflows, `test/goose_in_goose` (Goose bootstrap), no Goosy host/candidate compiler differential harness | **Partial verification infrastructure** | Adopt host/candidate differential + trust boundary later; no self-hosting or byte-identical requirement now |

### 13.1 Mapping conclusions

1. **Present and reusable:** `Ast`/`SFunction`/`TypeFn` capability metadata,
   `uses_written`, `provides`/`inheritedprovides`, claims JSON/capaudit
   normalization, `FnSpec` specialization identity, C/JIT differential test
   runners, capability property tests, source `Line` spans and dump/format.
2. **Missing and to add (staged):** explicit serializable HIR schema/IDs,
   Semantic Facts unified model with origin/derivation/status fields, explicit
   Core IR + invariants/lowering contract, hash model + Semantic Dependency
   Graph, unified metamorphic/differential harness, explainability over fact
   IDs, cache mechanism.
3. **Needs careful migration (do not rewrite first):** in-place AST mutation,
   generic specialization bodies (`FnSpec`), capability resolution hooks in
   `typecheck_calls.h`/`resolve.h`, memory/data-stack/coroutine/thread/defer/
   FFI lowering in `codegen_*.h`. Extract adapters and differential tests first;
   current AST remains authority until HIR/facts are validated.
4. **Immediate next action (updated after P0.2 slice):** the minimal P0.2
   vertical slice is implemented (`--hir-json`, `src/goosy_hir.h`,
   `test/hir/p0_2_slice.goose`, `tools/hir_check.py`) and tests the
   ordinary/generic/`uses`/`provide` plus bundle/refinement/function-value/FFI
   cases against `--claims-json`. Next: extend HIR to full checked bodies/
   statements and complete source-vs-semantic fact coverage, then start P0.3
   Core IR extraction in adapter mode (Optimizer/CodeGen unchanged).

### 13.2 P0.2 minimal vertical slice delivered (2026-01-01)

- **CLI:** `goosy check --hir-json file.goose` emits `goosy-hir-v0` JSON.
- **Adapter:** `src/goosy_hir.h` reads the compiler's post-typecheck AST,
  `SFunction`, `SCap`, `SAlias`, `FnSpec`, capability audit entries and claims
  metadata; it performs structural validation (resolved types/names, capability
  bindings/namespaces, generic/specialization/refinement links) but does not
  re-run name resolution, capability resolution, typechecking or refinement
  evaluation.
- **Represented in this slice:** capabilities (opaque/bundle/interface and
  operations), refinements, functions (ordinary/generic/coroutine/thread/extern,
  params/results/generics/bounds, `usesDeclared`/`usesEffective`, provides,
  local/inherited provides, capability calls/redirects, FFI symbol/dylib/pure/
  export metadata, requires/ensures presence), generic specializations
  (arg types, generic bindings, function-value bindings, results, exemplar vs
  concrete state), and Semantic Facts with `origin`, `derivation`, `scope`,
  separate `epistemicStatus`/`validation` and source position.
- **Transition acceptance:** `tools/hir_check.py` compares `--hir-json` against
  existing `--claims-json` on `test/hir/p0_2_slice.goose`,
  `samples/46_goosy_capability_patterns.goose` and
  `test/typing/goosy_provide_contextual_names.goose`, verifies fact
  cross-references/origins/statuses and generic instantiation facts, and
  explicitly covers the P0.2 matrix (ordinary/generic/uses/provide/bundle/
  refinement/function value/FFI) on the slice fixture; `tools/sync_check.py`
  runs it as a gate.
- **Unchanged:** Optimizer, BCE, CodeGen, C output, language syntax, runtime.
- **Known slice limits to continue in P0.2:** full expression/statement body HIR
  and typed expression facts; source spelling of expanded header `provide`
  bundles (only resolved bindings are retained); broader FFI/ABI details;
  persistent schema/versioning and additional transition fixtures.

## Appendix A: 原始资料（原文照录）

`````markdown
# **Goosy 与 Grace：进一步设计比较及编译器架构研究**

看完这份 Goosy 文档，我需要修正上一轮分析中的一个判断：**Goosy 的 Capability System 已经比我之前理解的成熟得多，而且在几个关键设计问题上，比 Grace 更克制、更明确。**

这份文档最重要的价值，不是介绍了 `cap / uses / provide`，而是已经建立了一个比较完整的语义边界：

\\[ \boxed{ Capability \neq Effect \neq Constraint \neq Provenance } \\]

我认为这应该成为 Goosy 设计中需要长期保护的原则。

而且你们已经做了一件相当重要的事情：把许多看起来可以成为语言特性的东西，降级成编译器内部分析、编译期展开或外部工具。

这正是一个小型语言能否长期保持简洁的关键。

我会从以下角度重新评估：

1. Goosy 与 Grace 的真实设计差异。
2. Grace 中哪些机制值得 Goosy 吸收。
3. 哪些机制值得进一步研究，但不应该立即进入语言。
4. Grace 的编译器架构有哪些可借鉴的地方。
5. Goosy 下一阶段值得实施的编译器工作。

先给出我的核心判断：

**Goosy 不需要向 Grace 的功能规模靠拢，但可以向 Grace 的编译器工程化程度学习。**

这两个方向应该分开。

## **一、重新评价 Goosy：它已经有相当明确的理论边界**

你的文档实际上建立了四个彼此独立的语义维度。

| 维度         | 核心问题        | Goosy 的机制                     |
| ---------- | ----------- | ----------------------------- |
| Capability | 有什么权限调用？    | `cap / uses / provide`        |
| Effect     | 计算可能产生什么行为？ | Runtime Effect Claims         |
| Constraint | 值必须满足什么条件？  | `requires / ensures / refine` |
| Provenance | 依赖和事实从哪里来？  | 编译器分析数据                       |

这里我想特别强调一点。

很多语言会把这些概念放进一个统一的类型系统，或者试图通过 Effect Row 同时表达权限和行为。

Goosy 没有这么做。

例如：

```goose
fn save(v: u64) uses Io -> u64 {
    return Fs::write(v) + Clock::now();
}
```

这里：

- `Io` 是调用权限；
- `prints`、线程操作、C 调用等是运行时行为；
- `requires` 可以约束输入；
- `ensures` 可以约束输出；
- Provenance 可以解释这些能力从哪里获得。

这是一种非常好的分层。

### **1. Capability 是 Authority，而不是 Behavior**

我认为可以进一步用计算模型来解释：

Capability 描述程序能够访问的操作集合。

Effect 描述程序执行时可能产生的计算行为。

两者存在关联，但不是同一件事。

例如：

一个函数拥有 `Fs`，但可能根本没有调用文件系统。

反过来，一个函数可能通过 C FFI 执行文件操作，但其运行时行为仍然是 IO，即使其权限声明没有直接表现为 `Fs`。

因此：

\\[ \text{Authority}(f) \neq \text{Behavior}(f) \\]

这也意味着 Goosy 的 `uses` 不能简单等同于 Grace 的 Effect。

### **2.&#x20;**`provide`**&#x20;的静态词法重写非常值得保留**

你们的规则：

\\[ Context + Binding \rightarrow Context' \\]

本质上是一个编译期环境变换。

它不是运行时 DI，也不是动态作用域。

尤其是这条规则：

> independently resolved function bodies are not retroactively rewritten.

非常重要。

假设：

```goose
fn helper() uses Clock -> u64 {
    return Clock::now();
}

fn main() {
    provide Clock = VirtualClock {
        let x = helper();
    }
}
```

`helper` 的能力解析仍然按照其独立声明位置决定，而不是因为调用点处于 `provide` 中就被重新解释。

这一点让 Goosy 的能力解析保持了很强的局部可预测性。

我建议把它作为语言语义的不变量，而不是普通实现细节。

### **3. M5 之后的 Feature Admission Rule 是正确方向**

你们规定新特性必须满足：

1. Inexpressibility；
2. Necessity；
3. Orthogonality；
4. Reducibility；
5. Cost reasonableness。

我尤其赞同 Reducibility。

如果某个功能可以通过：

- 普通函数；
- Capability Interface；
- Bundle；
- 编译期展开；
- 编译器内部分析；

实现，就不应该立即增加新的类型系统概念。

这实际上是在限制语言的语义维度增长。

我建议再增加一条内部审查原则：

**Semantic Preservation：新机制是否能够保持现有程序的既有语义，而不是改变已有构造的含义？**

例如，增加 Capability Projection 的语法糖，可以接受；改变 `provide` 的词法作用域语义，则需要非常高的论证门槛。

## **二、Grace 中真正值得 Goosy 学习的设计**

我将它们分成三个等级。

A 级

**值得直接进入研究和实现**

- 编译器中间表示及分层 Lowering
- 静态验证与优化之间的连接
- 增量依赖分析和内容哈希
- 编译期元数据与运行时表示分离
- 确定性诊断及组合性质测试

  B 级

  **值得原型验证**
- Provenance / 引用来源分析
- DBM / Octagon 抽象解释
- 更细粒度的借用分析
- Comptime 与编译期代码生成
- 可验证的优化 Pass

  C 级

  **目前不建议引入**
- 通用 Algebraic Effect Handler
- 全局隐式 Capability 搜索
- 通用 Trait / Typeclass 系统
- 复杂生命周期参数系统
- 以自建 Native Backend 为目标

下面详细说几个关键点。

### **1. Copy / Affine / Must：值得研究，但不能照搬**

Grace 的：

- Copy；
- Affine Drop；
- Must；

分别表达了复制、资源唯一所有权和义务履行。

Goosy 应该首先研究它们是否能够与现有 Goose 的 Linear 类型、作用域栈和 `defer` 语义统一。

我不建议直接引入 Grace 的三种类型标记。

原因是 Goosy 的内存管理假设不同。

如果一个对象的内存本来就由所属作用域的栈帧统一管理，那么对象级 Drop 未必有必要。

真正有价值的是区分：

\\[ \text{Memory Reclamation} \\]

和：

\\[ \text{Resource Protocol Completion} \\]

前者是内存回收，后者是资源义务。

例如：

```plaintext
Transaction:
    memory lifetime ends
    ≠
    transaction committed or rolled back
```

Goosy 可以研究一种独立的 Must-like 语义，用于表达资源义务，但不应该把它与内存生命周期混合。

### **2. Provenance：建议建立编译器内部模型**

你们目前已经有：

- `CapAuditCall`；
- `CapAuditRedirect`；
- `usesDeclared`；
- 展开的 `uses`；
- `provides`；
- capability call sites。

这实际上已经具备了建立 Provenance Graph 的基础。

我建议把它扩展成一个编译器内部的统一关系模型：

\\[ G=(V,E) \\]

其中节点可以是：

- Capability Declaration；
- Function；
- Provider；
- Capability Operation；
- Module；
- Package。

边可以是：

- declares；
- requires；
- provides；
- calls；
- redirects；
- forwards；
- imports。

例如：

**Application**

**save()**

requires Io

**Fs**

requires

**Clock**

requires

**MemFs**

provider

**VirtualClock**

provider

这里需要注意，Capability Graph 不应该成为新的语言语义。

它应该是从已经确定的语义事实派生出来的分析结果。

而且我建议保留三种不同的事实：

1. Source Fact：程序员声明了什么。
2. Semantic Fact：编译器解析后得到什么。
3. Derived Fact：分析器进一步推导出什么。

例如：

```plaintext
Source:
    uses Io

Semantic:
    Io = { Clock, Fs }

Derived:
    save -> Fs::write
    save -> Clock::now
```

这样以后新增分析算法，不需要改变核心语义。

### **3. Grace 的确定性验证思想值得吸收**

你们的 `cap_props.py` 已经在测试：

- Monotonicity；
- Scope Isolation；
- Bundle Normalization；
- Generic Forwarding；
- Erasure Equivalence。

这实际上已经超出了普通编译器的例子测试。

我建议进一步将其抽象成一套通用的编译器性质测试体系。

例如：

**Alpha-renaming invariance**

局部变量重命名不应改变程序语义。

**Declaration-order invariance**

不依赖声明顺序的语义，不应因无关声明重新排序而变化。

**Optimization equivalence**

\\[ \operatorname{Obs}(P)=\operatorname{Obs}(Optimize(P)) \\]

**Incremental/full equivalence**

\\[ CompileIncremental(P)=CompileClean(P) \\]

这里的等号可以根据目标定义为语义等价或字节级相同。

**Lowering preservation**

\\[ \operatorname{Obs}(IR_1)=\operatorname{Obs}(IR_2) \\]

其中 IR1 和 IR2 是不同阶段的表示。

这些性质对 Goose 和 Goosy 的长期演进都很有价值。

# **三、重点：Grace 的编译器架构究竟有什么值得学习？**

这是我认为最值得投入研究的部分。

我进一步检查了 Grace 的公开仓库，而不只是阅读设计文档：

- [Grace Compiler Repository](https://github.com/egoist/grace?utm_source=chatgpt.com)
- [MIR 实现](https://github.com/egoist/grace/blob/master/compiler/mir.grace?utm_source=chatgpt.com)
- [Incremental Cache 实现](https://github.com/egoist/grace/blob/master/compiler/incr_cache.grace?utm_source=chatgpt.com)
- [Semantic Checker 实现](https://github.com/egoist/grace/blob/master/compiler/checker.grace?utm_source=chatgpt.com)
- [Native Backend 实现](https://github.com/egoist/grace/blob/master/compiler/native.grace?utm_source=chatgpt.com)

先说明一个重要事实：Grace 的公开实现已经不只是一个简单的 AST 到机器码转换器。它有独立的语义检查、中间表示、Lowering、优化、增量缓存和机器码生成阶段。仓库也将这些阶段分别列出。

[image](https://www.google.com/s2/favicons?domain=https://github.com\&sz=32)

GitHub+3



我认为其中有六个设计值得研究。

## **1. MIR：这是最应该借鉴的基础设施**

Grace 的 MIR 是整个编译器的重要枢纽。

为什么我特别重视它？

因为语言的前端语法和后端目标机器，本来就是两个不同的问题。

如果直接从 AST 生成机器码：

```plaintext
Source
  ↓
AST
  ↓
Machine Code
```

前端每增加一种语言机制，后端就可能增加一系列特殊处理。

例如：

- `defer`；
- coroutine；
- closure；
- pattern matching；
- ownership；
- bounds checking；
- capability；
- refinement。

这些特性本身不应该要求每个后端重新理解其完整语义。

更合理的方式是：

```plaintext
Source
  ↓
AST
  ↓
Semantic Analysis
  ↓
MIR
  ↓
Optimization
  ↓
Backend
```

MIR 应该承载已经经过语义分析的程序结构。

例如，源代码：

```goose
fn save() uses Io -> u64 {
    return Fs::write(1) + Clock::now();
}
```

在语义阶段完成：

- `Io` 展开；
- `Fs` 和 `Clock` 的需求检查；
- `provide` 目标解析；
- 函数调用解析；
- 类型检查；
- 必要的运行时行为记录。

那么 MIR 不需要保留一个运行时 Capability 对象。

它只需要保留解析后的直接调用：

```plaintext
call MemFs.write(1)
call VirtualClock.now()
add
return
```

这就是你们已经追求的 Erasure。

我建议 Goosy 进一步把它明确为一个编译器架构原则：

**所有只影响编译期解析的语言特性，都应尽可能在进入低层 MIR 之前完成消解。**

但也不要过早擦除所有信息。

比如源代码中的 Capability Requirement，虽然不需要进入最终机器码，却应该在编译器的语义元数据中保留，以支持诊断、审计、增量编译和接口兼容性检查。

### **一个值得考虑的改进：分层 IR，而不是一个万能 MIR**

我不建议把所有编译器信息塞进一个庞大的 MIR。

可以采用：

**AST / HIR**

保留源代码结构、名称和位置

**Typed HIR**

名称解析、类型、Capability、约束及来源信息

**Core IR**

控制流、调用、数据操作、显式资源语义

**Lowered MIR**

展开高级控制结构，明确内存与执行操作

**LIR / Target IR**

目标平台无关的低层操作及机器相关信息

**Backend**

代码生成、寄存器分配、ABI、链接

这里有一个关键区别：

- HIR 主要服务于语言语义；
- Core IR 主要服务于计算语义；
- MIR 主要服务于执行与优化；
- LIR 主要服务于机器实现。

不一定需要六种完全独立的数据结构，但需要清晰的语义边界。

对 Goosy 来说，我尤其希望 Capability 在 Typed HIR 阶段完成解析，而不是让后续优化器始终携带一套完整的 Capability 语义。

## **2. Grace 的 Incremental Compilation：最值得研究的编译器工程技术**

我进一步看了 Grace 的 `compiler/incr_cache.grace`。

它有一个非常有价值的设计：

**将函数签名哈希与函数体哈希分开。**

Grace 对每个顶层定义计算两个哈希：

\\[ H\_{sig}(f) \\]

和：

\\[ H\_{body}(f) \\]

其中：

- `sig_hash` 包含名称、参数、返回类型、效果、结构体和枚举布局；
- `body_hash` 包含函数体的 AST 结构。

其目的，是避免函数体修改导致所有调用者都重新编译。

例如：

```plaintext
fn calculate(x: u64) -> u64
```

原来：

```plaintext
return x + 1
```

修改为：

```plaintext
return x * 2
```

如果签名不变：

\\[ H\_{sig}^{old}=H\_{sig}^{new} \\]

但是：

\\[ H\_{body}^{old}\neq H\_{body}^{new} \\]

那么调用者依赖的接口信息没有变化。

这就是所谓的 Signature Firewall。

Grace 还会提取函数之间的依赖边和测试依赖关系，用于选择受到修改影响的测试集合。

[image](https://www.google.com/s2/favicons?domain=https://github.com\&sz=32)

GitHub+1



### **这对 Goosy 的意义非常大**

你们已经有：

- Capability Surface；
- `--claims-json`；
- Interface Hash；
- `capaudit.py`；
- Capability Graph；
- Bundle Normalization。

我认为可以把 Grace 的双哈希模型与 Goosy 现有的 Capability Audit 结合。

例如，一个 Goosy 函数：

```goose
fn save(v: u64) uses Io -> u64 {
    return Fs::write(v);
}
```

不仅应该有普通的函数签名哈希，还应该有一个包含 Capability Contract 的语义签名哈希：

\\[ H\_{contract}(f) = H( Signature, CapabilityRequirements, Refinements, ABI ) \\]

如果将来函数的 `uses Io` 改成 `uses Fs`，即使参数和返回类型不变，也应该被视为接口契约变化。

同样，Capability Interface 本身应该有独立的规范化哈希：

\\[ H\_{cap}(C) = H( Operations, OperationSignatures, Refinements ) \\]

而函数实现的修改，则只影响：

\\[ H\_{body}(f) \\]

这样可以得到三种变化：

| 修改                          | 应该影响            |
| --------------------------- | --------------- |
| 修改函数体                       | Body Hash       |
| 修改函数 Capability Requirement | Contract Hash   |
| 修改 Capability Interface     | Capability Hash |

这比简单地对整个源文件做哈希更有用。

### **但我发现 Grace 的实现也有一个需要审查的细节**

它在增量缓存实现中，明确提取定义的签名、函数体和引用关系，但这些哈希的正确性依赖于 AST 遍历对所有语义相关节点的覆盖。

例如：

- 泛型参数；
- 默认参数；
- 宏或编译期表达式；
- 外部声明；
- 导入依赖；
- 能改变布局的属性；
- 编译器版本和目标平台。

如果遗漏了某个影响语义的输入，就可能出现错误缓存命中。

因此，不能只借鉴 BLAKE3 双哈希。

更重要的是建立一套**缓存完备性测试**：

任何会改变编译结果的输入改变后，都必须导致相关查询失效。

我建议 Goosy 把增量编译设计成查询依赖图，而不是简单的文件时间戳系统。

## **3. Grace 的 Static Analysis 与 Optimization：值得学习的不是算法，而是两者之间的连接**

Grace 使用 DBM、Octagon 等抽象域进行数值约束分析。

但对 Goosy 来说，我认为最值得学习的是它背后的工程思想：

**静态分析得到的事实，应该能够直接服务于优化器。**

例如：

```goose
fn read(buf: []u8, i: u64) -> u8 {
    requires i < buf.len();
    return buf[i];
}
```

如果编译器能够证明：

\\[ 0\leq i < |buf| \\]

那么后端就不需要再生成边界检查。

但是这里必须区分三个层次：

1. 程序员声明了约束；
2. 编译器验证了约束；
3. 优化器获得了可以安全使用的证明事实。

这三件事不能混为一谈。

特别是你们的文档已经明确指出：

Refinement 目前不是运行时证明，也不是通用 SMT 证明。

我建议 Goosy 保持这个边界。

不过，可以借鉴 Grace 的分析方法，增加一个独立的 Compiler Fact Database。

例如：

```plaintext
Fact:
    expression = i < buf.len

Origin:
    requires clause

Status:
    proven / assumed / unknown

Scope:
    function body / basic block / instruction

Consumers:
    bounds-check elimination
```

这样，未来不论加入 DBM、区间分析、常量传播，还是更复杂的抽象解释，都不需要修改语言本身。

### **一个重要的建议：分析结果必须有可信等级**

我建议至少区分：

| 状态        | 含义         | 能否用于消除安全检查  |
| --------- | ---------- | ----------- |
| Proven    | 编译器已证明     | 可以          |
| Assumed   | 程序员或外部环境声明 | 不能直接作为无条件证明 |
| Validated | 运行时验证通过    | 在验证作用域内可以   |
| Unknown   | 无法确定       | 不可以         |

这会避免把 Goosy 当前的 Refinement 信任边界悄悄扩大。

## **4. 编译器自举：值得学习验证方法，不一定要照搬语言自举**

Grace 采用 Stage 0 → Stage 1 → Stage 2 的自举验证。

基本思路：

```plaintext
Bootstrap Compiler
        |
        v
   Compiler 1
        |
        v
   Compiler 2
        |
        v
  Compare Results
```

它提供 `--verify`，用于比较连续构建结果并运行验证测试。

[image](https://www.google.com/s2/favicons?domain=https://github.com\&sz=32)

GitHub



我认为值得 Goosy 借鉴的不是必须尽快自举，而是：

- Bootstrap Compiler 必须有清晰版本；
- 构建过程必须可重复；
- 每个阶段都应该有明确输入和输出；
- 能够验证不同构建阶段的行为一致性；
- 构建结果应该可以追溯到源码和工具链版本。

对于 Goosy，目前可以先建立：

\\[ Compiler\_{host} \rightarrow Compiler\_{candidate} \\]

再让两个编译器分别编译相同测试集，比较：

- 接受/拒绝结果；
- 诊断类别；
- 生成 C 代码；
- 运行时输出；
- Runtime Claims；
- ABI。

不需要立即要求二进制字节完全一致。

因为编译器自身可能存在非确定性、时间戳和调试信息差异。

**我还特别建议增加 Bootstrap Trust Boundary**

自举编译器有一个经典问题：

Stage 0 本身是否可信？

连续自举一致并不能证明编译器没有共同的错误。

所以可以增加：

- 一个独立的 Bootstrap Seed；
- 一个最小可信语义测试集；
- 不同编译器版本交叉编译；
- 关键 IR 的独立验证；
- 生成代码的行为测试。

这比单纯追求 Compiler Compiles Itself 更有价值。

## **5. Grace 的自建 Backend：学习边界，不建议直接学习规模**

Grace 当前公开架构包含：

- x86-64；
- ARM64；
- ELF；
- Mach-O；
- PE；
- WebAssembly。

其机器码后端包括指令选择、寄存器分配和编码。

[image](https://www.google.com/s2/favicons?domain=https://github.com\&sz=32)

GitHub+1



这部分我建议 Goosy 学习的是：

**前端与后端之间的接口应该稳定，而不是必须拥有自己的机器码生成器。**

你们当前 Goosy 的编译路线如果以 C 为中间目标，那么可以先充分利用 C 编译器提供的：

- 优化；
- ABI；
- 寄存器分配；
- 机器码生成；
- 平台支持。

真正需要掌握的是：

```plaintext
Goosy Semantics
      |
      v
Goosy IR
      |
      v
C Lowering
      |
      v
C Compiler
      |
      v
Native Binary
```

不要因为 Grace 自己写了 Native Backend，就认为 Goosy 也应该这么做。

但建议把 IR 与 C Backend 的边界做得足够清楚。

以后如果需要：

- WebAssembly；
- LLVM；
- 自建 Native Backend；
- JIT；

都可以增加新的后端，而不需要重新实现语言语义。

### **一个我认为很重要的补充**

如果未来 Goosy 继续坚持自己的内存模型，那么 C Backend 的主要挑战不是普通表达式生成，而是：

- 栈帧布局；
- 生命周期结束时的栈顶恢复；
- 嵌套作用域；
- `defer`；
- coroutine frame；
- thread stack；
- 指针逃逸；
- FFI ABI。

这些才是 Goosy 自身最值得拥有明确 IR 表达的内容。

## **6. Grace 的编译器实现有一个值得警惕的地方：模块规模**

这次检查源码时，我还注意到：

- `mir_lower.grace` 约 22,161 行代码；
- `mir_opt.grace` 约 22,339 行代码；
- `checker.grace` 约 4,000 行代码；
- `mir.grace` 约 4,000 行代码。

[image](https://www.google.com/s2/favicons?domain=https://github.com\&sz=32)

GitHub+3



这并不意味着实现不好。

但是它提醒我们：

**源码文件数量少，不等于编译器架构简单。**

Grace 自举编译器自身也有相当复杂的工程负担。

特别是 Lowering 和 Optimization，如果将所有转换、规则、平台特殊情况放在一个大模块中，长期可能遇到：

- Pass 之间隐式依赖；
- 分析结果难以追踪；
- 优化正确性难以独立验证；
- 编译时间与缓存粒度不易控制；
- 开发者很难只理解某一个编译阶段。

因此，Goosy 不应该照搬 Grace 的代码组织方式。

我更建议：

- 每个 IR Pass 独立；
- Pass 的输入输出类型明确；
- Analysis 与 Transformation 分开；
- Pass 具有明确的前置条件；
- Pass 可以独立运行和测试；
- 所有语义事实具有来源记录。

这比代码文件数量更重要。

# **四、我建议 Goosy 建立的编译器架构**

结合你提供的 Goosy 语义文档和 Grace 的实现，我会建议采用以下架构。

这里不是要求 Goosy 一次性实现所有模块，而是明确各层职责，逐步演进。

## **Goosy Compiler Architecture**

**1. Frontend**

Lexer · Parser · AST · Module Loader · Source Map

**2. Semantic Layer**

Name Resolution · Type Checking · Generic Instantiation · Capability Resolution · Refinement · Control Flow

**3. Typed HIR + Semantic Facts**

建议重点建设

Types · Capability Contracts · Provenance · Source Mapping · Claims

**4. Core IR**

Explicit Calls · Control Flow · Memory Operations · Coroutine / Thread Semantics

**5. Analysis & Optimization**

Constant Propagation · Range Analysis · Bounds Elimination · Dead Code · Inlining

**6. Backend**

C Backend · Future WASM / LLVM / Native Backend

**7. Runtime / Platform**

Memory · Coroutine · Thread · FFI · OS Interface

注意，Semantic Facts 不应该是一个独立的语言执行层，而是编译器各阶段都可以读取的元数据。

我会特别要求它与 IR 分开管理。

例如：

```plaintext
Function:
    save

Semantic Facts:
    type: u64 -> u64
    requires: {Clock, Fs}
    resolved:
        Clock -> VirtualClock
        Fs -> MemFs

    runtime_claims:
        calls: 2
        io: possible

    provenance:
        Fs::write <- MemFs::write
```

进入 Core IR 后，可以将 Capability 调用全部变成直接调用，但这些事实仍然可以保留在审计和编译缓存中。

## **五、Goosy 最值得实现的五项编译器改进**

我把它们按优先级排列。

| 优先级 | 项目                                 | 价值         | 实施建议   |
| --- | ---------------------------------- | ---------- | ------ |
| P0  | Semantic Facts / Typed HIR         | 统一语义信息     | 优先     |
| P0  | IR 分层与 Lowering Contract           | 降低前后端耦合    | 优先     |
| P1  | Signature / Contract Hash          | 增量编译与接口稳定性 | 尽早     |
| P1  | Compiler Property Testing          | 防止语义回归     | 持续     |
| P2  | Analysis Fact Database             | 支持优化与静态证明  | 按需求    |
| P2  | Definition-level Incremental Build | 缩短编译时间     | 有性能证据后 |
| P3  | 独立 Native Backend                  | 控制机器码生成    | 暂缓     |

### **P0：统一 Semantic Facts**

我认为这是第一件值得做的事情。

你们现在已经有 Capability Audit 的原始数据，但需要进一步明确一个统一的语义数据模型。

我建议：

```plaintext
SemanticFact {
    subject
    predicate
    object
    origin
    scope
    confidence
}
```

这是概念模型，不是要求增加新的 Goosy 语言结构。

例如：

```plaintext
Function(save)
    requires
Capability(Io)

Capability(Io)
    expands_to
Capability(Clock)

Capability(Clock)
    provided_by
VirtualClock

Call(save, Clock.now)
    resolves_to
VirtualClock.now
```

这里的 `origin` 可以区分：

- Source Declaration；
- Name Resolution；
- Generic Instantiation；
- Capability Expansion；
- Static Analysis。

将来可以直接用这些事实构建：

- `--claims-json`；
- Capability Graph；
- `capaudit.py`；
- Interface Hash；
- 诊断信息；
- 增量编译依赖。

不需要让这些工具分别重新解析一次 AST。

### **P1：签名哈希与接口契约哈希**

我建议借鉴 Grace 的双哈希机制，但对 Goosy 做得更严格。

\\[ H_f = H( H\_{type}, H\_{cap}, H\_{refine}, H\_{abi} ) \\]

函数体单独计算：

\\[ H_b=H(AST\_{body}) \\]

Capability Interface：

\\[ H_c=H(Normalize(Interface)) \\]

另外需要注意，Goosy 的泛型实例化结果、外部依赖版本、编译器版本和目标平台，都应该进入相应的缓存键。

建议缓存结构：

```plaintext
Compiler Cache
├── Parse Cache
├── Module Cache
├── Semantic Cache
│   ├── Type Facts
│   ├── Capability Facts
│   └── Contract Hashes
├── IR Cache
├── Optimization Cache
└── Backend Cache
```

这是逐步演进的目标，不必一次实现。

### **P1：将组合测试提升为编译器的正式验证体系**

你们的 `cap_props.py` 是很好的开始。

我建议把现有测试扩展成三层：

1. Semantic Tests：接受和拒绝哪些程序。
2. Metamorphic Tests：语义保持性质。
3. Differential Tests：不同编译路径的结果一致性。

特别建议新增以下性质：

| 性质                        | 验证内容               |
| ------------------------- | ------------------ |
| Capability Erasure        | 静态解析和直接调用等价        |
| Scope Independence        | 无关词法作用域不影响解析       |
| Generic Preservation      | 泛型转发不丢失能力需求        |
| Cache Soundness           | 缓存不会造成错误命中         |
| IR Equivalence            | 不同 Lowering 路径语义一致 |
| Optimization Preservation | 优化前后行为一致           |
| ABI Stability             | 无关修改不改变外部接口        |

这些测试比不断增加新语言特性更重要。

### **P2：分析事实与优化器连接**

不建议一开始就实现复杂的 DBM 或 Octagon。

先建立简单的：

- Constant Propagation；
- Interval Analysis；
- Definite Assignment；
- Bounds Facts；
- Escape Analysis。

这些分析可以独立实现，按需提供给优化器。

等实际遇到 Goosy 表达能力无法处理的约束，再考虑抽象域扩展。

### **P3：自建后端**

暂时不要。

先证明：

- IR 语义稳定；
- C Backend 可靠；
- 内存布局明确；
- Coroutine 和 Thread 的 lowering 可验证；
- FFI ABI 稳定。

之后再讨论 WASM 或 Native Backend。

# **六、还有一个我想特别提出的方向：把编译器变成可观察、可解释的系统**

这一点可能比单纯学习 Grace 更有价值。

你们已经有 `--claims` 和 `capaudit.py`，这说明 Goosy 不仅希望编译成功，还希望能够解释为什么程序符合某些静态约束。

我建议将这种思路扩展到整个编译器。

例如：

```bash
goosy explain capability save
goosy explain resolution save
goosy explain provenance save
goosy explain contract save
goosy explain optimization save
goosy explain cache save
```

这些是我建议的 CLI 示例，并非现有功能。

对应的解释应该是：

```plaintext
Function: save

Capability Requirements:
    Io
      ├── Clock
      │     └── VirtualClock
      └── Fs
            └── MemFs

Resolution:
    Clock::now -> VirtualClock::now
    Fs::write   -> MemFs::write

Runtime Representation:
    Capability Dictionary: none
    Dynamic Dispatch: none

Compilation:
    Direct Calls: 2
    Capability Metadata: erased
```

进一步：

```plaintext
Optimization:
    bounds_check_elimination

Reason:
    0 <= index
    index < buffer.len

Evidence:
    requires clause
    interval analysis

Status:
    proven
```

这种设计的价值是：

**编译器不仅能判断程序对不对，还能够说明它为什么对，以及哪些结论来自声明、哪些来自编译器推导。**

对于一个强调静态语义、零额外运行时成本的语言，这会是很有辨识度的开发体验。

# **七、我还需要看到 Goosy 的哪些编译器资料？**

这里有一个重要的分析边界。

你提供的文档非常完整地描述了 Capability System 的语义和验证策略，但它没有提供 Goosy 编译器的完整内部结构。

所以，我目前可以明确判断：

- Goosy 的 Capability 语义应该如何设计；
- Grace 的哪些编译器机制值得借鉴；
- Goosy 应该建立怎样的编译器架构。

但还不能准确判断 Goosy 目前的 Parser、AST、类型检查器、C Codegen 是否应该重构，或者 Grace 的哪些实现能够直接移植。

如果要做真正的源码级评估，我最希望看到以下资料：

1. **Compiler Architecture**：当前编译流程、模块结构、各阶段职责。
2. **AST / Type Checker**：AST 数据结构、类型检查和泛型处理。
3. **C Backend**：IR 或 AST 如何降低为 C，内存和控制流如何表示。
4. **Coroutine / Thread Lowering**：协程帧、线程、`defer`、Linear Handle 的处理。
5. **Build System**：编译缓存、依赖分析、增量构建。

尤其是 C Backend 和 Coroutine Lowering。

因为你们的独立栈内存模型，真正的难点很可能不在普通类型检查，而在不同执行机制下的生命周期和内存边界。

# **八、最终建议：不要复制 Grace，而是建立 Goosy 自己的编译器优势**

我最后想强调三个判断。

**第一，Goosy 的 Capability System 已经不需要再扩张概念。**

当前的 `cap / uses / provide`、接口、Bundle、Contextual Bounds 已经形成了相当完整的语义闭环。下一阶段应该以验证、诊断和实现质量为主。

**第二，Grace 最值得借鉴的是编译器内部的工程组织，而不是语言特性数量。**

尤其是：

- MIR；
- Semantic Analysis；
- Definition-level Hash；
- Incremental Dependency；
- Static Analysis；
- Bootstrap Verification。

**第三，我认为 Goosy 应该把编译器的可解释性作为一个重要设计目标。**

你们已经有 Capability Audit 的雏形，可以逐步扩展成完整的 Semantic Audit。

这样，Goosy 不只是一个能够生成高效代码的语言，还能够清楚说明自己的代码为什么安全、为什么能够编译、为什么可以消除某个检查。

这也和你一直追求的语言设计方向一致：尽可能用少量、正交、可组合的原语，表达更多结构，而不是不断增加语言机制。

**我的首选实施顺序是：Typed HIR / Semantic Facts → 分层 IR → Contract Hash / Incremental Cache → Property Testing → Static Analysis。**

这条路线既能吸收 Grace 的工程经验，又不会破坏 Goosy 已经建立的极简语义边界。

如果接下来提供 Goosy 的编译器源码，我建议直接以这五项为审查框架，逐个检查现有实现，优先找出可以复用的部分，而不是先提出大规模重写。
`````
