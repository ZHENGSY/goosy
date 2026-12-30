// Adapted from Blood tests/golden/t03_effect_parametric_handlers.blood.
// Two handlers for one capability with different payload types: i32 values
// collect to 30 and i64 values collect to 300. Goosy maps parametric
// operations to ordinary overloading in the capability namespace.
// EXPECT: 30
// EXPECT: 300
cap Emit;

var sum_i32: i32 = 0;
var sum_i64: i64 = 0;

fn Emit::emit(value: i32) uses { Emit } {}
fn Emit::emit(value: i64) uses { Emit } {}

fn CollectI32::emit(value: i32) {
    sum_i32 = sum_i32 + value;
}
fn CollectI64::emit(value: i64) {
    sum_i64 = sum_i64 + value;
}

fn collect_i32() -> i32 provide { Emit = CollectI32 } {
    sum_i32 = 0;
    Emit::emit(10);
    Emit::emit(20);
    return sum_i32;
}

fn collect_i64() -> i64 provide { Emit = CollectI64 } {
    sum_i64 = 0;
    Emit::emit(100);
    Emit::emit(200);
    return sum_i64;
}

fn main() {
    print(collect_i32());
    print(collect_i64());
}
