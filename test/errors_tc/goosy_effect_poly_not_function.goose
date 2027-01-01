// error: uses references effect parameter T, which is not bound to a function value in this instantiation
cap Clock;

fn bad<T>() uses T -> u64 { return 0; }

fn main() { print(bad<u8>(), "\n"); }
