// Capability Alias pattern at library/interface level: a forwarding interface
// gives an existing capability a second name without adding language syntax.
cap SystemClock {
    fn now() -> u64;
}
cap Clock {
    fn now() -> u64;
}

fn SystemClock::now() uses SystemClock -> u64 { return 100; }
fn Clock::now() uses SystemClock -> u64 { return SystemClock::now(); }

fn main() uses Clock, SystemClock {
    print(Clock::now(), "\n");
}
