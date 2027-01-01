// Coroutine entry/resume and its body capability requirements.
cap Clock;

fn Clock::now() -> u64 uses { Clock } { return 10; }

coro fn tick() yield u64 uses { Clock } {
    yield Clock::now();
}

fn main() uses { Clock } {
    var c = tick {};
    let v = resume(c);
    print(v, "\n");
}
