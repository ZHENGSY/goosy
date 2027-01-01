// Named capability bundles compose requirements and normalize to a flat,
// duplicate-free capability set. Order and nesting do not matter; one bundle
// provide binding expands conformance checking to every member implementation.
cap Clock;
cap Fs;
cap Net;
cap Io = { Clock, Fs };
cap Full = { Io, Net };
cap N1 = { Clock, Fs, Net };
cap N2 = { Net, Io };

fn Clock::now() uses Clock -> u64 { return 100; }
fn Fs::write(v: u64) uses Fs -> u64 { return v + 1; }
fn Net::ping() uses Net -> u64 { return 30; }

fn MockFull::now() -> u64 { return 7; }
fn MockFull::write(v: u64) -> u64 { return v + 2; }
fn MockFull::ping() -> u64 { return 40; }

fn save(v: u64) uses Io -> u64 { return Fs::write(v) + Clock::now(); }
fn fetch(v: u64) uses Full -> u64 { return save(v) + Net::ping(); }

fn test_fetch(v: u64) provide Full = MockFull -> u64 {
    return Fs::write(v) + Clock::now() + Net::ping();
}

fn same1() uses N1 -> u64 { return Clock::now() + Fs::write(1) + Net::ping(); }
fn same2() uses N2 -> u64 { return Clock::now() + Fs::write(1) + Net::ping(); }

fn main() uses Full {
    print(save(5), " ", fetch(5), " ", test_fetch(5), " ",
          same1(), " ", same2());
}
