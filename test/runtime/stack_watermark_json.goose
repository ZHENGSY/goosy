// runtime-define: GS_STACK_WATERMARK_JSON=1
// Under GS_STACK_WATERMARK_JSON a thread program emits a single-line JSON
// record on stderr as it ends (recordType "exit", version 1, indexed/dedicated
// kinds, current and high-water bytes). Program stdout is unaffected.
fn fixed_work(n: i64) -> i64 {
    var a: u8[8192];
    a[0] = n as u8;
    a[8191] = 2;
    return (a[0] as i64) + a[8191];
}

fn main() {
    print(fixed_work(1) + fixed_work(2) + fixed_work(3));
}
