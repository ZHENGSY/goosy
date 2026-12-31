// error: call to apply requires capability Clock
cap Clock;

fn Clock::now() -> u64 uses { Clock } { return 100; }
fn apply<F>() -> u64 uses { F } { return F(); }

fn main() { print(apply() { Clock::now() }, "\n"); }
