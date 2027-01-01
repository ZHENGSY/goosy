// Capability Bundle normalization: nested bundles and different member orders
// expand to the same normalized capability set for uses checking.
cap A;
cap B;
cap C;
cap BC = { B, C };
cap N1 = { A, B, C };
cap N2 = { C, A, BC };
cap N3 = { A, BC };

fn A::touch() uses A -> u64 { return 1; }
fn B::touch() uses B -> u64 { return 2; }
fn C::touch() uses C -> u64 { return 3; }

fn one() uses N1 -> u64 { return A::touch() + B::touch() + C::touch(); }
fn two() uses N2 -> u64 { return A::touch() + B::touch() + C::touch(); }
fn three() uses N3 -> u64 { return A::touch() + B::touch() + C::touch(); }

fn main() uses N1 {
    print(one(), " ", two(), " ", three(), "\n");
}
