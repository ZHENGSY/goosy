// Linear handles and capabilities compose: consuming the linear value and
// calling a capability both follow the same static rules.
cap Clock;

fn Clock::now() -> u64 uses { Clock } { return 10; }
trusted fn release(b: linear u8[:]) {}

fn consume(h: linear u8[:]) -> u64 uses { Clock } {
    release(h);
    return Clock::now();
}

fn main() uses { Clock } {
    let h: linear u8[:] = [];
    print(consume(h), "\n");
}
