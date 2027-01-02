# bounded

Fixed-capacity helpers for Goosy, built on Goose's inline arrays `T[..N]`
and `T[N]`. Everything is stored inline in the value that owns it: no heap,
no allocator, no GC, no runtime dispatch, and no unbounded fallback.

Every capacity overflow is explicit at the API boundary. Checked operations
return `false` (or a status enum) and leave the value unchanged; truncating
operations append the longest fitting prefix and return `(appended, dropped)`.

## Fixed limits

Limited arrays require fixed-size elements, so container capacities are
compile-time constants and element types must be fixed-size values (scalars,
fixed structs, fixed arrays, etc.):

| Type | Capacity | Key/list operations |
|---|---|---|
| `ring<T>` | 16 (`RING_CAP`) | FIFO ring buffer/queue |
| `map<K, V>` | 16 (`MAP_CAP`) | linear-scan key/value map (`K` needs `==`) |
| `set<T>` | 16 (`SET_CAP`) | linear-scan set (`T` needs `==`) |

The byte text helpers are generic over any inline byte array `u8[..N]`, so
their capacity is the caller's compile-time `N`.

## API

### Generic checked array helpers

- `push_checked<T, i64 N>(dst: T[..N]&, value: T) -> bool`
- `append_checked<T, i64 N>(dst: T[..N]&, src: const T[:]) -> bool`
- `append_truncated<T, i64 N>(dst: T[..N]&, src: const T[:]) -> i64, i64`

`append_checked` is all-or-nothing; `append_truncated` returns the count of
elements appended and the count dropped.

### Ring buffer / queue

- `ring_capacity() -> i64` (16)
- `ring_len`, `ring_empty`, `ring_full`, `ring_clear`
- `ring_push(r, value) -> bool` — wraps around; `false` when full
- `ring_pop(r) -> T, bool` — `(default<T>(), false)` when empty
- `ring_front(r) -> T?` — oldest element, or `null`
- `ring_at(r, index) -> T` — logical index from oldest to newest

### Bounded map / set

- `map_capacity() -> i64` (16)
- `map_len`, `map_empty`, `map_full`, `map_clear`
- `map_put(m, key, value) -> map_put_result` — `Inserted`, `Updated`, or
  `Full` (unchanged on full)
- `map_contains(m, key) -> bool`
- `map_get(m, key) -> V?` — reference to the value, or `null`
- `map_remove(m, key) -> bool` — swap-last removal
- `set_capacity() -> i64` (16)
- `set_len`, `set_empty`, `set_full`, `set_clear`
- `set_has(s, value) -> bool`
- `set_add(s, value) -> set_add_result` — `Added`, `Present`, or `Full`
- `set_remove(s, value) -> bool` — swap-last removal

### Bounded byte text / sink over `u8[..N]`

- `text_append(out, text) -> bool` — all-or-nothing
- `text_push(out, byte) -> bool`
- `text_append_truncated(out, text) -> i64, i64` — `(appended, dropped)`
- `text_len`, `text_cap`, `text_empty`, `text_full`, `text_remaining`,
  `text_clear`
- `text_format_u64(out, value) -> bool`
- `text_format_i64(out, value) -> bool`
- `text_format_bool(out, value) -> bool`

The checked formatters are atomic: if the full decimal text does not fit,
they return `false` and append nothing. The `*_truncated` forms append the
longest fitting prefix and return `(appended, dropped)`:

- `text_format_u64_truncated(out, value) -> i64, i64`
- `text_format_i64_truncated(out, value) -> i64, i64`
- `text_format_bool_truncated(out, value) -> i64, i64`

The builtin `format(out, ...)` aborts when a limited array is full, so these
helpers format through an inline fixed digit buffer and apply the checked
or truncating append explicitly. No growable array or allocator is used.

## Limits and overflow behavior

- All capacities are fixed at compile time; there is no resize/grow path.
- Status-returning operations (`ring_push`, `map_put`, `set_add`,
  `text_append`, `*_format*`) never abort on overflow. The only aborts are
  ordinary array bounds checks such as `ring_at` with an invalid index.
- `ring_pop` needs a defaultable `T` only to produce the value on the empty
  path; callers should check the trailing `bool`.
- `map_get` and `ring_front` return references rooted in the container, so
  the usual Goose lifetime rules apply.

See `samples/69_goosy_bounded_package.goose`.
