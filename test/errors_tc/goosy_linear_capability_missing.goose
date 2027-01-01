// error: call to consume requires capability Clock
cap Clock;

fn Clock::now() -> u64 uses { Clock } { return 10; }
trusted fn release(b: linear u8[:]) {}
fn consume(h: linear u8[:]) -> u64 uses { Clock } {
    release(h);
    return Clock::now();
}

fn main() {
    let h: linear u8[:] = [];
    print(consume(h), "\n");
}
