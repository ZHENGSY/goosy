# logic

An ordinary Goose package: a fixed-capacity binary-relation engine with
fact storage, queries, neighbour enumeration, and fixed-point transitive
closure. It demonstrates logic/Datalog-style semantics as a host-language
package rather than new compiler syntax.

- `clear`, `add`, `has`, `count`, `capacity`
- `transitive_closure` — derives all transitive pairs in place (deduplicated)
- `neighbours(start, out)` — append outgoing neighbours

The relation is bounded at 128 pairs and uses only fixed arrays (no heap, no
GC). See `samples/49_goosy_logic_package.goose`.
