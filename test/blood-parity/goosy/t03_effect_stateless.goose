// Adapted from Blood tests/golden/t03_effect_stateless.blood.
// A stateless handler discards all Log operations. Goosy's `provide` binds
// the capability to a pure implementation; the lexical helper is nested in
// the provider so its `Log::log` calls are statically redirected.
// EXPECT: 42
cap Log;

fn Log::log(val: i64) uses { Log } {
    print(val);
}

fn SilentLog::log(val: i64) {}

fn main() provide { Log = SilentLog } {
    fn compute_with_logging() -> i64 uses { Log } {
        Log::log(1);
        let a: i64 = 20;
        Log::log(a);
        let b: i64 = 22;
        Log::log(b);
        return a + b;
    }
    print(compute_with_logging());
}
