// error: call to Clock::now requires capability Clock
cap Clock;

fn Clock::now() -> u64 uses { Clock } { return 10; }

fn main() {
    defer { print(Clock::now(), "\n"); }
    print("ok");
}
