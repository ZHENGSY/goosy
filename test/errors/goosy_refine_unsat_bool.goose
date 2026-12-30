// error: refinement type Both has an unsatisfiable predicate (no boolean value satisfies it)
type Both = bool where self && !self;

fn main() {}
