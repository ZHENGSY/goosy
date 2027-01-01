// error: unknown capability: Clok; did you mean Clock?
cap Clock;

fn f() uses Clok -> u64 { return 1; }
fn main() { print(f(), "\n"); }
