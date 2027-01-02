// Three-state classification fixture: a static limited capacity is bounded,
// a variable-length array and a runtime-capacity limited array are unknown,
// and a growable array is unbounded.
var sink: u8 = 0;

fn main() {
    var fixedlim: u8[..16384] = [];
    fixedlim.push(1);
    var runtimecap: u8[..] = [1, 2];
    var vararr: u8[] = [1, 2, 3];
    var dyn: u8[>..] = [1];
    dyn.push(2);
    sink = (fixedlim.len + runtimecap.len + vararr.len + dyn.len) as u8;
}
