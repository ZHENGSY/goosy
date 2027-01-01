// error: extern fn cannot have a provide clause
cap Clock;
extern fn c_now() provide Clock = MockClock -> u64;
fn main() {}
