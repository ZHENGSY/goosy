// Refinement trust boundary: `where` predicates are checked on compile-time
// constants only. Runtime values, mutable variables, and capability results are
// accepted by a refined type without a runtime trap. Use ordinary validation,
// `requires`/`ensures`, or `guard` for untrusted runtime input.
type PositiveInt = i32 where self > 0;

cap Source {
    fn read() -> PositiveInt;
}

fn Source::read() uses Source -> PositiveInt {
    var runtime_value: i32 = -1;
    return runtime_value; // accepted: trusted contract, not a runtime proof
}

fn main() uses Source {
    let trusted: PositiveInt = Source::read();
    let constant: PositiveInt = 5;
    var validated: i32 = -7;
    if validated < 1 { validated = 1; }
    let accepted: PositiveInt = validated;
    print(trusted, " ", constant, " ", accepted);
}
