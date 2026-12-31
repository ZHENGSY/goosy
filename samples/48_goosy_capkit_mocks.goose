// Library-level capability mocks from capkit: a single MockBundle namespace
// implements a build-variant capability bundle with overloaded `write`
// operations, runtime provenance tracing, Fs/Env/Stdio mock state and a
// deterministic clock. Language-level contracts remain static and erased.
import capkit from "../packages/capkit";

cap Clock {
    fn now() -> u64;
}
cap Fs {
    fn write(path: const u8[:], data: const u8[:]) -> bool;
}
cap Env {
    fn get(key: const u8[:], out: u8[>..]&) -> bool;
}
cap Stdio {
    fn write(text: const u8[:]);
}

cap Test = { Clock, Fs, Env, Stdio };
cap Prod = { Test };

fn Clock::now() -> u64 uses { Clock } { return 100; }
fn Fs::write(path: const u8[:], data: const u8[:]) -> bool uses { Fs } {
    return path.len > 0 && data.len > 0;
}
fn Env::get(key: const u8[:], out: u8[>..]&) -> bool uses { Env } {
    return false;
}
fn Stdio::write(text: const u8[:]) uses { Stdio } {}

fn MockBundle::now() -> u64 {
    capkit::record("Clock", "now", "MockBundle");
    return capkit::test_clock_now();
}
fn MockBundle::write(path: const u8[:], data: const u8[:]) -> bool {
    capkit::record("Fs", "write", "MockBundle");
    return capkit::fs_write(path, data);
}
fn MockBundle::get(key: const u8[:], out: u8[>..]&) -> bool {
    capkit::record("Env", "get", "MockBundle");
    return capkit::env_get(key, out);
}
fn MockBundle::write(text: const u8[:]) {
    capkit::record("Stdio", "write", "MockBundle");
    capkit::stdio_write(text);
}

fn run_prod() -> u64 uses { Prod } { return Clock::now(); }

fn main() uses { Prod } {
    capkit::reset();
    capkit::set_test_clock(7);
    capkit::env_set("MODE", "test");
    let real = run_prod();

    var mock_time: u64 = 0;
    var ok: bool = false;
    var env_ok: bool = false;
    var envout: u8[>..] = [];
    provide { Test = MockBundle } {
        mock_time = Clock::now();
        ok = Fs::write("note", "hello");
        env_ok = Env::get("MODE", envout);
        Stdio::write("hello");
    }

    var readback: u8[>..] = [];
    let read_ok = capkit::fs_read("note", readback);
    var captured: u8[>..] = [];
    capkit::stdio_output(captured);
    print(real, " ", mock_time, " ", ok, " ", env_ok, " ", read_ok);
    print("env ", envout[..], " capture ", captured[..], " events ", capkit::count());
    print("writes ", capkit::fs_writes(), " ", capkit::env_gets(), " ", capkit::stdio_count());
}
