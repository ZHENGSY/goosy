// error: provide: implementation namespace BadClock function now is not compatible with capability operation Clock::now
cap Clock;

fn Clock::now() uses Clock -> u64 { return 1; }
fn BadClock::now() -> i8 { return 2; }

fn f() provide Clock = BadClock -> u64 { return 0; }

fn main() {
    print(f(), "\n");
}
