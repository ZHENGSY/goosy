// error: call to tick requires capability Clock
cap Clock;

fn Clock::now() -> u64 uses { Clock } { return 10; }
coro fn tick() yield u64 uses { Clock } { yield Clock::now(); }

fn main() {
    var c = tick {};
    let v = resume(c);
    print(v, "\n");
}
