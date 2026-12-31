// error: provide: implementation namespace MockClock has no function now for capability operation Clock::now
cap Clock {
    fn now() -> u64;
}

fn MockClock::tick() -> u64 { return 2; }
fn f() -> u64 provide { Clock = MockClock } { return 0; }

fn main() {}
