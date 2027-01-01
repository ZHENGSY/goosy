// Contextual function bounds: `F: fn() uses Clock -> u64` is a capability
// upper bound checked at instantiation. Trailing-block function values and
// nested generic forwarding participate in the same checks.
cap Clock;

fn Clock::now() uses Clock -> u64 { return 100; }
fn MockClock::now() -> u64 { return 7; }

fn apply<F: fn() uses Clock -> u64>() uses F -> u64 {
    return F();
}

fn pure() -> u64 { return apply(MockClock::now); }

fn main() uses Clock {
    let a = apply(Clock::now);
    let b = apply(MockClock::now);
    let c = apply() { Clock::now() };
    let d = apply() { MockClock::now() };
    print(a, " ", b, " ", c, " ", d, " ", pure());
}
