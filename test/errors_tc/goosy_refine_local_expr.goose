// error: value 13 does not satisfy the refinement of type Month
type Month = u8 where self >= 1 && self <= 12;

fn main() {
    let base: u8 = 12;
    let m: Month = base + 1;
    print(m, "\n");
}
