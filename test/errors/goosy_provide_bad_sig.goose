// error: provide: implementation namespace BadClock function now is not compatible with capability operation Clock::now
cap Clock;

fn Clock::now() -> u64 uses { Clock } { return 1; }
fn BadClock::now() -> i8 { return 2; }

fn f() -> u64 provide { Clock = BadClock } { return 0; }

fn main() {
    print(f(), "\n");
}
