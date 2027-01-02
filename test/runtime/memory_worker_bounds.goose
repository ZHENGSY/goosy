// A worker thread program with a fixed large array has its own statically
// bounded stack block; the spawn packet on main is a dynamic bytes temporary.
var sink: u8 = 0;

thread_fn worker() {
    var a: u8[16384];
    a[0] = 5;
    sink = a[0];
}

fn main() {
    let t = thread_spawn(worker);
    thread_wait(t);
}
