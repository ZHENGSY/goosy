// Effect-polymorphic generic handles: `uses F` expands to the
// capabilities of the function value bound to F at each instantiation.
cap Clock;

fn Clock::now() uses Clock -> u64 { return 100; }
fn SystemClock::now() uses Clock -> u64 { return 10; }
fn MockClock::now() -> u64 { return 20; }

fn apply<F>() uses F -> u64 { return F(); }
fn apply_both<F>() uses Clock, F -> u64 { return Clock::now() + F(); }
fn twice<G>() uses G -> u64 { return G() + G(); }
fn wrap<F>() uses F -> u64 { return twice(F); }

fn pure_caller() -> u64 { return apply(MockClock::now); }
fn effectful_caller() uses Clock -> u64 { return apply(SystemClock::now); }

fn main() uses Clock {
    print(pure_caller(), " ", effectful_caller(), " ",
          apply(MockClock::now), " ", apply(SystemClock::now), " ",
          apply_both(MockClock::now), " ", wrap(MockClock::now), " ",
          wrap(SystemClock::now), "\n");
}
