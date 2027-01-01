// Lexical Provision Boundary: direct calls in a provide block and nested
// functions declared inside it are redirected; a separately checked top-level
// helper keeps its original binding; the outer binding is restored after the
// block. Header `provide` follows the same boundary for the function body.
cap Clock;

fn Clock::now() uses Clock -> u64 { return 100; }
fn MockClock::now() -> u64 { return 7; }

fn helper() uses Clock -> u64 { return Clock::now(); }

fn header_provided() provide Clock = MockClock -> u64 {
    fn nested() uses Clock -> u64 { return Clock::now(); }
    return Clock::now() + nested();
}

fn main() uses Clock {
    let before = helper();
    var local: u64 = 0;
    provide { Clock = MockClock } {
        local = Clock::now();
        fn nested() uses Clock -> u64 { return Clock::now(); }
        local = local + nested();
    }
    print(before, " ", local, " ", helper(), " ", header_provided(), " ",
          Clock::now());
}
