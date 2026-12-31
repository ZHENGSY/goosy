// error: function value passed to F uses capability Fs, which exceeds its bound uses { Clock }
cap Clock;
cap Fs;

fn Fs::touch() -> u64 uses { Fs } { return 1; }

fn apply<F: fn() -> u64 uses { Clock }>() -> u64 uses { F } {
    return F();
}

fn main() {
    print(apply(Fs::touch), "\n");
}
