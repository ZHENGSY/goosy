// Adapted from Blood tests/golden/t03_effect_accumulator.blood.
// Emit values 1..5 into a running total; the expected sum is 15. The state is
// ordinary static data in the mock implementation, not a runtime handler.
// EXPECT: 15
cap Emit;

var total: i64 = 0;

fn Emit::emit(val: i64) uses { Emit } {}
fn Accumulator::emit(val: i64) {
    total = total + val;
}

fn accumulated() -> i64 provide { Emit = Accumulator } {
    fn emit_range(n: i64) uses { Emit } {
        var i: i64 = 1;
        while i <= n {
            Emit::emit(i);
            i = i + 1;
        }
    }
    total = 0;
    emit_range(5);
    return total;
}

fn main() {
    print(accumulated());
}
