// Capability interfaces declare operation signatures explicitly. Default
// implementations live in the capability namespace; provide targets may be
// any namespace whose functions match the interface.
cap Clock {
    fn now() -> u64;
}
cap Fs {
    fn write(value: u64) -> u64;
}
cap Io = { Clock, Fs };

fn Clock::now() -> u64 uses { Clock } { return 100; }
fn Fs::write(v: u64) -> u64 uses { Fs } { return v + 1; }

fn MockIo::now() -> u64 { return 7; }
fn MockIo::write(v: u64) -> u64 { return v + 2; }

fn save(v: u64) -> u64 uses { Io } { return Fs::write(v) + Clock::now(); }
fn test_save(v: u64) -> u64 provide { Io = MockIo } {
    return Fs::write(v) + Clock::now();
}

fn main() uses { Io } {
    print(save(5), " ", test_save(5), "\n");
}
