// Effect-polymorphic generic handles: `uses F` expands at each instantiation
// to the capabilities of the function value bound to `F`. Pure handles need no
// authority; capability-using handles propagate their requirements to callers
// through wrappers without declaring the concrete capability up front.
cap Clock;

fn SystemClock::now() uses Clock -> u64 { return 10; }
fn MockClock::now() -> u64 { return 20; }

fn apply<F>() uses F -> u64 { return F(); }
fn twice<G>() uses G -> u64 { return G() + G(); }
fn wrap<F>() uses F -> u64 { return twice(F); }

fn pure_caller() -> u64 { return apply(MockClock::now); }
fn effectful_caller() uses Clock -> u64 { return apply(SystemClock::now); }

fn main() uses Clock {
    print(pure_caller(), " ", effectful_caller(), " ",
          apply(MockClock::now), " ", apply(SystemClock::now), " ",
          wrap(MockClock::now), " ", wrap(SystemClock::now));
}
