// error: a function's provide clause is written after its uses clause or result type
cap Clock;
fn Clock::now() uses Clock -> u64 { return 1; }
fn MockClock::now() -> u64 { return 2; }
fn f() uses Clock -> u64 provide Clock = MockClock { return 0; }
fn main() {}
