# What Goose and Goosy Are Not Designed For

**Author:** Simon Zheng

This document records the application and domain boundaries of Goose and
Goosy. It is a statement of **design priorities**, not a proof that no
program in a domain can ever be written: a small prototype can fit anywhere.
It exists so that "Goosy has compile-time capabilities and refinements" is
not mistaken for a promise of bounded memory, runtime sandboxing, heap-based
application frameworks, or hard-real-time guarantees.

Goosy is a fork of Goose. It keeps Goose's memory model, whole-program C
backend, and zero-runtime-cost philosophy, and adds compile-time-only
capability contracts, scalar refinements, static provision, and
effect-polymorphic handles. Those additions are erased from generated C, so
they inherit both Goose's strengths and Goose's resource/domain boundaries.

Related documents:

- [`goosy-memory-bounds-assessment.md`](goosy-memory-bounds-assessment.md) —
  whether memory bound reports, profiling, or a bounded execution mode are
  worth pursuing.
- [`goose_spec.md`](goose_spec.md) §1.2, §1.3, §10.3, §10.4 — the data-stack
  memory model, stack assignment, reservations, and runtime limits.
- [`reference.md`](reference.md#data-stacks) — user-facing memory model.
- [`goosy-roadmap.md`](goosy-roadmap.md) — non-goals and admission criteria.

## 1. What is at the design centre

Goose is optimized around a small set of properties:

- **No general-purpose heap, GC, reference counting, or lifetime
  annotations.** Values live on the native call stack, in static data, or on
  a statically computed number of data stacks.
- **Structural memory safety through lifetime rules.** The compiler proves
  how many data stacks are needed and when storage is reused. Values never
  move, so references stay valid while growable arrays grow.
- **Whole-program compilation to C** with compile-time generics,
  overloading, closed enums, and explicit function-value parameters.
- **Zero runtime representation by default for Goosy contracts.** `cap`,
  `uses`, `provide`, refinements, and contextual bounds are front-end checks
  only.
- **Explicit control flow and composition primitives** (`defer`, linear
  handles, coroutines, threads) rather than a runtime framework.

These properties make Goose/Goosy a good fit for deterministic systems
tools, compilers, command-line programs, simulations, bounded data
processing, graphics/audio prototypes, and contract-oriented libraries.
They also define domains where the design intentionally stops short.

## 2. Domains and application types that are not design targets

The table gives the primary mismatch. "Not a target" does not mean the
domain is banned; it means Goosy will not add the runtime machinery needed
to make that domain's hard guarantee a first-class promise.

| Domain / application type | Why it is a poor fit | What such a domain normally needs |
|---|---|---|
| **Hard real-time and deterministic-latency control** | There is no WCET guarantee, real-time scheduler, or bounded page-fault/commit latency. Guard-page overruns and OOM abort the process rather than producing a deadline-safe error path. | Real-time OS/runtime integration, bounded memory and latency analysis, deadline scheduling, certified failure modes. |
| **Strictly bounded-memory embedded, MCU, or certified constrained devices** | Native builds rely on large virtual-address-space reservations whose committed physical pages grow on demand. The compiler proves how many data stacks exist, not a finite byte budget for the whole program. | A hard RAM budget, stack-size analysis/partitioning, no virtual reservation requirement, and often no dynamic growth at all. |
| **Applications that must recover gracefully from OOM** | Data-stack growth is a bump with no capacity check by default; a guard page or a refused OS commit aborts the program. There is no `Result`-style allocation failure, and `abortfree` does not cover running out of memory or stack. | Recoverable allocation APIs, admission/backpressure controls, per-request failure isolation, and a measured resource budget. |
| **Long-running multi-tenant services, agent hosts, and untrusted plugin sandboxes** | There is no per-tenant heap, quota, garbage collector, or process-level memory reclamation between requests; peak pages remain committed until reused or explicitly trimmed. Goosy capabilities are compile-time authority declarations, not runtime permission checks or a security sandbox. | Runtime isolation (process/VM/container), quotas and admission control, dynamic revocation/auditing, and a security model for untrusted code. |
| **Heap-centric dynamic object graphs and general application frameworks** | Caches, ORMs, DOM-like graphs, dynamic plugins, unbounded log/event collectors, and graph-shaped data with arbitrary lifetimes do not fit scope-oriented data stacks; there is no `malloc`/`free`/GC or weak references. | Heap allocation, GC or ownership/arena design, dynamic object lifetimes, and rich framework runtimes. |
| **Runtime-extensible systems: reflection, DI containers, open inheritance, implicit search** | Generics, overloading, closed enums, and explicit handles resolve at compile time. Goosy deliberately has no runtime algebraic-effect handlers, stateful layers, DI containers, SMT-backed runtime refinement checks, or trait/derive system. | Runtime type information, dynamic dispatch/plugins, implicit resolution, or effect handlers — all outside the curated model. |
| **Drop-in replacements for large existing C++/Rust/Java/JS ecosystems** | Whole-program C generation, no C++ ABI/GC/exceptions bridge, and a small standard library are not a migration path for arbitrary frameworks. FFI exists (`extern`, `call_c`), but capabilities/refinements do not automatically span C boundaries. | ABI-compatible interop, incremental/dynamic linking, exception/GC integration, and ecosystem libraries. |
| **Browser/WASM/edge-first deployment under tight memory caps** | Native execution depends on address-space reservation, and **Goose/Goosy has no WebAssembly target today** (`docs/design/wasm.md` lines 17 and 217 state this explicitly; it is an unimplemented design proposal, and `goose_spec.md` Appendix B item 15 lists index-based reference representation details as an open TODO). For a future WASM linear-memory target the natural design is fixed partitions plus growth-capacity checks rather than an already-implemented index-handle fallback; wasm32's 4 GB linear-memory limit, lack of guard pages, and inability to return pages after a peak are real constraints any future port must address. | A first-class WASM target (partitioned/capacity-checked stacks, small linear-memory budgets, defined failure semantics, and ecosystem/browser integration) — only after it is actually designed and implemented. |
| **Console/AAA games and streaming engines with strict frame and asset budgets** | Games and graphics prototypes are supported and appear among the samples, but Goosy is not a console-certified engine runtime: it has no streaming asset allocator, hot-reload/plugin model, or frame-budget memory manager. | Engine-grade asset streaming, allocator control, platform certification, tooling, and bounded frame budgets. |
| **Runtime security enforcement, sandboxing, or capability revocation** | `cap` and `uses` describe compile-time authority boundaries and are erased. `provide` is lexical static resolution; there is no runtime capability minting, delegation, revocation, or enforcement. `capkit` is ordinary test-support package data, not a security mechanism. | A runtime capability system/OS sandbox, per-tenant policies, and audit/revocation machinery. |

### Additional "not a platform substitute" boundaries

Goosy is a language and compiler, not a batteries-included application
platform. It is not designed to replace:

- an async networking/service framework (threads and coroutines are language
  primitives, not a poller, scheduler, or RPC stack);
- a database/storage engine or a managed UI/CRUD framework;
- a build/plugin ecosystem with dynamic loading and hot reload;
- a full verification/proof assistant (refinements check compile-time
  constants, not arbitrary runtime predicates or general SMT obligations).

## 3. Things that are supported (do not over-exclude)

The boundaries above are often confused with adjacent features that **are**
supported:

- **Games, graphics, audio, physics, UI samples.** Samples 20–31 and the
  `gfx`/`audio`/`physics`/`ui` packages show viable programs; the limit is
  strict engine/budget/platform certification, not "no games".
- **Systems tools, compilers, CLIs, parsers, simulations, batch data
  processing.** These are strong fits when data lifetime is scope-structured
  and input sizes are controlled or acceptable.
- **Programs with known, bounded growth.** Fixed arrays, limited arrays
  (`T[..N]`), bounded pools, validated input lengths, and explicit checks
  make a program's memory use much more predictable within the existing
  model.
- **FFI-heavy low-level code.** C interop and packages exist; the limitation
  is drop-in compatibility with heap/GC/C++ runtimes, not "no FFI".
- **Contract-oriented modularity.** Goosy's compile-time capabilities,
  interfaces, bundles, and refinements are designed for auditable authority
  boundaries and deterministic test wiring, not runtime policy enforcement.

## 4. What Goosy's capabilities and refinements do and do not mean

| Goosy feature | What it gives you | What it does **not** give you |
|---|---|---|
| `cap` / `uses` | A compile-time declaration/check of external authority requirements visible at API boundaries. | Runtime access control, per-tenant permissions, or resource quotas. |
| `provide` | Lexical static implementation selection with no runtime dispatch or layer state. | Runtime DI containers, dynamic plugin loading, or service discovery. |
| `where` refinements | Named scalar invariants checked on compile-time constants and foldable locals. | Runtime input validation, sandboxing, or SMT-based proof of arbitrary predicates. |
| Effect-polymorphic handles / contextual bounds | Static composition of capability-using function values without runtime dictionaries. | General resource-effect rows, memory budgets, or runtime handler frames. |
| `capkit` | Ordinary fixed-capacity test support for tracing and deterministic mocks. | Production memory accounting, security auditing, or OOM recovery. |

In particular, **Goosy does not promise bounded memory for every program**.
It aims to let you identify, prove, and report when a program is bounded and
under which input/execution conditions — and to keep the default memory model
and zero-runtime-cost guarantees intact. Details and a proposed opt-in
direction are in
[`goosy-memory-bounds-assessment.md`](goosy-memory-bounds-assessment.md).

## 5. Reality of the memory model (why resource guarantees are separate)

Three questions are often conflated:

1. **Structural bound:** how many independent data stacks can the program
   need at once? The compiler computes this statically from lifetime and
   reuse rules; `--stacks` reports it (capped by `GS_MAX_STACKS`, default
   1024; exceeding it is a compile error).
2. **Capacity bound:** how many bytes can each data stack grow to? Fixed and
   limited arrays have compile-time capacities; growable arrays depend on
   input, loops, recursion, and dynamic control flow and usually have no
   proven finite bound.
3. **Resource bound:** how much physical memory can all stacks together
   commit in a given run? This depends on the platform, OS commit policy,
   concurrency, and actual input sizes — not just on source structure.

Goose reserves virtual address space per stack (default 2 GB per stack,
`--stack-reserve`, at most 2^48 bytes) and commits pages on demand. A large
reservation is not a large physical-memory usage, but actual growth still
needs physical pages; when the OS refuses a commit or a guard page is
reached, the program aborts (on Windows the refusal is reported as out of
memory). `trim_memory()` can return unused complete pages after a peak, but
it is not a per-request quota. `GS_STACK_BUDGET` caps the thread count
planned from address space; it is a planning budget, not an enforced
physical-memory limit.

Consequences for domain choice:

- If you need "never exceed N bytes and return an error", Goosy's default
  model is the wrong tool; you need an explicit opt-in bounded mode or a
  different runtime.
- If you need "eligible programs report why their memory is bounded or
  unbounded", a compile-time report is a natural fit and does not require
  changing the memory model (see the assessment).

## 6. Practical fit checklist

Before choosing Goose/Goosy for a project, ask:

- Is the maximum input size known or controllable, and can data lifetime be
  expressed with scopes and flat containers?
- Can when-memory-is-full be an abort/restart boundary, or does the system
  require graceful degradation and per-request isolation?
- Do you rely on heap object graphs, GC, dynamic plugins, reflection, or
  runtime DI? If yes, choose a language/runtime built for those.
- Is security enforced at runtime against untrusted code? Goosy's
  compile-time capabilities are not a sandbox; use OS/process/VM isolation.
- Is the deployment target native 64-bit with virtual address reservation,
  or a tightly capped embedded/WASM environment? If the latter, no WASM or
  embedded fallback target exists today — budget and fixed-partition support
  must be designed, implemented and validated separately rather than assumed.
- Do you need hard real-time deadlines or certified memory bounds? Use a
  real-time/embedded stack.

If the answers mostly fit the first option, Goosy's data-stack model and
compile-time capability contracts provide strong determinism and auditable
authority boundaries at very low runtime cost. If they require the second,
treat Goosy as a prototype/analysis tool or combine it with an outer system
that owns isolation and resource enforcement.

中文版：[`goosy-design-boundaries-zh.md`](goosy-design-boundaries-zh.md).
