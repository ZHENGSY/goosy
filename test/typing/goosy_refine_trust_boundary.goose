// Refinement trust boundary: a non-constant runtime value is accepted as a
// refined type without a runtime check. A refinement alias on an external
// capability contract is a trusted static contract, not a runtime proof.
type PositiveInt = i32 where self > 0;

cap Source {
    fn read() -> PositiveInt;
}

fn Source::read() -> PositiveInt uses { Source } {
    var runtime_value: i32 = -1;
    return runtime_value; // accepted: refinements check compile-time constants only
}

fn main() uses { Source } {
    let x: PositiveInt = Source::read();
    print(x, "\n");
}
