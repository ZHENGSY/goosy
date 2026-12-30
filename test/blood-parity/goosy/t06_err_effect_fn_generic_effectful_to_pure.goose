// Adapted from Blood tests/golden/t06_err_effect_fn_generic_effectful_to_pure.blood.
// error: call to effectful_producer requires capability IO, which is not declared in the uses of apply_pure and not provided here
// Effectful function value passed to a generic callee with no capability contract.
cap IO;

fn IO::print_val(x: i64) uses { IO } {}
fn effectful_producer() -> i64 uses { IO } {
    IO::print_val(1);
    return 42;
}

fn apply_pure<F>() -> i64 {
    return F();
}

fn main() {
    print(apply_pure(effectful_producer));
}
