// error: uses references effect parameter T, which is not bound to a function value in this instantiation
cap Clock;

fn bad<T>() -> u64 uses { T } { return 0; }

fn main() { print(bad<u8>(), "\n"); }
