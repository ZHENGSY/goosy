# Keeping Goosy in sync with upstream Goose

Goosy is authored and maintained by **Simon Zheng**. It is maintained as a fork of `aardappel/goose` in this repository's
`goosy/` directory. The original, untouched checkout used to create the fork
is `../goose/`. The fork's history started from Goose commit `7c8d016b`
(`Speed up word counting with byte-set masks (#652)`), tagged
`sync/goose-2026-12-30`.

The current synchronized upstream baseline is `56c7baa2`
(`Inline a gpu simd fn where a simd for calls it, in the GPU note`), tagged
`sync/goose-2027-01-01` and merged into `main` by merge commit `75ab509b`.

## Remotes and baseline

```bash
cd goosy
git remote -v
# origin   https://github.com/ZHENGSY/goosy.git
# upstream https://github.com/aardappel/goose.git
git tag --list 'sync/*'
# sync/goose-2026-12-30    (first Goosy baseline, 7c8d016b)
# sync/goose-2027-01-01    (current baseline, 56c7baa2)
```

`sync/goose-YYYY-MM-DD` tags point at the **upstream commit** merged into
Goosy. Keep this tag on both upstream and Goosy's history so future merges and
bisects have a stable reference. Upstream's default branch is `master` (not
`main`).

## Sync procedure (merge upstream into Goosy)

Use a merge commit on `main` rather than rewriting Goosy history; this keeps
the fork's feature history and makes later syncs auditable.

```bash
cd goosy
git status                         # must be clean before syncing (except intentionally ignored files)
git fetch upstream --tags
git switch main

# If upstream/master is already an ancestor, nothing new to merge:
git merge-base --is-ancestor upstream/master HEAD && echo already-current

# Record the upstream commit being merged (annotate the upstream commit,
# matching the existing sync tag convention).
BASE=$(git rev-parse --short upstream/master)
git tag -a "sync/goose-$(date +%F)" -m "Goosy sync point: upstream $BASE" upstream/master

git merge --no-ff upstream/master
# resolve conflicts using the table below, preserving Goosy clauses and hooks

# Rebuild from clean sources and run the Goosy sync verification suite:
python3 tools/sync_check.py --exe build/goosy --build --clean-build --with-blood
# If Blood is not installed, omit --with-blood; optionally also run:
python3 test/run_tests.py --exe build/goosy --nocgen -j 4

git commit -m "Sync Goosy baseline to upstream Goose latest ($BASE)"
git push origin main --tags
```

`tools/sync_check.py` verifies the merge result without touching golden files:
Goosy positive/rejection fixtures, exact rejection markers, roundtrip/format,
package capability fixture, claims JSON + `capaudit.py` smoke checks, Goosy
capability property tests, and (unless skipped) sample checks. `--with-blood`
adds the Blood parity and Blood 0.0.27 example suites.

### If history is kept linear instead

Rebasing rewrites published hashes and requires force-pushing; the merge-commit
flow above is the default recommendation. If rebasing, run the same post-merge
`tools/sync_check.py` before force-pushing.

## Conflict map

Goosy's compiler changes are concentrated in the front end, plus fork-only
packaging/Branding/tree-sitter/package trees. When resolving an upstream merge,
preserve both Goose behavior and Goosy additions:

| File(s) | Goosy additions | Resolution notes |
|---|---|---|
| `src/ast.h` | `TypeExpr::refine`, `SAlias::where/refinebase`, `SCap` (`is_bundle`, `is_interface`, `members`, `ops`), `CapOpDecl`, `CapUse` (`effectvar`), `CapProvide`, `CapAuditCall`, `CapAuditRedirect`, `SFunction` (`caps`, `uses_written`, `provides`, `inheritedprovides`), `Block::provides`, `TypeFn::caps`, `Ast::capdecls`/`capaudit*`, multi-segment `SplitName` | Keep all metadata fields and destructor/DropSince handling; capability/refinement data must stay front-end metadata only. Recheck `DeclMark`/AST reset and clone/dump coverage when upstream adds node fields. |
| `src/parser.h` | Multi-segment `ParseQualifiedName`/`ParseDeclName` (`app::Clock::now`), `AtCapDecl`/`AtUses`/`AtProvide`, `ParseUsesList`/`ParseUsesClause` (`uses_written`), `ParseProvideBindings`, `ParseLocalProvideBlock`, capability bundle/interface declarations, `TypeFn` `uses`, function `uses`/`provide` clauses, coroutine resume propagation, extern `provide` rejection | Keep Goosy header `provide Cap = Impl` before `uses` before result types; local `provide { ... } { ... }` blocks stay braced; recheck contextual identifiers, statement parsing (`provide { ... } { ... }`), and new declaration forms added upstream. |
| `src/resolve.h` | `ResolveGoosyDecls`, refinement predicate validation/bounds/diagnostics, alias-chain linking, capability bundle flattening/normalization/cycles, provide conformance, default implementation checks, refinement contracts, effect parameters in `uses`, local-provide validation | Preserve validation order: validate predicates and caps, link chains, print deterministic sorted errors. Recheck new type-resolution paths and `LookupFunctions` namespace behavior. |
| `src/goosy.h` | `RVal`, `GoosyValidateRefinement`, `GoosyEvalValue`/`GoosyEvalRefinement`, `GoosyBaseBounds`, predicate analysis, `GoosyEditDistance`, `GoosyCapSuggestion` | Self-contained; keep included from `src/main.cpp` after `ast.h` and before `dump.h`/`parser.h`. |
| `src/typecheck.h` | `TypeCheck::localprovides`, test `TypeEq` comparison of `TY_FN` capabilities | Keep alongside upstream typechecker fields; check new snapshots/scopes don't drop local provide state. |
| `src/typecheck_calls.h` | `GoosyCurrentFn`, `GoosySpecForFn`, `GoosyCollectBlockCaps`, `GoosyCollectFnCaps`, `GoosyCheckGenericFnBounds`, `GoosyHasCap`, `GoosyProvidedImpl`, `GoosyCheckCallCaps`, `GoosyRedirectProvidedCall`, capability audit recording | Reapply hooks after overload/dispatch resolution chooses a callee and before specialization/dispatch; pass `MatchInfo::fnvals` for effect polymorphism; check all new call paths upstream adds. |
| `src/typecheck_builtins.h` | `thread_spawn` capability check (`GoosyCheckCallCaps` on worker) | Preserve spawn-site check; audit any new builtin path that invokes function values/capability operations. |
| `src/typecheck_flow.h` | `CheckBlockVal` pushes/restores local `provide` scope; `DeclareLocalFn` records `inheritedprovides` | Ensure nested functions inherit local provide and outer scope restores after block; recheck flow snapshots. |
| `src/typecheck_exprs.h` | `GoosyCheckRefinement` hook in `MustFit` (constant/local constant evaluation) | Keep at every value-fit success site; if upstream adds another fit path, call it there too. |
| `src/claims.h` | Text `uses decl`/`uses`/`provide`/`cap call`/`cap op`, JSON `uses`/`usesDeclared`/`provides`/`capabilityCalls`/`capabilityRedirects`, top-level `capabilities` catalog | Claim text/JSON additions must remain optional for functions without capability metadata; recheck upstream claims schema/JSON changes and `--claims-since` compatibility. |
| `src/dump.h` | Dump/parse forms for `cap`/bundle/interface, `Block` local provide, `TypeFn` uses, alias `where`, function `uses`/`provide` | Keep deterministic formatting; roundtrip fixtures are the guardrail. |
| `src/clone.h`, `src/optimize.h`, `src/codegen_nodes.h`, `src/typecheck_nodes.h` | `CapDecl` clone/traversal/codegen stubs, `Block::provides` clone/Cp1, `TypeFn` detail copy, `AliasDecl` where dump | Add analogous stubs if upstream adds traversal/node-kind/switch entry points; Goosy constructs produce no runtime code. |
| `src/format.h`, `src/lsp.h`, `src/lsp_workspace.h`, `src/main.cpp` | Fork `goosy` naming/usage strings, include order (`goosy.h`), CLI/help/LSP/format handling | Preserve `goosy` naming and Goosy include order while incorporating new upstream options/handlers; recheck new syntax in formatter/LSP. |
| `CMakeLists.txt`, `.github/`, `scripts/`, `bench/`, `vscode/` | Fork executable name `goosy`, CI/release/benchmark/vscode naming changes | Keep runtime/build behavior compatible with upstream; preserve fork artifact name and paths. |
| `tree-sitter/` | Goosy grammar additions (`cap`/`uses`/`provide`/`where`, chained `::` qualified names), queries, `test/corpus/goosy.txt` | Merge upstream grammar updates carefully; keep Goosy corpus passing. |
| `packages/`, `tools/`, `docs/goosy*.md`, `docs/tutorial-capabilities-*.md`, `samples/36–51`, `test/**/goosy_*`, `test/expected/goosy_*`, `test/packages/pkg_capmod.goose` | Fork-only packages (`capkit`, `logic`, `prob`, `gui`), audit/property/sync tools, Goosy docs/blogs/samples/fixtures | Upstream normally does not touch these; preserve them and keep docs/tests synced. Do not let a merge overwrite them. |
| `README.md`, `README.zh-CN.md` | Fork front page, bilingual docs, Goosy PR intent | Keep Goosy presentation; incorporate upstream documentation changes in their own files where applicable. |

Goosy normally inherits `stdlib/`, runtime C support and core memory-model
changes from upstream unchanged. If an upstream merge touches those, resolve
by taking upstream behavior unless a fork-only package/tool requires an
explicit, tested extension.

## Verified sync result (2027-01-01)

The current tree was verified after merging upstream `56c7baa2` (merge commit
`75ab509b`) and rebuilding the compiler:

- `tools/sync_check.py --exe build/goosy --skip-samples`:
  - all Goosy positive fixtures pass (thread fixture JIT skipped, native path
    covered separately);
  - all rejection fixtures fail with exact `// error:` markers;
  - package capability fixture (`test/packages/pkg_capmod.goose`) passes;
  - roundtrip/format checks pass;
  - claims JSON + `capaudit.py` snapshot/graph/unused/explain/interface-hash
    smoke checks pass;
  - `tools/cap_props.py` 10/10 pass.
- `python3 samples/run_samples.py --exe build/goosy --nocgen -j 8`:
  all samples pass.
- `test/blood-parity/run.sh` 18/18 and `test/blood-examples/run.sh` 10/10
  (with Blood toolchain installed).

Repeat `python3 tools/sync_check.py --exe build/goosy --build --clean-build
--with-blood` after every upstream merge (omit `--with-blood` where Blood is
not installed).

## Practical guidelines

1. **Keep Goosy code isolated.** Prefer helpers in `src/goosy.h` or small
   marked blocks in existing files; avoid refactoring unrelated Goose code.
2. **Commit logical units** (capabilities, refinements, interfaces, tooling,
   tests, docs) so later cherry-picks/rebases stay possible.
3. **Never change runtime layout for compile-time features.** Capability and
   refinement metadata must not alter generated C structs, ABI signatures or
   runtime helpers.
4. **Update tests/docs with each sync.** A new upstream parser/typechecker
   path can bypass a Goosy hook; run `tools/sync_check.py` as the guardrail.
5. **Tag every sync point** `sync/goose-YYYY-MM-DD` on the upstream commit and
   keep it reachable in the merge history.
6. **Rebuild from clean after merges.** Incremental artifacts can hide stale
   header/hook issues; use `--clean-build` in `tools/sync_check.py`.
