// Scalar refinement types: `where` predicates are checked at compile time on
// constants and immutable constants-foldable values. The runtime layout stays
// exactly the base scalar's; there is no runtime refinement trap.
type Month = u8 where self >= 1 && self <= 12;
type SmallMonth = Month where self <= 6;
type Ratio = f64 where self >= 0.0 && self <= 1.0;
type Flag = bool where self;

fn quarter(m: Month) -> u8 {
    return (m - 1) / 3 + 1;
}

fn take_small(s: SmallMonth) -> u8 {
    return s;
}

fn main() {
    let m: Month = 12;
    let small: SmallMonth = 6;
    let ratio: Ratio = 0.5;
    let flag: Flag = true;
    print(m, " ", small, " ", quarter(5), " ", take_small(small), " ",
          ratio, " ", flag);
}
