// error: unknown capability: Clok; did you mean Clock?
cap Clock;

fn f() -> u64 uses { Clok } { return 1; }
fn main() { print(f(), "\n"); }
