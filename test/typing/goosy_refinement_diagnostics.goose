// warning: refinement type Month2 predicate does not narrow base refinement type Month
// warning: refinement type NonNeg predicate accepts every value of its base scalar type
// warning: refinement type TrueFlag predicate accepts every value of bool
type Month = u8 where self >= 1 && self <= 12;
type Month2 = Month where self >= 1 && self <= 12;
type NonNeg = u8 where self >= 0;
type TrueFlag = bool where self || !self;

fn main() {
    let m: Month = 12;
    print(m, "\n");
}
