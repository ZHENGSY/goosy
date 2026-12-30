# Keeping Goosy in sync with upstream Goose

Goosy is authored and maintained by **Simon Zheng**. It is maintained as a fork of `aardappel/goose` in this repository's
`goosy/` directory. The original, untouched checkout used to create the fork
is `../goose/`. The fork's history starts from Goose commit `7c8d016b`
(`Speed up word counting with byte-set masks (#652)`), tagged locally as
`sync/goose-2026-12-30`.

## Remotes and baseline

```bash
cd goosy
git remote -v
# origin   <your Goosy repository>       (configure when published)
# upstream https://github.com/aardappel/goose.git
git tag --list 'sync/*'
# sync/goose-2026-12-30
```

`sync/goose-2026-12-30` marks the upstream baseline the Goosy extensions were
written against. Keep tags like `sync/goose-YYYY-MM-DD` whenever a sync point
is recorded so conflict resolution has a stable reference.

## Sync procedure (merge upstream into Goosy)

Use a merge commit on `main` rather than rewriting Goosy history; this keeps
the fork's linear feature history and makes later syncs easier to audit.

```bash
cd goosy
git fetch upstream --tags
git switch main
git status                         # must be clean before syncing

# Optional: record the exact upstream commit being merged.
BASE=$(git rev-parse --short upstream/main)
git tag -a "sync/goose-$(date +%F)" -m "Goosy sync point: upstream $BASE"

git merge --no-ff upstream/main
# resolve conflicts, build, test, commit the merge
```

If the fork is published with `origin`, push both branches and tags:

```bash
git push origin main --tags
```

### If the history is kept linear instead

Some maintainers prefer rebasing Goosy commits on upstream. With a single
feature series this is also workable:

```bash
git fetch upstream --tags
git switch -c sync/upstream-goose main
git rebase upstream/main
# resolve each Goosy commit, then fast-forward main to the result
```

Rebasing rewrites Goosy commit hashes and requires force-pushing any published
branch, so the merge-commit flow is the default recommendation.

## Conflict map

Goosy changes are intentionally concentrated in the front end. When resolving
an upstream merge, expect conflicts in these files and preserve both Goose
behavior and Goosy clauses:

| File | Goosy additions | Resolution notes |
|---|---|---|
| `src/ast.h` | `TypeExpr::refine`, `SAlias::where/refinebase`, `SCap`/`CapUse`/`CapProvide`, `CapDecl`, capability fields on `SFunction`, `Namespace::capmap`, `Ast::capdecls`, `DeclMark.caps` | Keep new AST fields and destructor/DropSince handling alongside upstream additions. Capability fields must remain metadata only. |
| `src/parser.h` | `AtCapDecl`, `AtUses`, `AtProvide`, `ParseUsesClause`, `ParseProvideClause`, top-level `cap`, alias `where`, function `uses`/`provide`, coro resume propagation, extern rejection | Keep Goosy clauses after return/yield/resume types and before `requires`/`ensures`. Recheck contextual identifier behavior if upstream adds tokens or declaration forms. |
| `src/resolve.h` | `ResolveGoosyDecls`, alias refinement propagation, call at end of `ResolveTypeNames` | Preserve Goosy validation order: validate predicates and capability names, link refinement chains, then report errors sorted as Goose does. |
| `src/goosy.h` | Refinement predicate validator/evaluator (`GoosyValidateRefinement`, `GoosyEvalRefinement`, `RVal`) | Self-contained; keep included from `src/main.cpp` before files that use it. |
| `src/typecheck_calls.h` | `GoosyCurrentFn`, `GoosyHasCap`, `GoosyProvidedImpl`, `GoosyCheckCallCaps`, `GoosyRedirectProvidedCall`; hooks in `CheckNamedCall`, `ResolveCall`, `TryDispatch` | Reapply hooks after call resolution chooses a callee and before specialization/dispatch. Check new call paths added upstream. |
| `src/typecheck_exprs.h` | `GoosyCheckRefinement`; hook in `MustFit` | Keep refinement check at every `MustFit` success site; if upstream adds another value-fit path, call it there too. |
| `src/dump.h` | Dump/parse forms for `cap`, alias `where`, function `uses`/`provide` | Roundtrip is tested by the suite; keep formatting deterministic. |
| `src/clone.h`, `src/optimize.h`, `src/codegen_nodes.h`, `src/typecheck_nodes.h` | `CapDecl` traversal/codegen stubs; `AliasDecl` dump `where` | Add analogous stubs if upstream introduces new traversal entry points or switches on `NodeKind`. |
| `src/main.cpp` | `#include "goosy.h"` | Keep early in the header include order. |

Goosy does not modify `stdlib/`, samples, the runtime C support, or the
build configuration. If an upstream merge touches those, Goosy changes should
not conflict there.

## Post-merge verification

Run from `goosy/`:

```bash
cmake -B build -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build build

./build/goosy run test/typing/goosy_capabilities.goose
./build/goosy run test/typing/goosy_refinements.goose
./build/goosy run test/typing/goosy_explicit_handles.goose
./build/goosy --roundtrip --check test/typing/goosy_capabilities.goose >/dev/null
./build/goosy format --verify test/typing/goosy_*.goose test/errors_tc/goosy_*.goose

# Full front-end and runtime regression suite (may be slow):
python3 test/run_tests.py --exe build/goosy --nocgen -j 4
# Without --nocgen also builds and runs generated C and checks all samples.
```

The Goosy rejection fixtures under `test/errors/` and `test/errors_tc/`
should still fail with their exact `// error:` markers.

## Practical guidelines

1. **Keep Goosy code isolated.** Prefer helpers in `src/goosy.h` or small
   Goosy blocks in existing files; avoid refactoring unrelated Goose code in
   feature commits.
2. **Commit in logical units** (P0, P1, P2/P3, tests, docs) so a future rebase
   or cherry-pick can reorder them easily.
3. **Never change runtime layout for compile-time features.** `TypeExpr::refine`
   and capability vectors are metadata only; do not add fields to generated C
   structs, ABI signatures, or runtime helpers.
4. **Update tests and docs with each sync.** A new upstream parser/typechecker
   path may bypass a Goosy hook; the fixtures are the guardrail.
5. **Tag every sync point** (`sync/goose-YYYY-MM-DD`) before merging and keep
   the tag on the first-parent history so the next sync can diff cleanly.
