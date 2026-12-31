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
```

The snapshot normalizes each function's expanded `uses`, `provides`,
`capabilityCalls`, and `capabilityRedirects`. `diff` reports added/removed
functions and added/removed capability entries, which makes capability-boundary
changes visible even when the program still compiles. It is intentionally an
external/library-level prototype, not a new `goosy` subcommand.
