// Stack budgets from the compiler: a fixed-size window makes `main`'s data
// stack statically bounded, and the runtime watermark shows how much of that
// bound the executed path used.
//
// Inspect:  goosy check --memory-report samples/68_goosy_memory_budget.goose
// Observe:  goosy run --mem-profile=json samples/68_goosy_memory_budget.goose
// Gate:     python3 tools/memreport.py run --goosy build/goosy \
//               --src samples/68_goosy_memory_budget.goose \
//               --budget samples/68_goosy_memory_budget.budget.json

var sink: u64 = 0;

fn main() {
    for i in 64 {
        var window: u8[8192];
        window[0] = i as u8;
        window[8191] = (i * 3) as u8;
        sink += (window[0] as u64) + 1;
    }
    // 1 + 2 + ... + 64 = 2080: keeps the computed result observable so the
    // optimizer cannot drop the window (printing would add a growable
    // formatting buffer and make the program unbounded).
    assert(sink == 2080);
}
