// Capability Bundle normalization: nested bundles and different member orders
// expand to the same normalized capability set for uses checking.
cap A;
cap B;
cap C;
cap BC = { B, C };
cap N1 = { A, B, C };
cap N2 = { C, A, BC };
cap N3 = { A, BC };

fn A::touch() -> u64 uses { A } { return 1; }
fn B::touch() -> u64 uses { B } { return 2; }
fn C::touch() -> u64 uses { C } { return 3; }

fn one() -> u64 uses { N1 } { return A::touch() + B::touch() + C::touch(); }
fn two() -> u64 uses { N2 } { return A::touch() + B::touch() + C::touch(); }
fn three() -> u64 uses { N3 } { return A::touch() + B::touch() + C::touch(); }

fn main() uses { N1 } {
    print(one(), " ", two(), " ", three(), "\n");
}
