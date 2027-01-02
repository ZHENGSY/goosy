// Dedicated global stacks: a resizable global array and a reusable pool's
// element and freelist stacks are reported individually in dedicatedEntries
// and appear after the indexed regions in runtime watermark records.
var grow: u8[>..] = [1, 2, 3];
reusable var pool: i64[>..] = [10, 20];
var sink: u8 = 0;

fn main() {
    grow.push(4);
    let r = &pool[0];
    pool[0] = r * 2;
    var fixed: u8[8192];
    fixed[0] = (grow.len as u8) + (pool[0] as u8);
    sink = fixed[0];
    print(sink);
}
