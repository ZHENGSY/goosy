// Linear handles and capabilities compose: consuming a linear value and calling
// a capability both follow the same static rules. The linear tracker and the
// capability check remain compile-time only; no runtime handle metadata is
// added.
cap Clock;

fn Clock::now() uses Clock -> u64 { return 10; }

trusted fn release(b: linear u8[:]) {}

fn consume(h: linear u8[:]) uses Clock -> u64 {
    release(h);
    return Clock::now();
}

fn main() uses Clock {
    let h: linear u8[:] = [];
    print(consume(h));
}
