// Goosy counterpart to Blood's runtime `Percent(101)` trap: the same invalid
// constant is rejected at compile time because Goosy refinements are static.
type Percent = u64 where self <= 100;

fn main() {
    let bad: Percent = 101;
    print(bad, "\n");
}
