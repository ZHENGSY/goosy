// error: call to consume requires capability Clock
cap Clock;

fn Clock::now() uses Clock -> u64 { return 10; }
trusted fn release(b: linear u8[:]) {}
fn consume(h: linear u8[:]) uses Clock -> u64 {
    release(h);
    return Clock::now();
}

fn main() {
    let h: linear u8[:] = [];
    print(consume(h), "\n");
}
