// Capability declarations and `uses` authority contracts. Calls to a
// capability operation are rejected unless the caller declares the capability
// (or provides it lexically). `uses` is an explicit over-approximation and is
// completely erased at runtime.
cap Clock;
cap Fs;

fn Clock::now() uses Clock -> u64 { return 100; }
fn Fs::write(v: u64) uses Fs -> u64 { return v + 1; }

fn stamp() uses Clock -> u64 { return Clock::now(); }

fn save(v: u64) uses Fs, Clock -> u64 {
    return Fs::write(v) + Clock::now();
}

// Rejected: call to Clock::now requires capability Clock, which is not
// declared in the uses of pure and not provided here.
// fn pure() -> u64 { return Clock::now(); }

fn main() uses Clock, Fs {
    print(stamp(), " ", save(5));
}
