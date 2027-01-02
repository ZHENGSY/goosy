// Worker with a resizable argument and a mutable global array: dedicated
// worker argument/global stacks appear in workers[i].dedicatedEntries and
// line up with the worker program's runtime watermark regions by index.
var garr: u8[>..] = [7, 8, 9];

thread_fn warg(xs: u8[>..]) {
    var local: u8[16384];
    local[0] = xs.len as u8;
    garr.push(local[0]);
    let v: i64 = xs[0] + garr.len;
    qput(v);
}

fn main() {
    var data: u8[>..] = [4, 5, 6];
    let t = thread_spawn(warg, copy(data));
    let got = qget<i64>();
    thread_wait(t);
    print(got);
}
