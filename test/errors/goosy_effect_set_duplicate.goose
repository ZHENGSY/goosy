// error: capability Clock is listed twice in effect set Dup
cap Clock;
cap Dup = { Clock, Clock };

fn main() {}
