// Adapted from Blood 0.0.27 example top3.blood: parse `name,score` lines, sum
// in a dictionary, rank rows, and run the program under Blood-style test
// layers. Goosy's lexical `provide` redirects Env, Fs, and Stdio calls in the
// nested `run_program` helper; its mock state is plain static data.
import std;
import dictionary;

cap Env;
cap Fs;
cap Stdio;

fn Env::get(name: u8[:], out: u8[>..]&) -> bool uses { Env } {
    return false;
}

fn Fs::read_text(path: u8[:], out: u8[>..]&) -> bool uses { Fs } {
    return false;
}

fn Stdio::write_out(text: u8[:]) uses { Stdio } {
    print(text);
}

var MOCK_PATH: u8[..64] = [];
var MOCK_TEXT: u8[>..] = [];
var MOCK_HAS: bool = false;

fn MemFs::reset() {
    MOCK_PATH.clear();
    MOCK_TEXT.clear();
    MOCK_HAS = false;
}

fn MemFs::write_text(path: u8[:], text: u8[:]) -> bool {
    if path.len > MOCK_PATH.cap { return false; }
    MOCK_PATH.clear();
    MOCK_PATH.append(path);
    MOCK_TEXT.clear();
    MOCK_TEXT.append(text);
    MOCK_HAS = true;
    return true;
}

fn MemFs::read_text(path: u8[:], out: u8[>..]&) -> bool {
    if !MOCK_HAS || compare(MOCK_PATH[..], path) != 0 { return false; }
    out.append(MOCK_TEXT);
    return true;
}

var TEST_ENV_KEY: u8[..32] = [];
var TEST_ENV_VALUE: u8[..64] = [];
var TEST_ENV_SET: bool = false;

fn TestEnv::reset() {
    TEST_ENV_KEY.clear();
    TEST_ENV_VALUE.clear();
    TEST_ENV_SET = false;
}

fn TestEnv::set(key: u8[:], value: u8[:]) {
    TEST_ENV_KEY.clear();
    TEST_ENV_KEY.append(key);
    TEST_ENV_VALUE.clear();
    TEST_ENV_VALUE.append(value);
    TEST_ENV_SET = true;
}

fn TestEnv::get(name: u8[:], out: u8[>..]&) -> bool {
    if TEST_ENV_SET && compare(TEST_ENV_KEY[..], name) == 0 {
        out.append(TEST_ENV_VALUE);
        return true;
    }
    return false;
}

var CAPTURE: u8[>..] = [];

fn Capture::write_out(text: u8[:]) {
    CAPTURE.append(text);
}

struct Entry { name: const u8[:], total: i64 }

// Sum scores per name from `name,score` lines; blank lines are skipped.
fn top3(text: u8[:], out: u8[>..]&) -> bool {
    var sums = dictionary<const u8[:], i64> {};
    each_split(text, '\n') {
        let line = trim(it);
        if line.len > 0 {
            let comma = find(line, ",");
            if comma < 0 { return false; }
            let name = trim(line[..comma]);
            let score_text = trim(line[comma + 1..]);
            if name.len == 0 { return false; }
            let score, ok = parse_int(score_text);
            if !ok { return false; }
            sums.update(name, 0) { it += score; };
        }
    };
    var rows: Entry[>..] = [];
    sums.each() { name, total => rows.push(Entry { name: name, total: total }); };
    sort(rows) { a, b => a.total > b.total || (a.total == b.total && compare(a.name, b.name) < 0) };
    var shown = 0;
    for row in rows {
        if shown >= 3 { break; }
        format(out, row.name, " ", row.total, "\n");
        shown++;
    }
    return true;
}

fn mock_main(enabled: bool) -> i64 provide { Env = TestEnv, Fs = MemFs, Stdio = Capture } {
    TestEnv::reset();
    MemFs::reset();
    CAPTURE.clear();
    if enabled {
        TestEnv::set("SCORES", "/scores.csv");
        MemFs::write_text("/scores.csv", "ann,5\nbob,9\n");
    }

    fn run_program() -> i64 uses { Env, Fs, Stdio } {
        var path: u8[>..] = [];
        if !Env::get("SCORES", path) { path.append("scores.csv"); }
        var text: u8[>..] = [];
        if !Fs::read_text(path, text) {
            Stdio::write_out(str("I/O error: ", path, "\n"));
            return 1;
        }
        var out: u8[>..] = [];
        if !top3(text, out) { return 2; }
        Stdio::write_out(out);
        return 0;
    }

    return run_program();
}

fn main() {
    var good: u8[>..] = [];
    let ok = top3("ann,5\nbob,3\nann,4\ncy,10\ndee,1\n", good);
    print("top3 ok=", ok);
    print(good[..good.len - 1]);
    var bad: u8[>..] = [];
    let bad_ok = top3("ann,x\n", bad);
    print("bad ok=", bad_ok);

    let code = mock_main(true);
    print("main exit=", code);
    print(CAPTURE[..CAPTURE.len - 1]);

    let missing = mock_main(false);
    print("missing exit=", missing);
}
