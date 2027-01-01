// Trailing block function values participate in capability propagation and
// lexical provide redirection, just like named function values.
cap Clock;

fn Clock::now() uses Clock -> u64 { return 100; }
fn MockClock::now() -> u64 { return 7; }

fn apply<F>() uses F -> u64 { return F(); }
fn bounded<F: fn() uses Clock -> u64>() uses F -> u64 { return F(); }

fn main() uses Clock {
    let a = apply() { Clock::now() };
    let b = bounded() { Clock::now() };
    var c: u64 = 0;
    provide { Clock = MockClock } {
        c = apply() { Clock::now() };
    }
    print(a, " ", b, " ", c, " ", apply(MockClock::now), "\n");
}
