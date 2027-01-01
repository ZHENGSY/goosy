// Explicit capability handles: an ordinary generic function-value parameter
// lets the caller choose the implementation. No implicit capability search or
// runtime dictionary is involved; `Read` is just a compile-time binding for the
// passed function value.
cap Clock;

fn SystemClock::now() uses Clock -> u64 { return 10; }
fn MockClock::now() -> u64 { return 20; }

fn read_with<Read>() uses Clock -> u64 { return Read(); }
fn read_without<Read>() -> u64 { return Read(); }

fn main() uses Clock {
    print(read_with(SystemClock::now), " ", read_with(MockClock::now), " ",
          read_without(MockClock::now));
}
