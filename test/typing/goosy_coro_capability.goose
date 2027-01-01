// Coroutine entry/resume and its body capability requirements.
cap Clock;

fn Clock::now() uses Clock -> u64 { return 10; }

coro fn tick() uses Clock yield u64 {
    yield Clock::now();
}

fn main() uses Clock {
    var c = tick {};
    let v = resume(c);
    print(v, "\n");
}
