// error: effect set A contains a cycle
cap A = { B };
cap B = { A };

fn main() {}
