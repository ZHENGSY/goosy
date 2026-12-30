// Adapted from Blood 0.0.27's documented refinement example:
//   type Percent = u64 where self <= 100
// Blood checks `Percent.check(n)` at runtime and traps on an invalid
// constructor. Goosy's `where` predicates are compile-time-only: a constant
// bound to `Percent` is checked during type checking, while `percent_ok` below
// is an ordinary runtime predicate used only to mirror Blood's observable
// `.check` results in this sample.
import std;

type Percent = u64 where self <= 100;

// Blood's `.check` requires a runtime check; Goosy has no runtime refinement
// check, so this helper models the observable boolean result explicitly.
fn percent_ok(n: u64) -> bool {
    return n <= 100;
}

fn check_label(n: u64) -> u8[:] {
    if percent_ok(n) { return "some"; }
    return "none";
}

fn main() {
    print("check 50 -> ", check_label(50));
    print("check 101 -> ", check_label(101));
    let p: Percent = 75;
    print("constructed ", p == 75, " ok");
}
