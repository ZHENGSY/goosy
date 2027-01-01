// error: a function's provide clause lists bindings without braces
cap Clock;
fn Clock::now() uses Clock -> u64 { return 1; }
fn MockClock::now() -> u64 { return 2; }
fn f() provide { Clock = MockClock } -> u64 { return 0; }
fn main() {}
