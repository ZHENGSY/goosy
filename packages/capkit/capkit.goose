// capkit — an ordinary Goose package for library-level capability/provenance
// support. Nothing here is a language feature: it records runtime calls made
// by capability implementations and provides a small deterministic test clock.
namespace capkit;
import std;

var EVENT_LOG: u8[..2048] = [];
var EVENT_COUNT: u64 = 0;
var TEST_CLOCK: u64 = 0;

var FS_PATH: u8[..128] = [];
var FS_DATA: u8[..512] = [];
var FS_HAS: bool = false;
var FS_WRITES: u64 = 0;

var ENV_KEY: u8[..64] = [];
var ENV_VALUE: u8[..128] = [];
var ENV_HAS: bool = false;
var ENV_SETS: u64 = 0;
var ENV_GETS: u64 = 0;

var CAPTURE: u8[..512] = [];
var CAPTURE_WRITES: u64 = 0;

fn reset() {
    EVENT_LOG.clear();
    EVENT_COUNT = 0;
    TEST_CLOCK = 0;
    fs_reset();
    env_reset();
    stdio_reset();
}

fn fs_reset() {
    FS_PATH.clear();
    FS_DATA.clear();
    FS_HAS = false;
    FS_WRITES = 0;
}

fn fs_write(path: const u8[:], data: const u8[:]) -> bool {
    if path.len > FS_PATH.cap || data.len > FS_DATA.cap { return false; }
    FS_PATH.clear();
    FS_PATH.append(path);
    FS_DATA.clear();
    FS_DATA.append(data);
    FS_HAS = true;
    FS_WRITES += 1;
    return true;
}

fn fs_read(path: const u8[:], out: u8[>..]&) -> bool {
    if !FS_HAS || compare(FS_PATH[..], path) != 0 { return false; }
    out.append(FS_DATA[..]);
    return true;
}

fn fs_writes() -> u64 { return FS_WRITES; }

fn env_reset() {
    ENV_KEY.clear();
    ENV_VALUE.clear();
    ENV_HAS = false;
    ENV_SETS = 0;
    ENV_GETS = 0;
}

fn env_set(key: const u8[:], value: const u8[:]) {
    if key.len > ENV_KEY.cap || value.len > ENV_VALUE.cap { return; }
    ENV_KEY.clear();
    ENV_KEY.append(key);
    ENV_VALUE.clear();
    ENV_VALUE.append(value);
    ENV_HAS = true;
    ENV_SETS += 1;
}

fn env_get(key: const u8[:], out: u8[>..]&) -> bool {
    ENV_GETS += 1;
    if !ENV_HAS || compare(ENV_KEY[..], key) != 0 { return false; }
    out.append(ENV_VALUE[..]);
    return true;
}

fn env_sets() -> u64 { return ENV_SETS; }
fn env_gets() -> u64 { return ENV_GETS; }

fn stdio_reset() {
    CAPTURE.clear();
    CAPTURE_WRITES = 0;
}

fn stdio_write(text: const u8[:]) -> bool {
    if text.len > CAPTURE.cap - CAPTURE.len { return false; }
    CAPTURE.append(text);
    CAPTURE_WRITES += 1;
    return true;
}

fn stdio_count() -> u64 { return CAPTURE_WRITES; }
fn stdio_output(out: u8[>..]&) { out.append(CAPTURE[..]); }

fn reset_audit() {
    EVENT_LOG.clear();
    EVENT_COUNT = 0;
}

// Record one capability implementation call as `cap::op impl` on its own line.
fn record(cap: const u8[:], op: const u8[:], impl: const u8[:]) {
    EVENT_LOG.append(cap);
    EVENT_LOG.append("::");
    EVENT_LOG.append(op);
    EVENT_LOG.append(" ");
    EVENT_LOG.append(impl);
    EVENT_LOG.append("\n");
    EVENT_COUNT += 1;
}

fn count() -> u64 { return EVENT_COUNT; }

fn report(out: u8[>..]&) {
    out.append(EVENT_LOG[..]);
}

fn set_test_clock(v: u64) { TEST_CLOCK = v; }
fn advance_test_clock(delta: u64) { TEST_CLOCK += delta; }
fn test_clock_now() -> u64 { return TEST_CLOCK; }
