// Adapted from Blood tests/golden/t05_closure_effect_row.blood.
// A lexically nested function value may call an effectful function; its
// enclosing provider scope statically redirects both calls. Prints 42 and 7.
// EXPECT: 42
// EXPECT: 7
cap Log;

fn Log::log(msg: i64) uses { Log } {
    print(msg);
}
fn PrintLog::log(msg: i64) {
    print(msg);
}

fn run_with_log() provide { Log = PrintLog } {
    fn f() uses { Log } {
        Log::log(42);
        Log::log(7);
    }
    f();
}

fn main() {
    run_with_log();
}
