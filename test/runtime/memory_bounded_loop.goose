// A bounded loop creates and releases the same large fixed array each
// iteration: the stack slot's bound is one array, not one per iteration.
var sink: u8 = 0;

fn main() {
    for i in 40 {
        var a: u8[8192];
        a[0] = i as u8;
        sink = a[0];
    }
}
