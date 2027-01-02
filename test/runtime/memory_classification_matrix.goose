// Classification matrix over representative constructs, kept in separate
// functions so each function's slots are easy to cross-check by index.
var sink: i64 = 0;

fn fixed_arr() -> i64 {
    var a: u8[8192];
    a[0] = 1;
    a[8191] = 2;
    return (a[0] as i64) + a[8191];
}

fn static_limited() -> i64 {
    var b: u32[..100] = [1, 2, 3];
    b.push(4);
    return b[0] + b.len;
}

fn runtime_limited() -> i64 {
    var c: u8[..8192] = [1, 2];
    c.push(3);
    return c[0] + c.len;
}

fn growable_arr() -> i64 {
    var d: u8[>..] = [1];
    d.push(2);
    return d[0] + d.len;
}

recursive fn rec(n: i64) -> i64 {
    var r: u8[8192];
    r[0] = n as u8;
    r[8191] = 1;
    if n <= 0 { return (r[0] as i64) + r[8191]; }
    return (rec(n - 1) + r[0]) & 255;
}

fn main() {
    sink = fixed_arr() + static_limited() + runtime_limited() + growable_arr() + rec(3);
    print(sink & 255);
}
