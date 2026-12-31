// Local lexical provide scopes and nested functions declared inside them.
cap Clock;

fn Clock::now() -> u64 uses { Clock } { return 100; }
fn FakeClock::now() -> u64 { return 7; }

fn main() uses { Clock } {
    let real = Clock::now();
    var fake: u64 = 0;
    provide { Clock = FakeClock } {
        fake = Clock::now();
        fn nested() -> u64 uses { Clock } { return Clock::now(); }
        fake = fake + nested();
    }
    print(real, " ", fake, " ", Clock::now(), "\n");
}
