// error: provide: implementation namespace MockClock has no function now for capability operation Clock::now
cap Clock;

fn Clock::now() -> u64 uses { Clock } { return 1; }
fn MockClock::tick() -> u64 { return 2; }

// The provider never calls Clock::now, but its target must still expose every
// operation of the capability namespace.
fn f() -> u64 provide { Clock = MockClock } { return 0; }

fn main() {
    print(f(), "\n");
}
