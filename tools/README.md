# Goosy tools

Small external tools/libraries that complement compiler output without adding
language syntax or changing generated code.

## `capaudit.py`

An external capability-surface snapshot/diff library and CLI over
`goosy check --claims-json` output.

```bash
cd goosy
./build/goosy check --claims-json samples/46_goosy_capability_patterns.goose > after.json
python3 tools/capaudit.py snapshot after.json --out surface.json
python3 tools/capaudit.py diff before.json after.json
python3 tools/capaudit.py diff before.json after.json --json
python3 tools/capaudit.py graph after.json
python3 tools/capaudit.py graph after.json --dot
python3 tools/capaudit.py unused after.json
python3 tools/capaudit.py explain after.json wider
python3 tools/capaudit.py interface-hash after.json
```

Capabilities in the claims JSON (from `cap` declarations, interfaces, bundles
and refinement contracts) also carry stable `interface-hash` values so
external tools can detect interface evolution.

`snapshot` normalizes each function/module capability surface (`uses`,
optional `usesDeclared`, `provides`, `capabilityCalls`,
`capabilityRedirects`) and includes capability declarations. `diff` reports
added/removed functions, module surfaces, capability entries, and interface
hashes. `graph` emits function/capability/implementation dependency edges
(text, JSON, or Graphviz DOT); `unused` reports declared capabilities with no
direct call/redirect (conservative warnings); `explain` shows declared vs
expanded uses, calls, redirects, and a provenance path. This is an
external/library-level prototype, not a new `goosy` subcommand.

## `sync_check.py`

Post-upstream-merge verification for Goosy: optional configure/build
(`--build`, `--clean-build`), all Goosy positive/rejection fixtures and exact
markers, roundtrip/format, package capability fixture, claims JSON +
`capaudit.py` smoke checks, `cap_props.py`, and sample checks (optionally
Blood suites with `--with-blood`). See `docs/goosy-sync.md` for the full sync
procedure and conflict map.

```bash
cd goosy
python3 tools/sync_check.py --exe build/goosy --build --clean-build --with-blood
```

## `cap_props.py`

Property/composition test runner using only the existing compiler and Goosy
syntax: monotonicity/availability, lexical provision boundary, bundle
normalization equivalence, generic forwarding (pure and effectful),
erasure equivalence, coroutine/thread capability checks, and namespaced
capabilities. Run with:

```bash
cd goosy
python3 tools/cap_props.py --exe build/goosy
```
