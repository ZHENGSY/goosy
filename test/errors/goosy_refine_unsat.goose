// error: refinement type Impossible has an unsatisfiable predicate for its base scalar type
type Month = u8 where self >= 1 && self <= 12;
type Impossible = Month where self >= 13;

fn main() {}
