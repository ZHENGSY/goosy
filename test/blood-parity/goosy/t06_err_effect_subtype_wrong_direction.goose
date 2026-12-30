// Adapted from Blood tests/golden/t06_err_effect_subtype_wrong_direction.blood.
// error: call to effectful_producer requires capability IO, which is not declared in the uses of apply_pure and not provided here
// Effect rows are directional: a pure function value is accepted where an
// effectful one is expected, but an effectful value is rejected where a pure
// one is expected.
cap IO;

fn IO::print_val(x: i64) uses { IO } {}
fn effectful_producer() -> i64 uses { IO } {
    IO::print_val(99);
    return 42;
}

fn apply_pure<F>() -> i64 {
    return F();
}

fn main() {
    print(apply_pure(effectful_producer));
}
