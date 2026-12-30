// Adapted from Blood 0.0.27 examples filter.blood, byte_keys.blood, and
// bytes.blood. These examples work on raw `[u8]` views and write into a byte
// builder; their `std.os.Libc` stdin/stdout wrapper is replaced here by the
// same pure filters over Goosy slices, with no allocations and no UTF-8
// assumptions.
import std;

struct Group {
    start: i64,
    end: i64,
    count: i64,
}

struct Ranked {
    id: i64,
}

fn add_line(groups: Group[>..]&, src: u8[:], start: i64, end: i64) -> i64 {
    var found: i64 = -1;
    for i in groups.len {
        let g = groups[i];
        if g.end - g.start == end - start &&
           compare(src[g.start..g.end], src[start..end]) == 0 {
            found = i;
            break;
        }
    }
    if found >= 0 {
        groups[found].count += 1;
        return found;
    }
    groups.push(Group { start: start, end: end, count: 1 });
    return groups.len - 1;
}

fn collect_lines(src: u8[:], groups: Group[>..]&, skip_empty: bool) {
    var at: i64 = 0;
    while at < src.len {
        let nl_rel = find(src[at..], "\n");
        let nl = if nl_rel < 0 { src.len } else { at + nl_rel };
        if nl > at || !skip_empty {
            let sp_rel = find(src[at..nl], " ");
            let key_end = if sp_rel < 0 { nl } else { at + sp_rel };
            add_line(groups, src, at, key_end);
        }
        at = nl + 1;
    }
}

// filter.blood's `number`: prefix each non-empty line with its 1-based index.
fn number_lines(src: u8[:], out: u8[>..]&) {
    var at: i64 = 0;
    var k: i64 = 1;
    while at < src.len {
        let nl_rel = find(src[at..], "\n");
        let nl = if nl_rel < 0 { src.len } else { at + nl_rel };
        if nl > at {
            format(out, k, "\t");
            out.append(src[at..nl]);
            out.push('\n');
            k++;
        }
        at = nl + 1;
    }
}

// filter.blood's `shout_line`: uppercase ASCII letters, strip CRLF, add LF.
fn shout_lines(src: u8[:], out: u8[>..]&) {
    var at: i64 = 0;
    while at < src.len {
        let nl_rel = find(src[at..], "\n");
        let nl = if nl_rel < 0 { src.len } else { at + nl_rel };
        var line_end = nl;
        if line_end > at && src[line_end - 1] == '\r' { line_end--; }
        for i in at..line_end {
            let c = src[i];
            if c >= 'a' && c <= 'z' { out.push(c - 32); } else { out.push(c); }
        }
        out.push('\n');
        at = nl + 1;
    }
}

// byte_keys.blood: count lines by first space-delimited byte word, sorted.
fn byte_key_report(src: u8[:], out: u8[>..]&) {
    var groups: Group[>..] = [];
    collect_lines(src, groups, false);
    var order: i64[>..] = [];
    for i in groups.len { order.push(i); }
    sort(order) { a, b =>
        compare(src[groups[a].start..groups[a].end],
                src[groups[b].start..groups[b].end]) < 0
    };
    for id in order {
        format(out, groups[id].count, " ");
        out.append(src[groups[id].start..groups[id].end]);
        out.push('\n');
    }
}

// bytes.blood: count non-empty lines by first field, ranked by count
// descending and first-seen order for ties, count right-aligned in 8 columns.
fn group_report(src: u8[:], out: u8[>..]&) {
    var groups: Group[>..] = [];
    collect_lines(src, groups, true);
    var ranked: Ranked[>..] = [];
    for i in groups.len { ranked.push(Ranked { id: i }); }
    sort(ranked) { a, b =>
        groups[a.id].count > groups[b.id].count ||
        (groups[a.id].count == groups[b.id].count && a.id < b.id)
    };
    for r in ranked {
        let g = groups[r.id];
        var num: u8[>..] = [];
        format(num, g.count);
        for _ in 8 - num.len { out.push(' '); }
        out.append(num);
        out.push(' ');
        out.append(src[g.start..g.end]);
        out.push('\n');
    }
}

fn main() {
    var out: u8[>..] = [];
    number_lines("a\n\nb\nc", out);
    print("number:");
    print(out[..out.len - 1]);

    out.clear();
    shout_lines("hi\r\nyo", out);
    print("shout:");
    print(out[..out.len - 1]);

    out.clear();
    byte_key_report("GET /a\nPUT /b\nGET /d\n", out);
    print("byte keys:");
    print(out[..out.len - 1]);

    out.clear();
    group_report("GET /a\nPOST /b\nGET /c\n\nGET /d\n", out);
    print("groups:");
    print(out[..out.len - 1]);
}
