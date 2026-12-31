// Contextual function bounds: a generic function parameter bound may carry a
// capability requirement. The instantiated function value must stay within
// that bound; `uses { F }` carries its actual capabilities to callers.
cap Clock;

fn Clock::now() -> u64 uses { Clock } { return 100; }
fn MockClock::now() -> u64 { return 7; }

fn apply<F: fn() -> u64 uses { Clock }>() -> u64 uses { F } {
    return F();
}

fn pure() -> u64 { return apply(MockClock::now); }

fn main() uses { Clock } {
    print(apply(Clock::now), " ", pure(), "\n");
}
