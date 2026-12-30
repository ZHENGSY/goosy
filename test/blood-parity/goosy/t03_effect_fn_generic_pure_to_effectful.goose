// Adapted from Blood tests/golden/t03_effect_fn_generic_pure_to_effectful.blood.
// A pure function value is accepted where an effectful handle is expected.
// The generic callee declares the capability in its own `uses`.
// EXPECT: 42
cap IO;

fn IO::print_val(x: i64) uses { IO } {
    print(x);
}
fn StdIO::print_val(x: i64) {
    print(x);
}

fn apply_io<F>() -> i64 uses { IO } {
    return F();
}

fn pure_producer() -> i64 {
    return 42;
}

fn main() provide { IO = StdIO } {
    let result: i64 = apply_io(pure_producer);
    print(result);
}
