// Three distinct worker entry programs: static report and JSON must report
// each worker's own per-instance data stacks without corrupting summaries
// (regression: winfo vector reallocation left dangling pointers in wsums).
// Results return over the typed queue because each worker instance owns a
// private copy of var globals (§11.2).
thread_fn alpha(n: i64) {
    var a: u8[8192];
    a[0] = n as u8;
    a[8191] = 1;
    qput((a[0] as i64) + a[8191]);
}

thread_fn beta(n: i64) {
    var b: u8[16384];
    b[0] = n as u8;
    b[16383] = 2;
    qput((b[0] as i64) + b[16383]);
}

thread_fn gamma(n: i64) {
    var c: u8[32768];
    c[0] = n as u8;
    c[32767] = 3;
    qput((c[0] as i64) + c[32767]);
}

fn main() {
    let t1 = thread_spawn(alpha, 11);
    let t2 = thread_spawn(beta, 22);
    let t3 = thread_spawn(gamma, 33);
    let x1 = qget<i64>();
    let x2 = qget<i64>();
    let x3 = qget<i64>();
    thread_wait(t1);
    thread_wait(t2);
    thread_wait(t3);
    print(x1 + x2 + x3);
}
