// error: a function has one uses clause
cap Clock;
fn f() uses Clock uses Clock -> u64 { return 1; }
fn main() {}
