// error: call to apply requires capability Clock
cap Clock;

fn Clock::now() uses Clock -> u64 { return 100; }
fn apply<F>() uses F -> u64 { return F(); }

fn main() { print(apply() { Clock::now() }, "\n"); }
