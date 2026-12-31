// Trailing block function values participate in capability propagation and
// lexical provide redirection, just like named function values.
cap Clock;

fn Clock::now() -> u64 uses { Clock } { return 100; }
fn MockClock::now() -> u64 { return 7; }

fn apply<F>() -> u64 uses { F } { return F(); }
fn bounded<F: fn() -> u64 uses { Clock }>() -> u64 uses { F } { return F(); }

fn main() uses { Clock } {
    let a = apply() { Clock::now() };
    let b = bounded() { Clock::now() };
    var c: u64 = 0;
    provide { Clock = MockClock } {
        c = apply() { Clock::now() };
    }
    print(a, " ", b, " ", c, " ", apply(MockClock::now), "\n");
}
