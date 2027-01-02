// runtime-define: GS_STACK_WATERMARK=1
// Under GS_STACK_WATERMARK a thread program reports on stderr, as it ends,
// each data stack's high-water mark and the simultaneous M_peak across thread
// programs. The program's own output is as without it.

fn main() {
    var fixed: u8[8192] = default<u8[8192]>();
    var dyn: u8[>..] = [1, 2, 3];
    fixed[0] = dyn.len as u8;
    print(fixed[0]);                     // 3
}
