// Lexical Provision Boundary:
// - direct Clock::now inside the provide block is redirected;
// - a nested function declared in the block inherits the binding;
// - a separately checked top-level helper keeps its original binding;
// - after the block the outer binding is restored.
cap Clock;

fn Clock::now() -> u64 uses { Clock } { return 100; }
fn MockClock::now() -> u64 { return 7; }
fn helper() -> u64 uses { Clock } { return Clock::now(); }

fn main() uses { Clock } {
    var fake: u64 = 0;
    provide { Clock = MockClock } {
        fake = Clock::now();
        fn nested() -> u64 uses { Clock } { return Clock::now(); }
        fake = fake + nested();
    }
    print(helper(), " ", fake, " ", Clock::now(), "\n");
}
