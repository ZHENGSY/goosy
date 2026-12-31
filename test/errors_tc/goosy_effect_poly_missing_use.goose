// error: call to apply requires capability Clock
cap Clock;

fn SystemClock::now() -> u64 uses { Clock } { return 10; }
fn apply<F>() -> u64 uses { F } { return F(); }

fn pure_caller() -> u64 { return apply(SystemClock::now); }

fn main() { print(pure_caller(), "\n"); }
