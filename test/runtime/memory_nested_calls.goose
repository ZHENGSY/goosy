// Nested calls hold simultaneously live stacks along their call offsets:
// 32 KB in main, 16 KB in mid, 8 KB in leaf, summed to a static bound.
var sink: i64 = 0;

fn leaf() -> i64 {
    var a: u8[8192];
    a[0] = 7;
    return a[0];
}

fn mid() -> i64 {
    var b: u8[16384];
    b[0] = 3;
    sink = b[0];
    return leaf() + b[0];
}

fn main() {
    var c: u8[32768];
    c[0] = 1;
    sink = mid() + c[0];
}
