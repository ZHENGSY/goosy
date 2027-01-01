cap Clock;
cap Fs;
cap Io = { Clock, Fs };

type Port = u32 where self > 0 && self < 65536;

extern fn c_now() uses Clock -> u64;

fn Clock::now() uses Clock -> u64 { return 100; }
fn MockClock::now() -> u64 { return 7; }
fn Fs::write(v: u64) uses Fs -> u64 { return v + 1; }

fn save(v: u64) uses Io -> u64 { return Fs::write(v) + Clock::now(); }

fn apply<F>() uses F -> u64 { return F(); }
fn bounded<F: fn() uses Clock -> u64>() uses F -> u64 { return F(); }
fn forward<F>() uses F -> u64 { return apply(F); }
fn pure() -> u64 { return apply(MockClock::now); }

fn with_provide(v: u64) provide Clock = MockClock uses Clock -> u64 {
    return Clock::now() + v;
}

fn port(p: Port) uses Clock -> u64 { return p + Clock::now(); }

fn main() uses Io {
    print(save(1), " ", apply(Clock::now), " ", bounded(MockClock::now),
          " ", forward(Clock::now), " ", pure(), " ", with_provide(2),
          " ", port(3), "\n");
}
