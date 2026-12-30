// Adapted from Blood tests/golden/t06_err_unhandled_effect.blood.
// error: call to do_logging requires capability Logger, which is not declared in the uses of main and not provided here
// Calling an effectful function from main without uses or provide fails.
cap Logger;

fn Logger::log(msg: i64) uses { Logger } {}
fn do_logging() uses { Logger } {
    Logger::log(42);
}

fn main() {
    do_logging();
}
