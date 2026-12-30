// Adapted from Blood 0.0.27 example cli/main.blood. Blood derives `cli.Command`
// parsing; this Goosy sample writes the small parser directly and serves it
// through capability contracts. A nested helper is used so lexical `provide`
// redirects its Env and Stdio calls to the test layers.
import std;

cap Env;
cap Stdio;

var MOCK_ARGS: u8[..128] = [];
var CAPTURE: u8[>..] = [];

fn Env::args_line() -> u8[:] uses { Env } {
    return "prog";
}

fn Stdio::write_out(text: u8[:]) uses { Stdio } {
    print(text);
}

fn TestEnv::set_args(line: u8[:]) {
    MOCK_ARGS.clear();
    MOCK_ARGS.append(line);
}

fn TestEnv::args_line() -> u8[:] {
    return MOCK_ARGS[..];
}

fn Capture::write_out(text: u8[:]) {
    CAPTURE.append(text);
}

var PARSED_COUNT: i64 = 0;
var PARSED_NAMES: i64 = 0;
var PARSED_FIRST: u8[..32] = [];

fn mock_cli(line: u8[:]) -> i64 provide { Env = TestEnv, Stdio = Capture } {
    TestEnv::set_args(line);
    CAPTURE.clear();

    fn run_cli() -> i64 uses { Env, Stdio } {
        PARSED_COUNT = 1;
        PARSED_NAMES = 0;
        PARSED_FIRST.clear();

        let parts = split(Env::args_line(), ' ');
        var i = 1;
        while i < parts.len {
            let arg = parts[i];
            if arg.len == 0 {
                i += 1;
            } else if compare(arg, "-n") == 0 || compare(arg, "--count") == 0 {
                if i + 1 >= parts.len { return 2; }
                let n, ok = parse_int(parts[i + 1]);
                if !ok || n < 0 { return 2; }
                PARSED_COUNT = n;
                i += 2;
            } else if arg[0] == '-' {
                return 2;
            } else {
                if PARSED_NAMES == 0 {
                    PARSED_FIRST.clear();
                    PARSED_FIRST.append(arg);
                }
                PARSED_NAMES += 1;
                var k = 0;
                while k < PARSED_COUNT {
                    Stdio::write_out(str("hello, ", arg, "\n"));
                    k++;
                }
                i += 1;
            }
        }
        return 0;
    }

    return run_cli();
}

fn main() {
    let code = mock_cli("prog -n 2 ana bob");
    print("parsed count=", PARSED_COUNT, " names=", PARSED_NAMES);
    print("first=", PARSED_FIRST);
    print("cli exit=", code);
    print(CAPTURE[..CAPTURE.len - 1]);

    let code2 = mock_cli("prog cy");
    print("default exit=", code2);
    print(CAPTURE[..CAPTURE.len - 1]);

    let code3 = mock_cli("prog -n");
    print("bad exit=", code3);
}
