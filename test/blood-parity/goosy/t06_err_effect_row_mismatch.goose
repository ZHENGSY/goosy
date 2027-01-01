// Adapted from Blood tests/golden/t06_err_effect_row_mismatch.blood.
// error: call to needs_log requires capability Log, which is not declared in the uses of needs_state and not provided here
// A function declaring only State may not call a function requiring Log.
cap Log;
cap State;

fn Log::log(msg: i64) uses Log {}
fn State::get() uses State -> i64 { return 0; }

fn needs_log() uses Log -> i64 {
    Log::log(42);
    return 0;
}

fn needs_state() uses State -> i64 {
    return needs_log();
}

fn main() uses State {
    print(needs_state());
}
