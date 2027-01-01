// A small deployment harness that combines most Goosy features in one program:
// capability interfaces with refined contracts, capability bundles, header and
// local provide, the lexical provision boundary, effect-polymorphic wrappers,
// contextual bounds, trailing block values, defer cleanup, and capkit tracing
// with a deterministic test clock and in-memory filesystem.
import capkit;

type Port = u32 where self > 0 && self < 65536;
type Month = u8 where self >= 1 && self <= 12;

cap Clock {
    fn now() -> u64;
}
cap Fs {
    fn write(path: const u8[:], data: const u8[:]) -> bool;
}
cap Net {
    fn connect(port: Port) -> Port;
}

cap Io = { Clock, Fs };
cap Full = { Io, Net };
cap Test = { Full };

fn Clock::now() uses Clock -> u64 { return 1000; }
fn Fs::write(path: const u8[:], data: const u8[:]) uses Fs -> bool {
    return path.len > 0 && data.len > 0;
}
fn Net::connect(p: Port) uses Net -> Port { return p; }

// One test namespace implements the whole Full bundle.
fn TestNs::now() -> u64 {
    capkit::record("Clock", "now", "TestNs");
    return capkit::test_clock_now();
}
fn TestNs::write(path: const u8[:], data: const u8[:]) -> bool {
    capkit::record("Fs", "write", "TestNs");
    return capkit::fs_write(path, data);
}
fn TestNs::connect(p: Port) -> Port {
    capkit::record("Net", "connect", "TestNs");
    return p;
}

// Authentic service path: the caller must declare the bundle it may use.
fn deploy(port: Port, month: Month, payload: const u8[:]) uses Full -> u64 {
    let t = Clock::now();
    if Fs::write("deploy.log", payload) && Net::connect(port) == port {
        return t + month;
    }
    return 0;
}

// Header provide wires a test path without rewriting separately checked helpers.
fn test_deploy(port: Port, payload: const u8[:]) provide Test = TestNs -> bool {
    let t = Clock::now();
    let ok = Fs::write("deploy.log", payload);
    let p = Net::connect(port);
    return t == capkit::test_clock_now() && ok && p == port;
}

// Effect-polymorphic wrapper: accepts any strategy bounded by `uses Clock`.
fn twice<F: fn() uses Clock -> u64>() uses F -> u64 {
    let first = F();
    let second = F();
    if first != second { return second; }
    return first;
}

// Trailing-block strategy value and local provide in one lexical scope.
fn local_scope() uses Full -> u64 {
    var total: u64 = 0;
    provide { Full = TestNs } {
        let a = twice() { Clock::now() };
        fn nested() uses Clock -> u64 { return Clock::now(); }
        total = a + nested();
    }
    return total;
}

fn main() uses Full {
    capkit::reset();
    capkit::set_test_clock(42);

    // Production path.
    let prod_time = deploy(443, 12, "release-1");

    // Header-provided test path.
    let test_ok = test_deploy(8080, "dry-run");

    // Function-value strategies: one pure mock, one capability-using operation.
    let prod_strategy = twice(Clock::now);
    let mock_strategy = twice(TestNs::now);

    // Local provide + boundary: the helper keeps its original Clock.
    let local_total = local_scope();
    let prod_again = deploy(443, 1, "release-2");

    // Explicitly validated runtime input for a refined type.
    var raw_port: u32 = 0;
    if raw_port < 1 { raw_port = 8080; }
    let port: Port = raw_port;

    defer { print("cleanup events ", capkit::count()); }
    print("prod ", prod_time, " test ", test_ok, " strategies ",
          prod_strategy, " ", mock_strategy);
    print("local ", local_total, " prod_again ", prod_again, " port ", port,
          " clock ", capkit::test_clock_now());
    var events: u8[>..] = [];
    capkit::report(events);
    print(events[..]);
}
