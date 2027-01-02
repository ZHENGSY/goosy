// Two branches reuse the same stack slot with different capacities; the
// static bound takes the maximum (32 KB), never the sum, and the runtime
// high-water mark is at most that bound.
var sink: i64 = 0;

fn pick(k: i64) -> i64 {
    if k & 1 == 1 {
        var a: u8[8192];
        a[0] = 1;
        sink = a[0];
        return a[0];
    } else {
        var b: u8[32768];
        b[0] = 2;
        sink = b[0];
        return b[0];
    }
}

fn main() {
    sink = pick(hardware_threads());
}
