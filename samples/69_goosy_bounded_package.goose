// Bounded fixed-capacity package example: ring queue wrap/overflow, bounded
// map/set status codes, and checked/truncating byte text formatting from
// `packages/bounded`. Everything is inline; every overflow is reported.
import bounded from "../packages/bounded";

fn main() {
    print("ring capacity ", bounded::ring_capacity());
    var q: bounded::ring<u32> = bounded::ring<u32> { .. };
    print("empty ", bounded::ring_empty(q), " full ", bounded::ring_full(q));
    for i in 0..bounded::ring_capacity() {
        bounded::ring_push(q, (i + 10) as u32);
    }
    let overflow = bounded::ring_push(q, 99);
    print("full ", bounded::ring_full(q), " overflow_push ", overflow,
          " len ", bounded::ring_len(q));
    for i in 0..6 {
        let v, ok = bounded::ring_pop(q);
        print("pop ", i, ": ", v, " ", ok);
    }
    for i in 0..6 {
        bounded::ring_push(q, (100 + i) as u32);
    }
    var order: u8[..64] = [];
    for i in 0..bounded::ring_len(q) {
        if i > 0 { bounded::text_append(order, " "); }
        bounded::text_format_u64(order, bounded::ring_at(q, i));
    }
    print("order ", order);
    var drained = 0;
    loop {
        let _, more = bounded::ring_pop(q);
        if !more { break; }
        drained += 1;
    }
    let _, empty_pop = bounded::ring_pop(q);
    print("drained ", drained, " empty ", bounded::ring_empty(q),
          " empty_pop ", empty_pop);

    var m: bounded::map<u32, u32> = bounded::map<u32, u32> { .. };
    let r1 = bounded::map_put(m, 1, 10);
    let r2 = bounded::map_put(m, 1, 11);
    print("map insert ", r1 == bounded::map_put_result.Inserted,
          " update ", r2 == bounded::map_put_result.Updated);
    let found = bounded::map_get(m, 1);
    if found { print("map value ", found); }
    let missing = bounded::map_get(m, 99);
    print("map missing ", missing == null);
    for i in 2..bounded::map_capacity() {
        bounded::map_put(m, i as u32, (i * 10) as u32);
    }
    let full_put = bounded::map_put(m, 99, 0);
    print("map len ", bounded::map_len(m), " full ", bounded::map_full(m),
          " overflow ", full_put == bounded::map_put_result.Full);
    print("map remove ", bounded::map_remove(m, 1),
          " has1 ", bounded::map_contains(m, 1), " len ", bounded::map_len(m));

    var s: bounded::set<u32> = bounded::set<u32> { .. };
    let a1 = bounded::set_add(s, 7);
    let a2 = bounded::set_add(s, 7);
    print("set added ", a1 == bounded::set_add_result.Added,
          " present ", a2 == bounded::set_add_result.Present,
          " has ", bounded::set_has(s, 7));

    var slots: u32[..4] = [];
    print("array append ", bounded::append_checked(slots, [1, 2, 3]),
          " ", slots);
    print("array overflow ", bounded::append_checked(slots, [4, 5]),
          " ", slots);
    let kept, lost = bounded::append_truncated(slots, [4, 5, 6]);
    print("array trunc kept ", kept, " lost ", lost, " ", slots);
    print("array push full ", bounded::push_checked(slots, 9), " ", slots);

    var line: u8[..12] = [];
    print("text append ", bounded::text_append(line, "abc"), " '", line, "'");
    print("text push ", bounded::text_push(line, '!'), " '", line,
          "' len ", bounded::text_len(line), "/", bounded::text_cap(line));
    print("text overflow ", bounded::text_append(line, "0123456789"),
          " unchanged ", line == "abc!");
    let got, dropped = bounded::text_append_truncated(line, "0123456789");
    print("text trunc appended ", got, " dropped ", dropped, " '", line, "'");

    var num: u8[..8] = [];
    print("format i64 ", bounded::text_format_i64(num, -12345), " '", num, "'");
    print("format overflow ", bounded::text_format_i64(num, 1234567),
          " unchanged '", num, "'");
    let fapp, fdrop = bounded::text_format_u64_truncated(num, 987654321);
    print("format trunc appended ", fapp, " dropped ", fdrop, " '", num, "'");
    var flag: u8[..4] = [];
    print("format bool ", bounded::text_format_bool(flag, true), " '", flag, "'");
    print("bool overflow ", bounded::text_format_bool(flag, false),
          " '", flag, "'");
}
