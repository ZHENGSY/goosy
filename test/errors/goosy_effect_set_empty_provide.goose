// error: capability bundle Empty has no capabilities to provide
cap Empty = {};

fn Mock::now() -> u64 { return 1; }
fn f() provide Empty = Mock -> u64 { return 1; }

fn main() {}
