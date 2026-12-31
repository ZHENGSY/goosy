// Capability Alias pattern at library/interface level: a forwarding interface
// gives an existing capability a second name without adding language syntax.
cap SystemClock {
    fn now() -> u64;
}
cap Clock {
    fn now() -> u64;
}

fn SystemClock::now() -> u64 uses { SystemClock } { return 100; }
fn Clock::now() -> u64 uses { SystemClock } { return SystemClock::now(); }

fn main() uses { Clock, SystemClock } {
    print(Clock::now(), "\n");
}
