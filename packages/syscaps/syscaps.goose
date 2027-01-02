// syscaps — an ordinary Goose package of production capability interfaces for
// a small, explicit subset of system authorities. Default implementations
// delegate to std/os; deterministic mock namespaces use capkit state and
// provenance logging. No heap, no runtime dispatch: callers wire providers
// statically with `uses` and `provide`.
namespace syscaps;
import std;
import os;
import capkit;

cap Clock {
    fn now() -> u64;
    fn monotonic() -> u64;
    fn delay_ms(ms: i64);
}

cap Fs {
    fn read(path: const u8[:], out: u8[>..]&) -> bool;
    fn write(path: const u8[:], data: const u8[:]) -> bool;
}

cap Env {
    fn get(key: const u8[:], out: u8[>..]&) -> bool;
    fn set(key: const u8[:], value: const u8[:]) -> bool;
}

cap Stdio {
    fn write(text: const u8[:]) -> bool;
    fn readln(out: u8[>..]&) -> bool;
}

cap Sys = { Clock, Fs, Env, Stdio };

// Default implementations: the live OS boundary behind std/os.

fn syscaps::Clock::now() uses syscaps::Clock -> u64 {
    return time_ns() as u64;
}

fn syscaps::Clock::monotonic() uses syscaps::Clock -> u64 {
    return clock_ns() as u64;
}

fn syscaps::Clock::delay_ms(ms: i64) uses syscaps::Clock {
    sleep_ms(ms);
}

fn syscaps::Fs::read(path: const u8[:], out: u8[>..]&) uses syscaps::Fs -> bool {
    return read_file(path, out);
}

fn syscaps::Fs::write(path: const u8[:], data: const u8[:]) uses syscaps::Fs -> bool {
    return write_file(path, data);
}

fn syscaps::Env::get(key: const u8[:], out: u8[>..]&) uses syscaps::Env -> bool {
    return env(key, out);
}

// std/os has no environment mutation; production reads only.
fn syscaps::Env::set(key: const u8[:], value: const u8[:]) uses syscaps::Env -> bool {
    return false;
}

fn syscaps::Stdio::write(text: const u8[:]) uses syscaps::Stdio -> bool {
    write_stdout(text);
    return true;
}

fn syscaps::Stdio::readln(out: u8[>..]&) uses syscaps::Stdio -> bool {
    return read_line(out);
}

// Deterministic mocks backed by capkit's shared test state. Each operation
// records `cap::op impl` so callers can assert provenance.

fn syscaps::MockClock::now() -> u64 {
    capkit::record("Clock", "now", "MockClock");
    return capkit::test_clock_now();
}

fn syscaps::MockClock::monotonic() -> u64 {
    capkit::record("Clock", "monotonic", "MockClock");
    return capkit::test_clock_now();
}

fn syscaps::MockClock::delay_ms(ms: i64) {
    capkit::record("Clock", "delay_ms", "MockClock");
    if ms > 0 { capkit::advance_test_clock(ms as u64); }
}

fn syscaps::MockFs::read(path: const u8[:], out: u8[>..]&) -> bool {
    capkit::record("Fs", "read", "MockFs");
    return capkit::fs_read(path, out);
}

fn syscaps::MockFs::write(path: const u8[:], data: const u8[:]) -> bool {
    capkit::record("Fs", "write", "MockFs");
    return capkit::fs_write(path, data);
}

fn syscaps::MockEnv::get(key: const u8[:], out: u8[>..]&) -> bool {
    capkit::record("Env", "get", "MockEnv");
    return capkit::env_get(key, out);
}

fn syscaps::MockEnv::set(key: const u8[:], value: const u8[:]) -> bool {
    capkit::record("Env", "set", "MockEnv");
    if key.len == 0 || key.len > 64 || value.len > 128 { return false; }
    capkit::env_set(key, value);
    return true;
}

fn syscaps::MockStdio::write(text: const u8[:]) -> bool {
    capkit::record("Stdio", "write", "MockStdio");
    return capkit::stdio_write(text);
}

// capkit captures output only; mock stdin is deterministic end-of-input.
fn syscaps::MockStdio::readln(out: u8[>..]&) -> bool {
    capkit::record("Stdio", "readln", "MockStdio");
    return false;
}
