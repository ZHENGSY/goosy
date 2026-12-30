// Adapted from Blood tests/golden/t03_effect_scope_leak_cross.blood.
// Blood 0.2 fails its own "handler body performs an outer-handled effect"
// test (its documented GAP 3A). Goosy's lexical capability check accepts the
// nested effect chain when both capabilities are provided at the call site.
// This fixture is therefore a positive result in Goosy and prints both lines.
// EXPECT: logged:42
// EXPECT: emitted:42
cap Log;
cap Emit;

fn Log::log(val: i64) uses { Log } {
    print("logged:", val);
}
fn Emit::emit(val: i64) uses { Emit } {}

fn MockLog::log(val: i64) {
    print("logged:", val);
}
fn MockEmit::emit(val: i64) uses { Log } {
    Log::log(val);
    print("emitted:", val);
}

fn main() provide { Emit = MockEmit, Log = MockLog } {
    Emit::emit(42);
}
