// Effect-polymorphic generic handles: `uses { F }` expands to the
// capabilities of the function value bound to F at each instantiation.
cap Clock;

fn Clock::now() -> u64 uses { Clock } { return 100; }
fn SystemClock::now() -> u64 uses { Clock } { return 10; }
fn MockClock::now() -> u64 { return 20; }

fn apply<F>() -> u64 uses { F } { return F(); }
fn apply_both<F>() -> u64 uses { Clock, F } { return Clock::now() + F(); }
fn twice<G>() -> u64 uses { G } { return G() + G(); }
fn wrap<F>() -> u64 uses { F } { return twice(F); }

fn pure_caller() -> u64 { return apply(MockClock::now); }
fn effectful_caller() -> u64 uses { Clock } { return apply(SystemClock::now); }

fn main() uses { Clock } {
    print(pure_caller(), " ", effectful_caller(), " ",
          apply(MockClock::now), " ", apply(SystemClock::now), " ",
          apply_both(MockClock::now), " ", wrap(MockClock::now), " ",
          wrap(SystemClock::now), "\n");
}
