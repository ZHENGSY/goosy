# Running Goose on WebAssembly

<details>
<summary>Table of contents</summary>

- [1. The problem](#1-the-problem)
- [2. What every option needs: growth checks](#2-what-every-option-needs-growth-checks)
- [3. Fixed partitions](#3-fixed-partitions)
- [4. Relocating stacks](#4-relocating-stacks)
- [5. Options that do not work today](#5-options-that-do-not-work-today)
- [6. Where relocation's changes fall](#6-where-relocations-changes-fall)
- [7. Wasm costs outside the data stacks](#7-wasm-costs-outside-the-data-stacks)
- [Recommendation](#recommendation)

</details>

Goose has no WebAssembly target. The spec says that platforms without
address-space reservation fall back to index-based references and
bounds-checked growth ([§10.4](../goose_spec.md#104-runtime-environment)), and
leaves the details open (open item 15 of its Appendix B). This note proposes
how to fill them in. Its cost figures are estimates, not measurements.

## 1. The problem

Each data stack is a region of reserved address space, committed as it is
touched ([spec §1.2](../goose_spec.md#12-memory-model),
[§10.4](../goose_spec.md#104-runtime-environment),
[implementation §7](../implementation.md#7-the-runtime)). Growth is a
pointer bump with no capacity check, and a guard gap past each region turns
an overrun into an abort. References into a stack are plain addresses and
stay valid across growth because a stack's base never moves, a property the
language is built around ([tutorial](../tutorial.md#nothing-moves-so-references-survive-growth)).

WebAssembly has none of this. A module's linear memory grows only at its end,
has no unmapped pages inside it, and in wasm32 holds at most 4 GB. A port that
gives each of a few stacks a small fixed size works, but only toy programs
fit.

## 2. What every option needs: growth checks

Linear memory has no guard pages, so a region that overruns writes into the
next one. Every approach therefore checks growth, `if (lim - top < n)`,
including a port that keeps fixed regions. The options differ in what a
failed check does: abort, or move the stack. Only moving forces a different
pointer representation.

The checks go wherever a stack's top moves up:

* pushes, appends and `resize` (`EmitPush`, `EmitAppend`);
* in-place construction: `str()`, `to_bytes()`, `print`'s rendering, a
  length prefix reserved and patched afterwards (`OpenRzDest`,
  `EmitReprefix`, `EmitSlidePrefix`, varint prefixes), frame objects, the
  `_er` twins, the generated walkers;
* the runtime: `gs_bld_append` in `goose.h`, and the helpers that write at
  a top with no bound, such as `gs_fmt_i64(top, v)` (up to 20 bytes). Each of
  these needs a reservation first: a worst case for a scalar, a check per
  chunk when rendering a nested value.

The top caches ([implementation §6.10](../implementation.md#610-loop-invariant-views-and-stack-top-caching))
become (top, limit) pairs, synchronized at the same points. A loop with a
known trip count can reserve once before it.

## 3. Fixed partitions

Each stack gets a fixed slice of linear memory, and a failed check aborts
with the overrun message native builds give. This is mostly configuration of
the existing runtime: `GS_STACK_RESERVE` is the linear memory divided by the
region count, and `GS_STACK_BUDGET` is the linear memory, which the runtime
already uses to cap `hardware_threads()`.

* **RAM.** On 64-bit desktop engines, linear memory that is grown but never
  touched is generally not backed by RAM (Windows charges commit for it), so
  growing to the maximum at startup wastes address space, not memory.
  Browsers may refuse a large memory on small devices, and Wasm cannot give
  pages back after a peak (there is no `memory.discard`).
* **Capacity.** The real limit is each stack's size. Programs need few
  regions: `--stacks` reports 5 for `samples/14_bst`, 6 for
  `12_huffman`, 11 for `18_json` (9 stacks and 2 globals' stacks), and 10
  for `23_mandelbrot_threads` plus 2 per worker. 4 GB over 10 regions is
  400 MB per stack. Workers multiply the count.
* **Sizing from a profile.** The high-water mark of each stack index in a
  representative run could be used to give the partitions different sizes.
  On Windows the fault handler commits on demand and so can report each
  region's depth (its commit mark). macOS and Linux would need explicit
  instrumentation to track the highest top across stack rewinds.
  `GS_STACK_STATS` reports only counts today. Stack numbering is
  specific to one build, and a profile fits only the input it came from,
  while the inputs that overflow are the large ones.
* **The open end.** The partition at the end of linear memory can keep
  growing with `memory.grow`. If the stack most likely to hold the
  program's large resizable is placed there, the common case (one big
  growing array) is limited only by the memory's own maximum.
* **wasm64** removes the 4 GB address limit in principle, but browsers still cap
  memory64 (V8 at 16 GB), and each access needs an explicit bounds check.
  wasmtime can reserve much more and commit it lazily. Fixed partitions under
  wasm64 therefore work much like the native model and are a practical choice
  for WASI and server-side targets.

## 4. Relocating stacks

Each stack is a heap block that moves to a block twice its size when a
growth check fails. Since a stack can move, a reference cannot hold an
address: it holds a handle.

* **Encoding.** A handle is one `u64`: the stack's id in the high bits and the
  offset in the low bits. A handle with id 0 holds a plain address, for
  static data, C memory and clang's shadow stack (where address-taken fixed
  locals live). Its base table entry is 0. References stay 8 bytes, so every
  layout stays the same as on the 64-bit hosts the C backend targets
  (implementation §6.1). The base table belongs to the thread program, like
  `gs_stks`, and also covers the globals' dedicated stacks.
* **Arithmetic is unchanged.** `base + i * size`, field offsets, the
  cursors that walk variable-size fields (`FieldPtr`), differences within a
  stack and a pool's range test all work on the integer. Only loads, stores
  and the `mem*` calls decode a handle; in wasm32 the decode is
  `bases[h >> 32] + (uint32_t)h`.
* **Relative references and pools need no change.** They are offsets within
  one stack, and a stack moves as a whole.
* **Decodes can be hoisted.** A decoded pointer stays valid until its stack
  grows. A decode can be hoisted over an extent with no growth of that stack
  and no call that can reach it, and top caching already computes those
  extents (`SyncReach`, `PlanTopCaches`). Array loops through hoisted views
  (`AddView`) then run as they do natively. The cost falls on pointer chasing
  (a decode per hop through a `T&`) and on pushes, whose check fixed
  partitions need too. The estimated time is 1.1 to 1.5 times that under
  fixed partitions, worst on tree and list code. The doubling amortizes the
  copying on relocation. Counting the old and new blocks and fragmentation,
  peak memory is up to two to three times the live data.
* **Threads.** Each thread program has its own base table, thread-local. A
  spawn copies flat images, so no handle crosses threads.

## 5. Options that do not work today

* **Multi-memory.** A memory per stack would keep offsets stable across
  `memory.grow`, but a load names its memory as an immediate. Stacks are
  chosen at run time (`gs_sp + k`, a fat reference's `stk`), and C cannot
  target several memories.
* **The memory-control proposal** (`memory.discard`, protect, map) would bring
  back reserve, commit and guard pages, and with them the native model. It
  has not shipped.
* **GC arrays** cannot grow, so they relocate as heap blocks would, and C
  cannot reach them.
* **A Wasm dialect that forbids references across growth** breaks the
  property the language is built around.

## 6. Where relocation's changes fall

In order of risk, not size:

1. **In-place construction while the same stack grows** (the list in §2).
   Natively, a held pointer to a slot's start or to a prefix still to be
   patched survives growth. Under relocation it must be a handle, or be
   derived again after the growth.
2. **The assumption that the base never moves.** View hoisting relies on it
   (its safety argument is that growth writes only the length), and so do
   the top caches, reference aliases (`refalias`) and `let first .=
   v.push(...)`. Little code depends on this assumption, but that code holds
   most of the potential bugs. The rule that contains them is to use handles
   everywhere, and decoded pointers only over extents that the sync analysis
   proves.
3. **The C boundary**: the runtime, `extern fn`s, the blessed packages and
   `goose.h`. The C ABI can stay on plain pointers. Slices and references are
   decoded at the call, since a C callee can grow a Goose stack only through
   a builder. A builder parameter gets a staging stack whose contents are
   appended after the call returns. Packages then recompile unchanged, with
   `gs_bld_append` gaining its capacity check.
4. **The way codegen writes memory accesses**, which is mechanical work to
   change. Codegen has on the order of a few hundred places that emit a
   dereference, a `->`, a `mem*` call or a stack's `top`, mostly through
   `LoadLoc`, `IndexLoc`, `DerefLoc`, `PointeeLv` and `VarLoc`. The lane
   lowering of `simd for` (`src/codegen_spmd.h`) writes its loads, stores and
   gathers itself.
5. **Unchanged**: the parser, the typechecker, the optimizer, BCE apart from
   view hoisting, and the standard library, which is Goose source the same
   codegen compiles. The library's only contact with C is its externs, which
   take scalars and references to them (`math`, the wide arithmetic and
   `float_text` of `std`), slices (`find_any` and `find_pair`) and
   builders (`os`).

## 7. Wasm costs outside the data stacks

* **Native call stack overflow.** The runtime reports it as a runtime error
  (implementation §7). Wasm has no vectored handler or `sigaltstack`, so the
  engine traps instead. Clang's shadow stack (64 KB by default) overflows
  silently unless checked (`-z stack-size`, Emscripten's
  `STACK_OVERFLOW_CHECK`).
* **The OS layer** (`runtime_os.h`) maps onto WASI or Emscripten.
* **Threads** need shared memory, which browsers give only to
  cross-origin-isolated pages. Without it a `par for` can run its chunks in
  order on the calling thread, as it does under TinyCC.
* **Lanes.** `simd for` compiles to clang's vector extensions
  ([implementation §6.16](../implementation.md#616-par-for-and-simd-for)),
  which clang also has for wasm's 128-bit SIMD. Versions picked at run time
  do not apply: a module that uses an instruction the engine lacks does not
  load.

## Recommendation

1. Add the growth checks of §2 as a configuration of their own. Native
   builds can run with them, so the existing test suite covers them. Fixed
   partitions are then only a matter of configuration, and they make a
   working port for programs whose stacks fit.
2. If that is not enough, add relocation as a native configuration first:
   stacks in heap blocks that move on growth. Give it a stress setting that
   moves a stack on every growth, so the test suite exposes every stale
   decoded pointer, and use the benchmark suite to measure the cost. Only
   then bring in a Wasm toolchain.

## Technical reference (2027-01-02 study)

This appendix records a later feasibility and prior-art study so future work
does not re-derive it. It is reference material, not a new commitment. The
original cost figures above remain estimates, not measurements.

### Current Goosy state

- Goosy has **no WebAssembly target and no HTML/JS scaffold generator**.
  `src/main.cpp` exposes C compilers (`msvc`, `clang-cl`, `clang`, `gcc`,
  `ftlc`, `cc`), C emission, JIT, and native builds only. WebAssembly appears
  in docs, not in compiler/runtime code or a `goosy build --target web` path.
- A trivial `goosy -o hello.c` emits about 132 KB of C; `--emit-runtime`
  emits about 303 KB of `runtime.c` (source sizes, not binary sizes). Plain
  `clang --target=wasm32-unknown-unknown` fails without a WASI/Emscripten
  sysroot, so the C route needs a target sysroot and runtime/OS port, not
  only a target flag.
- This matches [`goosy-design-boundaries.md`](../goosy-design-boundaries.md):
  browser/WASM/edge deployment under tight caps is not a current design
  target; optional backends remain P3 behind a stable Core IR/lowering
  boundary in [`goosy-compiler-tech-selection.md`](../goosy-compiler-tech-selection.md).

### Why MoonBit outputs small WebAssembly

Status caveat: as of 2027-01-02 MoonBit's official state was the **1.0 RC**
(2026-11-26); full 1.0 was targeted for 2027-02-18. Re-check release notes
after that date before treating details as final.

Verified factors from official material:

- **Whole-program link and dead-code elimination.** Per-package compilation
  goes AST -> typed AST -> Core IR; the linker links package Core IRs,
  inlines/DCEs, monomorphizes generics, and lowers to a lower-level IR before
  backend emission.
- **Self-contained target backends.** The official LLVM-backend description
  says the WASM, JS, and C backends lower/emit directly from that lower IR;
  LLVM is a separate backend path (converting to LLVM IR, optimizing, and
  linking with a prebuilt runtime), not the reason WASM is small.
- **Tiny runtime and host integration.** `wasm` (linear memory) uses
  compiler-generated reference counting (Perceus) and a small runtime;
  `wasm-gc` delegates object/array storage to the host GC and can use
  `wasm:js-string` string builtins and host imports (`console.log`). Most
  core packages are not linked unless used; only the prelude is implicit.
- **Explicit target/strip configuration.** `wasm`, `wasm-gc`, `js`, `native`,
  and `llvm` are separate targets; `moon build` supports stripping. JS glue
  is often a handwritten or template `index.html`/`main.mjs`; `moon build`
  does not universally generate a full app scaffold.
- **Size figures are workload-specific.** Published examples include a 253 B
  Fibonacci wasm (2023), a 182 B wasm-gc snippet using JS-string builtins
  (117 B after `wasm-opt -Oz`, 2024), and 27 KB vs 100 KB Rust for a
  component-model HTTP hello (2024). Debug/backtrace metadata and constant
  tables can inflate programs (a 2026 issue measured ~6.3 KB vs ~13.3 KB for
  equivalent constant tables); wasm32 is capped at 4 GB and no wasm64 target
  exists. Do not treat the byte examples as universal guarantees.

Useful ideas for Goosy: whole-program DCE/monomorphization discipline, small
self-contained target emitters, separating host imports from core semantics,
explicit target/strip configuration, and a simple JS loader/template contract.

Do **not** copy for the core: Wasm-GC/host GC, Perceus/refcounting (Goosy has
no heap/RC), JS-string as Goosy's core string representation (would change
linear-memory layout and C FFI), a large stdlib/async runtime, or
wasm-gc branding.

Sources: https://www.moonbitlang.com/blog/moonbit-1-0-rc ;
https://www.moonbitlang.com/blog/llvm-backend ;
https://www.moonbitlang.com/blog/moonbit-multiple-targets ;
https://www.moonbitlang.com/blog/first-announce ;
https://www.moonbitlang.com/blog/js-string-builtins ;
https://docs.moonbitlang.com/en/latest/toolchain/moon/commands.html ;
https://docs.moonbitlang.com/en/latest/toolchain/moon/package.html ;
https://github.com/moonbitlang/moonbit-docs/issues/1404 .

### How Blood does it

There are two unrelated projects named Blood; do not conflate them.

- **`anomalyco/blood`** (the compiler Goosy's local Blood 0.0.27 comparison
  runs use): a self-hosted compiler that targets both native and WebAssembly
  (`wasm32-unknown-unknown`, `wasm32-wasip1`; aliases `wasm32`/`wasi`). Its
  pipeline lowers through its own IRs to **LLVM IR**, then builds with
  Clang/LLVM and links with `wasm-ld` (`--lto-O3`/`-Oz` supported). It uses a
  **freestanding WASM runtime**, SIMD128, one thread currently, no Wasm EH,
  and a compile-time ownership model with **no GC**. LLVM supplies
  optimization, target lowering, SIMD/LTO/size flags, and object emission;
  Blood supplies ownership checking, IR, ABI/runtime rules, and the small
  freestanding runtime. Its 2026-12 benchmark of six real workloads reports
  140–228 KB raw (52–70 KB gzip) for Blood vs 175–255 KB raw for Rust-like
  baselines (~25–27% smaller gzip) — real workloads, not MoonBit-style
  hundreds-of-bytes demos.
  Sources: https://github.com/anomalyco/blood ;
  https://github.com/anomalyco/blood/blob/dev/docs/targets.md ;
  https://github.com/anomalyco/blood/blob/dev/compiler/llvm/AGENTS.md ;
  https://github.com/anomalyco/blood/blob/dev/docs/guide/ffi.md ;
  https://github.com/anomalyco/blood/blob/dev/bench/wasm/README.md .
- **`jkindrix/blood`**: the older research compiler (generational references,
  linear/affine types, effects, multiple dispatch). It lowers MIR to **LLVM 18
  IR via `inkwell`** for native code; no WASM target or WebAssembly files were
  found. It is native-only in its current docs/tree.
  Sources: https://github.com/jkindrix/blood ;
  https://github.com/jkindrix/blood/blob/main/docs/internal/COMPILER_ARCHITECTURE.md .

The main lesson for Goosy is that LLVM does not fix Goosy's WASM problem by
itself: Blood can use LLVM because its runtime/ownership model maps to
freestanding linear memory. Goosy's data-stack reservation/guard-page model
still needs the growth-check or relocation work above.

### Can Goosy generate small WASM itself?

Yes in principle, but not by a target flag alone and not soon at MoonBit's
demo sizes:

- **C -> Clang/LLVM -> wasm32 (WASI/Emscripten)** is the shortest realistic
  path. Reuse the C backend and LLVM's optimizer/`-Oz`/LTO/`--gc-sections`;
  add growth checks/fixed partitions, port `runtime_os.h`, provide a minimal
  host-import/JS loader (and refresh typed-array views after
  `memory.grow`), and restrict an initial profile (no threads or sequential
  `par for`, minimal OS/stdio, optional SIMD128). Expect kilobyte-to-tens-of-
  kilobytes sizes for nontrivial programs; a tiny runtime/host-import hello
  could be smaller, but Goosy's string/print/data-stack semantics make
  hundreds-of-bytes output unlikely without aggressive host integration.
- **Direct WASM backend from Core IR** could later produce smaller and more
  controlled modules (whole-program DCE, no C compiler dependency, tiny
  runtime, custom host imports), and WASM is simpler to emit than a native
  machine backend. But it depends on the Core IR execution hub, reduced
  growth-check/relocation work, and a new backend/JS glue contract; current
  roadmap defers self-built backends to P3.
- **Subset/interpreter-in-JS prototypes** are fine for a playground, but must
  not be advertised as full Goosy WASM semantics.

### Suggested staged checkpoints (if pursued)

- **M-WASM-0 (native prerequisite):** growth checks as an opt-in native
  configuration + fixed-partition configuration; run the existing test suite.
- **M-WASM-1 (experimental C-to-wasm proof):** port minimal runtime/OS to
  WASI or explicit host imports; build generated C with Clang/LLVM; support a
  documented program profile; ship a simple `index.html` + loader template;
  record measured sizes for defined workloads and unsupported features.
- **Later:** relocation/handle mode, threads with shared-memory/COOP-COEP or
  worker design, richer stdlib/OS, wasm64/WASI server exploration, and only
  then consider a direct Core-IR-to-WASM backend.

Do not copy Wasm-GC/GC/refcounting, JS-string core representation, large
runtime/stdlib, or unverified hundred-byte-size expectations into Goosy;
these conflict with the no-heap data-stack model and C baseline.
