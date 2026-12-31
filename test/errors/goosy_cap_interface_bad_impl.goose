// error: provide: implementation namespace BadClock function now is not compatible with capability operation Clock::now
cap Clock {
    fn now() -> u64;
}

fn BadClock::now() -> i8 { return 1; }
fn f() -> u64 provide { Clock = BadClock } { return 0; }

fn main() {}
