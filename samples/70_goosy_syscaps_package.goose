// syscaps package example: default system capability implementations delegate
// to std/os, while static `provide` blocks swap in deterministic capkit-backed
// mocks for Clock, Fs, Env and Stdio with no runtime dispatch.
import capkit;
import syscaps from "../packages/syscaps";

fn main() uses syscaps::Clock, syscaps::Fs, syscaps::Env, syscaps::Stdio {
    capkit::reset();
    var scratch: u8[>..] = [];
    let live_clock = syscaps::Clock::now() > 0;
    let live_read = syscaps::Fs::read("__syscaps_missing_file__", scratch);
    let live_env = syscaps::Env::get("__SYSCAPS_MISSING_ENV__", scratch);
    let live_write = syscaps::Stdio::write("live stdio\n");

    capkit::set_test_clock(40);
    var elapsed:      u64     = 0;
    var mock_file:    bool    = false;
    var mock_env_set: bool    = false;
    var mock_env_get: bool    = false;
    var mock_write:   bool    = false;
    var mock_eof:     bool    = false;
    var env_value:    u8[>..] = [];
    provide {
        syscaps::Clock = syscaps::MockClock,
        syscaps::Fs = syscaps::MockFs,
        syscaps::Env = syscaps::MockEnv,
        syscaps::Stdio = syscaps::MockStdio
    } {
        let t0 = syscaps::Clock::now();
        syscaps::Clock::delay_ms(5);
        elapsed = syscaps::Clock::monotonic() - t0;
        mock_file = syscaps::Fs::write("note.txt", "hello");
        mock_env_set = syscaps::Env::set("MODE", "test");
        mock_env_get = syscaps::Env::get("MODE", env_value);
        mock_write = syscaps::Stdio::write("mock out");
        var line: u8[>..] = [];
        mock_eof = syscaps::Stdio::readln(line);
    }

    var file_back: u8[>..] = [];
    let read_back = capkit::fs_read("note.txt", file_back);
    var captured: u8[>..] = [];
    capkit::stdio_output(captured);
    print("live ", live_clock, " ", live_read, " ", live_env, " ", live_write);
    print("mock elapsed ", elapsed, " file ", mock_file, " ", read_back,
          " env ", mock_env_set, " ", mock_env_get, " ", env_value[..]);
    print("stdio ", mock_write, " ", mock_eof, " ", captured[..],
          " events ", capkit::count());
    var report: u8[>..] = [];
    capkit::report(report);
    print(report[..report.len - 1]);
}
