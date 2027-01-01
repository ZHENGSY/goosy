// error: provide: implementation namespace BadClock function now is not compatible with capability operation Clock::now
cap Clock {
    fn now() -> u64;
}

fn BadClock::now() -> i8 { return 1; }
fn f() provide Clock = BadClock -> u64 { return 0; }

fn main() {}
