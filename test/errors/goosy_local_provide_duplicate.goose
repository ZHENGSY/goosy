// error: capability Clock is provided twice
cap Clock;

fn Clock::now() -> u64 uses { Clock } { return 100; }
fn FakeClock::now() -> u64 { return 7; }

fn main() uses { Clock } {
    provide { Clock = FakeClock, Clock = FakeClock } {
        print(Clock::now(), "\n");
    }
}
