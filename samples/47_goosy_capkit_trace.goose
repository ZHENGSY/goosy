// Library-level capability provenance tracing and deterministic mock clock
// using the ordinary capkit package; language-level capability contracts are
// unchanged and still enforced statically.
import capkit from "../packages/capkit";

cap Clock;

fn Clock::now() -> u64 uses { Clock } { return 100; }
fn MockClock::now() -> u64 {
    capkit::record("Clock", "now", "MockClock");
    return capkit::test_clock_now();
}

fn stamp() -> u64 uses { Clock } { return Clock::now(); }

fn main() uses { Clock } {
    capkit::reset();
    capkit::set_test_clock(42);
    let real = stamp();
    var fake: u64 = 0;
    provide { Clock = MockClock } {
        fake = Clock::now();
        fn nested() -> u64 uses { Clock } { return Clock::now(); }
        fake = fake + nested();
    }
    print(real, " ", fake, " ", capkit::count());
    var rep: u8[>..] = [];
    capkit::report(rep);
    print(rep[..]);
}
