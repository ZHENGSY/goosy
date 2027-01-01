// Static capability provision: a function-header `provide` binds an
// implementation for the function body and its nested functions, while a local
// `provide { ... } { ... }` block scopes the redirection lexically. Calls are
// redirected at compile time; no runtime layer or dispatch table exists.
cap Clock;
cap Fs;

fn Clock::now() uses Clock -> u64 { return 100; }
fn Fs::write(v: u64) uses Fs -> u64 { return v + 1; }

fn MockClock::now() -> u64 { return 7; }
fn MockFs::write(v: u64) -> u64 { return v + 2; }

fn pure_save(v: u64) provide Clock = MockClock, Fs = MockFs -> u64 {
    return Fs::write(v) + Clock::now();
}

fn main() uses Clock, Fs {
    let real = Fs::write(5) + Clock::now();
    var local: u64 = 0;
    provide { Clock = MockClock, Fs = MockFs } {
        local = Fs::write(5) + Clock::now();
    }
    print(real, " ", pure_save(5), " ", local);
}
