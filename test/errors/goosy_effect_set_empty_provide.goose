// error: capability bundle Empty has no capabilities to provide
cap Empty = {};

fn Mock::now() -> u64 { return 1; }
fn f() -> u64 provide { Empty = Mock } { return 1; }

fn main() {}
