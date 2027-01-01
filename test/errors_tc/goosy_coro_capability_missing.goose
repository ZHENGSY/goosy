// error: call to tick requires capability Clock
cap Clock;

fn Clock::now() uses Clock -> u64 { return 10; }
coro fn tick() uses Clock yield u64 { yield Clock::now(); }

fn main() {
    var c = tick {};
    let v = resume(c);
    print(v, "\n");
}
