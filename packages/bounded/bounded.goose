// bounded — fixed-capacity containers and checked byte builders over Goose's
// inline arrays (`T[..N]`, `T[N]`). Everything lives inline in the value that
// owns it: there is no allocator, no heap, no GC, and no unbounded fallback.
// Every operation that could overflow a capacity reports it at the API
// surface: checked calls return false or a status enum and leave the value
// unchanged, and truncating calls return how many bytes were appended and
// dropped. Elements of limited arrays are fixed-size values.
namespace bounded;
import std;

const RING_CAP = 16;
const MAP_CAP = 16;
const SET_CAP = 16;

// ---- generic checked array helpers -------------------------------------

// Append one element if the limited array has room; false if it is full.
fn push_checked<T, i64 N>(dst: T[..N]&, value: T) -> bool {
    if dst.len >= dst.cap { return false; }
    dst.push(value);
    return true;
}

// Append all of src if it fits; false (and no partial append) otherwise.
fn append_checked<T, i64 N>(dst: T[..N]&, src: const T[:]) -> bool {
    if src.len > dst.cap - dst.len { return false; }
    dst.append(src);
    return true;
}

// Append as much of src as fits, returning (appended, dropped). The result
// is deterministic: the longest prefix of src that fits is appended.
fn append_truncated<T, i64 N>(dst: T[..N]&, src: const T[:]) -> i64, i64 {
    let room = dst.cap - dst.len;
    let take = if src.len < room { src.len } else { room };
    if take > 0 { dst.append(src[..take]); }
    return take, src.len - take;
}

// ---- fixed-capacity ring buffer / queue --------------------------------

struct ring<T> {
    items: T[..RING_CAP] = [],
    head:  i64           = 0,
    count: i64           = 0,
}

fn ring_capacity() -> i64 { return RING_CAP; }
fn ring_len<T>(r: ring<T>&) -> i64 { return r.count; }
fn ring_empty<T>(r: ring<T>&) -> bool { return r.count == 0; }
fn ring_full<T>(r: ring<T>&) -> bool { return r.count == RING_CAP; }

fn ring_clear<T>(r: ring<T>&) {
    r.items.clear();
    r.head = 0;
    r.count = 0;
}

// Checked push: false when full; the ring is unchanged.
fn ring_push<T>(r: ring<T>&, value: T) -> bool {
    if r.count >= RING_CAP { return false; }
    let tail = (r.head + r.count) % RING_CAP;
    if r.items.len < RING_CAP {
        r.items.push(value);
    } else {
        r.items[tail] = value;
    }
    r.count += 1;
    return true;
}

// Checked pop: returns (value, true), or (default<T>(), false) when empty.
fn ring_pop<T>(r: ring<T>&) -> T, bool {
    if r.count == 0 { return default<T>(), false; }
    let value = r.items[r.head];
    r.head = (r.head + 1) % RING_CAP;
    r.count -= 1;
    return value, true;
}

// The oldest element, or null when empty.
fn ring_front<T>(r: ring<T>&) -> T? {
    if r.count == 0 { return null; }
    return r.items[r.head];
}

// Logical index from the oldest (0) to the newest (count - 1). Aborts only
// on an out-of-range index, as any Goose array read does.
fn ring_at<T>(r: ring<T>&, index: i64) -> T {
    let i = (r.head + index) % RING_CAP;
    return r.items[i];
}

// ---- fixed-capacity map and set ----------------------------------------

enum map_put_result { Inserted, Updated, Full }

struct map<K, V> {
    keys: K[..MAP_CAP] = [],
    vals: V[..MAP_CAP] = [],
}

fn map_capacity() -> i64 { return MAP_CAP; }
fn map_len<K, V>(m: map<K, V>&) -> i64 { return m.keys.len; }
fn map_empty<K, V>(m: map<K, V>&) -> bool { return m.keys.len == 0; }
fn map_full<K, V>(m: map<K, V>&) -> bool { return m.keys.len == MAP_CAP; }

fn map_clear<K, V>(m: map<K, V>&) {
    m.keys.clear();
    m.vals.clear();
}

// Insert or update; Full leaves the map unchanged. Linear scan, bounded by
// MAP_CAP, with keys compared as fixed-size values (`==`).
fn map_put<K, V>(m: map<K, V>&, key: K, value: V) -> map_put_result {
    for i in m.keys.len {
        if m.keys[i] == key {
            m.vals[i] = value;
            return map_put_result.Updated;
        }
    }
    if m.keys.len >= MAP_CAP { return map_put_result.Full; }
    m.keys.push(key);
    m.vals.push(value);
    return map_put_result.Inserted;
}

fn map_contains<K, V>(m: map<K, V>&, key: K) -> bool {
    for i in m.keys.len {
        if m.keys[i] == key { return true; }
    }
    return false;
}

// A reference to the stored value, or null when absent. The reference is
// rooted at the map, like any array element reference.
fn map_get<K, V>(m: map<K, V>&, key: K) -> V? {
    for i in m.keys.len {
        if m.keys[i] == key { return m.vals[i]; }
    }
    return null;
}

// Remove key if present by moving the last entry into its slot; true if
// it was there.
fn map_remove<K, V>(m: map<K, V>&, key: K) -> bool {
    for i in m.keys.len {
        if m.keys[i] == key {
            let last = m.keys.len - 1;
            if i != last {
                m.keys[i] = m.keys[last];
                m.vals[i] = m.vals[last];
            }
            m.keys.pop();
            m.vals.pop();
            return true;
        }
    }
    return false;
}

enum set_add_result { Added, Present, Full }

struct set<T> {
    items: T[..SET_CAP] = [],
}

fn set_capacity() -> i64 { return SET_CAP; }
fn set_len<T>(s: set<T>&) -> i64 { return s.items.len; }
fn set_empty<T>(s: set<T>&) -> bool { return s.items.len == 0; }
fn set_full<T>(s: set<T>&) -> bool { return s.items.len == SET_CAP; }
fn set_clear<T>(s: set<T>&) { s.items.clear(); }

fn set_has<T>(s: set<T>&, value: T) -> bool {
    for i in s.items.len {
        if s.items[i] == value { return true; }
    }
    return false;
}

fn set_add<T>(s: set<T>&, value: T) -> set_add_result {
    if set_has(s, value) { return set_add_result.Present; }
    if s.items.len >= SET_CAP { return set_add_result.Full; }
    s.items.push(value);
    return set_add_result.Added;
}

fn set_remove<T>(s: set<T>&, value: T) -> bool {
    for i in s.items.len {
        if s.items[i] == value {
            let last = s.items.len - 1;
            if i != last { s.items[i] = s.items[last]; }
            s.items.pop();
            return true;
        }
    }
    return false;
}

// ---- bounded byte text / sink over u8[..N] -----------------------------

// Append text if all of it fits; false leaves the byte array unchanged.
fn text_append<i64 N>(out: u8[..N]&, text: const u8[:]) -> bool {
    return append_checked(out, text);
}

fn text_push<i64 N>(out: u8[..N]&, byte: u8) -> bool {
    return push_checked(out, byte);
}

// Append the longest prefix of text that fits; return (appended, dropped).
fn text_append_truncated<i64 N>(out: u8[..N]&, text: const u8[:]) -> i64, i64 {
    return append_truncated(out, text);
}

fn text_len<i64 N>(out: u8[..N]&) -> i64 { return out.len; }
fn text_cap<i64 N>(out: u8[..N]&) -> i64 { return out.cap; }
fn text_empty<i64 N>(out: u8[..N]&) -> bool { return out.len == 0; }
fn text_full<i64 N>(out: u8[..N]&) -> bool { return out.len >= out.cap; }
fn text_remaining<i64 N>(out: u8[..N]&) -> i64 { return out.cap - out.len; }
fn text_clear<i64 N>(out: u8[..N]&) { out.clear(); }

// Render a u64 into a fixed inline digit buffer (no allocation), returning
// the length in bytes.
fn render_u64(dst: u8[20]&, value: u64) -> i64 {
    var rev: u8[20] = [0; 20];
    var n = 0;
    var v = value;
    if v == 0 {
        rev[0] = '0';
        n = 1;
    }
    while v > 0 {
        let d = (v % 10) as i64;
        rev[n] = ('0' + d) as u8;
        n += 1;
        v /= 10;
    }
    for i in 0..n { dst[i] = rev[n - 1 - i]; }
    return n;
}

fn render_i64(dst: u8[21]&, value: i64) -> i64 {
    let negative = value < 0;
    var mag: u64    = if negative { 0 - value as! u64 } else { value as u64 };
    var rev: u8[20] = [0; 20];
    var n = 0;
    if mag == 0 {
        rev[0] = '0';
        n = 1;
    }
    while mag > 0 {
        let d = (mag % 10) as i64;
        rev[n] = ('0' + d) as u8;
        n += 1;
        mag /= 10;
    }
    var at = 0;
    if negative {
        dst[0] = '-';
        at = 1;
    }
    for i in 0..n {
        dst[at + i] = rev[n - 1 - i];
    }
    return at + n;
}

// Checked decimal formatting: append the whole number only if it fits, so
// an overflow returns false with the byte array unchanged. (The builtin
// `format` on a limited array aborts when full; these helpers do not.)
fn text_format_u64<i64 N>(out: u8[..N]&, value: u64) -> bool {
    var buf: u8[20] = [0; 20];
    let n = render_u64(buf, value);
    return append_checked(out, buf[..n]);
}

fn text_format_i64<i64 N>(out: u8[..N]&, value: i64) -> bool {
    var buf: u8[21] = [0; 21];
    let n = render_i64(buf, value);
    return append_checked(out, buf[..n]);
}

fn text_format_bool<i64 N>(out: u8[..N]&, value: bool) -> bool {
    if value { return text_append(out, "true"); }
    return text_append(out, "false");
}

// Truncating decimal formatting: append the longest prefix of the rendered
// number that fits, returning (appended, dropped).
fn text_format_u64_truncated<i64 N>(out: u8[..N]&, value: u64) -> i64, i64 {
    var buf: u8[20] = [0; 20];
    let n = render_u64(buf, value);
    return append_truncated(out, buf[..n]);
}

fn text_format_i64_truncated<i64 N>(out: u8[..N]&, value: i64) -> i64, i64 {
    var buf: u8[21] = [0; 21];
    let n = render_i64(buf, value);
    return append_truncated(out, buf[..n]);
}

fn text_format_bool_truncated<i64 N>(out: u8[..N]&, value: bool) -> i64, i64 {
    if value { return append_truncated(out, "true"); }
    return append_truncated(out, "false");
}
