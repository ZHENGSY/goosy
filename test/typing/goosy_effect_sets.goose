// Named capability bundles (capability bundles) compose capabilities and can be
// provided by one implementation namespace when that namespace exposes every
// member's operations.
cap Clock;
cap Fs;
cap Net;
cap Io = { Clock, Fs };
cap Full = { Io, Net };

fn Clock::now() -> u64 uses { Clock } { return 100; }
fn Fs::write(v: u64) -> u64 uses { Fs } { return v + 1; }
fn Net::ping() -> u64 uses { Net } { return 30; }

fn MockFull::now() -> u64 { return 7; }
fn MockFull::write(v: u64) -> u64 { return v + 2; }
fn MockFull::ping() -> u64 { return 40; }

fn save(v: u64) -> u64 uses { Io } { return Fs::write(v) + Clock::now(); }
fn fetch(v: u64) -> u64 uses { Full } { return save(v) + Net::ping(); }

fn test_fetch(v: u64) -> u64 provide { Full = MockFull } {
    return Fs::write(v) + Clock::now() + Net::ping();
}

fn main() uses { Full } {
    print(save(5), " ", fetch(5), " ", test_fetch(5), "\n");
}
