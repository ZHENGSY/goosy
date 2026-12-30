// Adapted from Blood tests/golden/t06_err_undeclared_effect.blood.
// error: call to Logger::log requires capability Logger, which is not declared in the uses of pure_function and not provided here
// A pure function may not perform/call an effectful operation.
cap Logger;

fn Logger::log(msg: i64) uses { Logger } {}

fn pure_function() -> i64 {
    Logger::log(42);
    return 0;
}

fn main() {
    print(pure_function());
}
