// Defer capability interaction: capability calls inside a `defer` block follow
// the enclosing function's declared `uses`; the cleanup still runs at scope
// exit with no extra runtime capability machinery.
cap Clock;

fn Clock::now() uses Clock -> u64 { return 10; }

fn work() uses Clock -> u64 {
    defer { print("cleanup ", Clock::now()); }
    print("work");
    return Clock::now();
}

fn main() uses Clock {
    print(work());
}
