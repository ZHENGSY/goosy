// error: provide: implementation namespace MockClock has no function now for capability operation Clock::now
cap Clock;
fn Clock::now() uses Clock -> u64 { return 1; }
fn MockClock::tick() -> u64 { return 2; }
fn f() provide Clock = MockClock -> u64 {
    return Clock::now();
}
fn main() { print(f(), "\n"); }
