// Coroutine capability interaction: calling a capability operation inside a
// coroutine body checks the coroutine's declared `uses`, and constructing or
// resuming the coroutine propagates that requirement to the caller.
cap Clock;

fn Clock::now() uses Clock -> u64 { return 10; }

coro fn tick() uses Clock yield u64 {
    yield Clock::now();
}

fn main() uses Clock {
    var c = tick {};
    let v = resume(c);
    print(v);
}
