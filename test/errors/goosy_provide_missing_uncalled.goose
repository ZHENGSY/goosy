// error: provide: implementation namespace MockClock has no function now for capability operation Clock::now
cap Clock;

fn Clock::now() uses Clock -> u64 { return 1; }
fn MockClock::tick() -> u64 { return 2; }

// The provider never calls Clock::now, but its target must still expose every
// operation of the capability namespace.
fn f() provide Clock = MockClock -> u64 { return 0; }

fn main() {
    print(f(), "\n");
}
