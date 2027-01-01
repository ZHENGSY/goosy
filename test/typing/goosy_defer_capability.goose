// Capability calls in defer bodies follow the enclosing function's uses.
cap Clock;

fn Clock::now() uses Clock -> u64 { return 10; }

fn main() uses Clock {
    defer { print(Clock::now(), "\n"); }
    print("ok");
}
