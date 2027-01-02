// runtime-define: GS_STACK_WATERMARK=1
// Sequential scopes reuse one data-stack slot: the static bound is the
// larger array's capacity (32768 bytes), not their sum, and the runtime
// region high-water mark is the maximum seen on that slot.
var sink: u8 = 0;

fn main() {
    {
        var a: u8[16384];
        a[0] = 1;
        sink = a[0];
    }
    {
        var b: u8[32768];
        b[0] = 2;
        sink = b[0];
    }
}
