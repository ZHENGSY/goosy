// error: value 13 does not satisfy the refinement of type Month
type Month = u8 where self >= 1 && self <= 12;

fn main() {
    let bad: u8 = 13;
    let m: Month = bad;
    print(m, "\n");
}
