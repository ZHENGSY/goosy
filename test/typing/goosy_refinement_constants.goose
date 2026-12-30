// Compile-time refinement checks propagate through immutable locals and
// constant expressions. Mutable values remain runtime values and are accepted
// without a runtime refinement check.
type Month = u8 where self >= 1 && self <= 12;
type Ratio = f64 where self >= 0.0 && self <= 1.0;

fn main() {
    let month: u8 = 12;
    let sum: u8 = 6 + 6;
    let ratio: f64 = 0.5;
    let m1: Month = month;
    let m2: Month = sum;
    var late: u8 = 13;
    let m3: Month = late;
    let r1: Ratio = ratio;
    print(m1, " ", m2, " ", m3, " ", r1, "\n");
}
