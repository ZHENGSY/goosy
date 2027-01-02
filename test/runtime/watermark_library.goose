// Library for test/runtime/watermark_library_host.c: watermark observation
// must stay active across export fn calls after goose_init, expose non-clearing
// buffer/stderr snapshots and reset_peak, report and release at goose_exit,
// and start a second goose_init cycle with fresh peak state.
var buf: u8[>..] = [];

export fn append_block(n: i64) -> i64 {
    for i in n { buf.push((i & 255) as u8); }
    return buf.len;
}

export fn buf_len() -> i64 {
    return buf.len;
}

fn main() {}
