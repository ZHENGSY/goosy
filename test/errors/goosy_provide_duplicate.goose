// error: a function has one provide clause
cap Clock;
fn Clock::now() uses Clock -> u64 { return 1; }
fn MockClock::now() -> u64 { return 2; }
fn f() provide Clock = MockClock provide Clock = MockClock -> u64 { return 1; }
fn main() {}
