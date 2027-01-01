// error: call to apply requires capability Clock
cap Clock;

fn SystemClock::now() uses Clock -> u64 { return 10; }
fn apply<F>() uses F -> u64 { return F(); }

fn pure_caller() -> u64 { return apply(SystemClock::now); }

fn main() { print(pure_caller(), "\n"); }
