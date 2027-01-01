// error: call to Clock::now requires capability Clock
cap Clock;

fn Clock::now() uses Clock -> u64 { return 10; }

fn main() {
    defer { print(Clock::now(), "\n"); }
    print("ok");
}
