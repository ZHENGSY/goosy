// Adapted from Blood 0.0.27 examples: hello.blood, memfs.blood, and defer.blood.
// Blood's `needs { std.sys.Fs }` / `provide { std.sys.MemFs }` become Goosy's
// compile-time `cap` / `uses` / lexical `provide`. Host and mock namespaces hold
// ordinary Goosy data, so no handler frame or runtime dispatch is generated.
import std;

cap Fs;
cap Stdio;
cap Clock;
cap Env;

var HOST_PATH: u8[..64] = [];
var HOST_TEXT: u8[..256] = [];
var HOST_HAS: bool = false;

fn Fs::write_text(path: u8[:], text: u8[:]) -> bool uses { Fs } {
    if path.len > HOST_PATH.cap || text.len > HOST_TEXT.cap { return false; }
    HOST_PATH.clear();
    HOST_PATH.append(path);
    HOST_TEXT.clear();
    HOST_TEXT.append(text);
    HOST_HAS = true;
    return true;
}

fn Fs::append_text(path: u8[:], text: u8[:]) -> bool uses { Fs } {
    if !HOST_HAS || compare(HOST_PATH[..], path) != 0 { return false; }
    if HOST_TEXT.len + text.len > HOST_TEXT.cap { return false; }
    HOST_TEXT.append(text);
    return true;
}

fn Fs::read_text(path: u8[:], out: u8[>..]&) -> bool uses { Fs } {
    if !HOST_HAS || compare(HOST_PATH[..], path) != 0 { return false; }
    out.append(HOST_TEXT);
    return true;
}

var MOCK_PATH: u8[..64] = [];
var MOCK_TEXT: u8[..256] = [];
var MOCK_HAS: bool = false;

fn MemFs::reset() {
    MOCK_PATH.clear();
    MOCK_TEXT.clear();
    MOCK_HAS = false;
}

fn MemFs::write_text(path: u8[:], text: u8[:]) -> bool {
    if path.len > MOCK_PATH.cap || text.len > MOCK_TEXT.cap { return false; }
    MOCK_PATH.clear();
    MOCK_PATH.append(path);
    MOCK_TEXT.clear();
    MOCK_TEXT.append(text);
    MOCK_HAS = true;
    return true;
}

fn MemFs::append_text(path: u8[:], text: u8[:]) -> bool {
    if !MOCK_HAS || compare(MOCK_PATH[..], path) != 0 { return false; }
    if MOCK_TEXT.len + text.len > MOCK_TEXT.cap { return false; }
    MOCK_TEXT.append(text);
    return true;
}

fn MemFs::read_text(path: u8[:], out: u8[>..]&) -> bool {
    if !MOCK_HAS || compare(MOCK_PATH[..], path) != 0 { return false; }
    out.append(MOCK_TEXT);
    return true;
}

fn Stdio::write_out(text: u8[:]) uses { Stdio } {
    print(text);
}

var CAPTURE: u8[>..] = [];

fn Capture::write_out(text: u8[:]) {
    CAPTURE.append(text);
}

var CLOCK_NOW: u64 = 0;
fn Clock::now() -> u64 uses { Clock } { return CLOCK_NOW; }

var TEST_CLOCK_NOW: u64 = 0;
fn TestClock::now() -> u64 { return TEST_CLOCK_NOW; }
fn TestClock::advance(delta: u64) { TEST_CLOCK_NOW += delta; }

var TEST_ENV_KEY: u8[..32] = [];
var TEST_ENV_VALUE: u8[..64] = [];
var TEST_ENV_SET: bool = false;
var TEST_ENV_COUNT: u64 = 0;

fn Env::get(name: u8[:], out: u8[>..]&) -> bool uses { Env } {
    return false;
}

fn TestEnv::get(name: u8[:], out: u8[>..]&) -> bool {
    if TEST_ENV_SET && compare(TEST_ENV_KEY[..], name) == 0 {
        out.append(TEST_ENV_VALUE);
        return true;
    }
    return false;
}

fn TestEnv::set(key: u8[:], value: u8[:]) {
    TEST_ENV_KEY.clear();
    TEST_ENV_KEY.append(key);
    TEST_ENV_VALUE.clear();
    TEST_ENV_VALUE.append(value);
    TEST_ENV_SET = true;
    TEST_ENV_COUNT += 1;
}

fn TestEnv::var_count() -> u64 { return TEST_ENV_COUNT; }

fn TestEnv::reset() {
    TEST_ENV_KEY.clear();
    TEST_ENV_VALUE.clear();
    TEST_ENV_SET = false;
    TEST_ENV_COUNT = 0;
}

fn greet(name: u8[:], out: u8[>..]&) {
    format(out, "hello, ", name);
}

fn run_memfs_tests() provide { Fs = MemFs, Stdio = Capture, Clock = TestClock, Env = TestEnv } {
    MemFs::reset();
    TEST_CLOCK_NOW = 0;
    TestEnv::reset();
    CAPTURE.clear();

    fn round_trip() -> bool uses { Fs } {
        if !Fs::write_text("/a.txt", "hi") { return false; }
        var first: u8[>..] = [];
        if !Fs::read_text("/a.txt", first) { return false; }
        if compare(first, "hi") != 0 { return false; }
        if !Fs::append_text("/a.txt", "!") { return false; }
        var second: u8[>..] = [];
        if !Fs::read_text("/a.txt", second) { return false; }
        return compare(second, "hi!") == 0;
    }

    if !round_trip() { print("round trip failed"); return; }
    var text: u8[>..] = [];
    let ok = Fs::read_text("/a.txt", text);
    if ok { print("read: ", text); }

    Stdio::write_out("hi");
    print("stdout: ", CAPTURE);

    let before = Clock::now();
    TestClock::advance(5);
    let after = Clock::now();
    print("clock: ", before, " ", after);

    var mode: u8[>..] = [];
    let had_mode = Env::get("MODE", mode);
    TestEnv::set("MODE", "test");
    var mode2: u8[>..] = [];
    let has_mode = Env::get("MODE", mode2);
    print("env: ", had_mode, " ", has_mode, " ", mode2, " count=", TestEnv::var_count());
}

fn run_fresh() -> u64 provide { Env = TestEnv } {
    TestEnv::reset();
    var mode: u8[>..] = [];
    let has = Env::get("MODE", mode);
    if has { return TestEnv::var_count() + 1; }
    return TestEnv::var_count();
}

var DEFER_LOG: i64[>..] = [];

fn deferred_log(should_fail: bool) -> bool {
    var failed = false;
    defer DEFER_LOG.push(1);
    defer DEFER_LOG.push(2);
    defer { if failed { DEFER_LOG.push(3); } };
    if should_fail { failed = true; return false; }
    return true;
}

fn main() {
    var hello: u8[>..] = [];
    greet("world", hello);
    print("hello: ", hello);
    run_memfs_tests();
    print("fresh: count=", run_fresh());
    DEFER_LOG.clear();
    deferred_log(false);
    print("defer ok: ", DEFER_LOG[0], " ", DEFER_LOG[1]);
    DEFER_LOG.clear();
    deferred_log(true);
    print("defer fail: ", DEFER_LOG[0], " ", DEFER_LOG[1], " ", DEFER_LOG[2]);
}
