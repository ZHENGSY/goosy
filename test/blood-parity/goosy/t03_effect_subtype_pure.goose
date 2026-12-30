// Adapted from Blood tests/golden/t03_effect_subtype_pure.blood.
// Pure <: effectful for function values: apply_io accepts both a pure and an
// effectful producer. The effectful call prints 99; both results are 42.
// EXPECT: 99
cap IO;

fn IO::print_val(x: i64) uses { IO } {
    print(x);
}
fn StdIO::print_val(x: i64) {
    print(x);
}

fn pure_producer() -> i64 { return 42; }
fn effectful_producer() -> i64 uses { IO } {
    IO::print_val(99);
    return 42;
}

fn apply_io<F>() -> i64 uses { IO } {
    return F();
}

fn main() provide { IO = StdIO } {
    let a: i64 = apply_io(effectful_producer);
    let b: i64 = apply_io(pure_producer);
    assert(a == 42);
    assert(b == 42);
}
