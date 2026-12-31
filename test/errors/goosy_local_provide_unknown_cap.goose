// error: unknown capability: Clok; did you mean Clock?
cap Clock;

fn Clock::now() -> u64 uses { Clock } { return 100; }
fn FakeClock::now() -> u64 { return 7; }

fn main() uses { Clock } {
    provide { Clok = FakeClock } {
        print(Clock::now(), "\n");
    }
}
