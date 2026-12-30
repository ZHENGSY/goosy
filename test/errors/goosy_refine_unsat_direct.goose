// error: refinement type Empty has an unsatisfiable predicate for its base scalar type
type Empty = u8 where self > 12 && self <= 12;

fn main() {}
