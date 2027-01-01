// error: call to c_now requires capability Clock
cap Clock;

extern fn c_now() -> u64 uses { Clock };
fn stamp() -> u64 uses { Clock } { return c_now(); }

fn pure() -> u64 { return c_now(); }

fn main() uses { Clock } { print(stamp(), "\n"); }
