// error: call to c_now requires capability Clock
cap Clock;

extern fn c_now() uses Clock -> u64;
fn stamp() uses Clock -> u64 { return c_now(); }

fn pure() -> u64 { return c_now(); }

fn main() uses Clock { print(stamp(), "\n"); }
