# validate

`validate` is an ordinary Goose package of small runtime validation helpers
for crossing into Goosy scalar refinement aliases. It adds no compiler syntax
or runtime checks: each helper validates untrusted input with ordinary code
and only then returns the refined alias through the trailing `bool` convention.

```goose
import validate from "../packages/validate";
```

## Refinements

All names live in the `validate` namespace:

- `validate::Port` — `u32 where self > 0 && self < 65536`
- `validate::Percent` — `u8 where self <= 100`
- `validate::Positive` — `i64 where self > 0`

## API

Every domain has a runtime predicate, a trusted numeric conversion, and a
whole-string decimal parser:

- `is_port(value: u32) -> bool`
- `accept_port(value: u32) -> Port, bool`
- `parse_port(text: const u8[:]) -> Port, bool`
- `is_percent(value: u8) -> bool`
- `accept_percent(value: u8) -> Percent, bool`
- `parse_percent(text: const u8[:]) -> Percent, bool`
- `is_positive(value: i64) -> bool`
- `accept_positive(value: i64) -> Positive, bool`
- `parse_positive(text: const u8[:]) -> Positive, bool`

On success the pair is `(refined value, true)`. On failure it is
`(default<T>(), false)`, where the default is the base scalar's zero; callers
must check the trailing `bool` before using the value. Parsers accept only
whole decimal strings (no surrounding whitespace); `parse_port` and
`parse_percent` use `parse_uint`, while `parse_positive` uses `parse_int`.

## Trust boundary pattern

Goosy `where` predicates are checked at compile time on constants and
constant-foldable immutable values. Runtime values, mutable variables, call
results, and capability implementation returns are accepted as a refined
alias without a runtime trap; the refined alias has the base scalar's layout
and identity. Validation is therefore a convention at the trust boundary:

```goose
var raw: u32 = 8080;                  // untrusted runtime input
let port, ok = validate::accept_port(raw);
if ok {
    use_port(port);                   // refined alias, validated by contract
}
```

`accept_*` is the trusted step: call it only after the corresponding
predicate passed (it checks again itself), and do not assign or return an
unchecked runtime value as a refined alias. `parse_*` combines text parsing
and validation. Calling a function that accepts a refined alias is a compile-time
contract assertion, not a runtime proof.

## Limitations

- There is no generic predicate reflection: predicates are not values and
  cannot be passed to or composed by generic functions. Each domain alias is a
  named contract with hand-written validators.
- Refinement alias matching is conservative: signatures must agree on the
  same refinement alias contract, not on an arbitrary implication between
  predicates. There is no SMT solver or general range checker at the type
  level.
- These helpers cannot make the compiler reject unchecked runtime-to-refined
  assignments or returns; a capability implementation's refined return value
  remains an ordinary trusted assertion.
- No heap allocation, runtime dispatch, or runtime trap is used; failures are
  reported with the trailing `bool`.

See `samples/71_goosy_validate_package.goose`.
