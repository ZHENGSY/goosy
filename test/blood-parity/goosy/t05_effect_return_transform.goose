// Adapted from Blood tests/golden/t05_effect_return_transform.blood.
// First run doubles the body result (5 + 5 = 10 -> 20); second returns the
// number of tick operations (3). The return-clause arithmetic is explicit in
// the provider wrapper because Goosy's `provide` has no runtime return hook.
// EXPECT: 20
// EXPECT: 3
cap Reader;
cap Op;

var reader_value: i64 = 0;
var op_count: i64 = 0;

fn Reader::ask() -> i64 uses { Reader } { return 0; }
fn Op::tick() uses { Op } {}

fn WithValue::ask() -> i64 { return reader_value; }
fn CountOps::tick() { op_count = op_count + 1; }

fn run_double() -> i64 provide { Reader = WithValue } {
    reader_value = 5;
    let x: i64 = Reader::ask();
    return (x + 5) * 2;
}

fn run_count() -> i64 provide { Op = CountOps } {
    op_count = 0;
    Op::tick();
    Op::tick();
    Op::tick();
    return op_count;
}

fn main() {
    print(run_double());
    print(run_count());
}
