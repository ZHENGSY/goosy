// error: function value passed to F uses capability Fs, which exceeds its bound uses Clock
cap Clock;
cap Fs;

fn Fs::touch() uses Fs -> u64 { return 1; }

fn apply<F: fn() uses Clock -> u64>() uses F -> u64 {
    return F();
}

fn main() {
    print(apply(Fs::touch), "\n");
}
