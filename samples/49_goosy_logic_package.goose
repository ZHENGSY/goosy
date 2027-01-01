// Logic/Datalog-style package example: binary facts, fixed-point transitive
// closure and neighbour queries using the ordinary `packages/logic` package.
import logic from "../packages/logic";

fn main() {
    logic::clear();
    logic::add(1, 2);
    logic::add(2, 3);
    logic::add(3, 4);
    logic::add(4, 5);
    let before = logic::count();
    let added = logic::transitive_closure();
    var out: u32[>..] = [];
    logic::neighbours(1, out);
    print(before, " ", added, " ", logic::count(), " ",
          logic::has(1, 5), " ", logic::has(4, 1));
    print("descendants ", out);
}
