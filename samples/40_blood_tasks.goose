// Adapted from Blood 0.0.27 examples concurrency.blood and par_bytes_tests.blood.
// Both use `needs { std.tasks.Tasks }` and provide `Deterministic` or `PoolTasks`
// layers. Goosy models the layer choice with a `Tasks` capability: the nested
// scenario picks its implementation through lexical `provide`, while the `par
// for` version of popcount still runs on Goosy's own parallel loop.
import std;

cap Tasks;

fn Tasks::mode() -> u8[:] uses { Tasks } { return "default"; }
fn Tasks::all_add(x: u64, y: u64) -> u64 uses { Tasks } { return (x * 2) + (y + 3); }
fn Tasks::first_success(fail_first: bool, first: u64, second: u64) -> u64 uses { Tasks } {
    if fail_first { return second; }
    return first;
}
fn Tasks::first_error(code1: u64, code2: u64) -> u64 uses { Tasks } { return code1; }
fn Tasks::total_set_bits(bytes: u8[:]) -> u64 uses { Tasks } {
    var sum: u64 = 0;
    for b in bytes {
        let v = b as u64;
        for bit in 8 { if (v >> bit) % 2 == 1 { sum += 1; } }
    }
    return sum;
}
fn Tasks::widen(bytes: u8[:], out: u8[>..]&) uses { Tasks } {
    out.append(bytes);
}

fn DeterministicTasks::mode() -> u8[:] { return "deterministic"; }
fn DeterministicTasks::all_add(x: u64, y: u64) -> u64 { return (x * 2) + (y + 3); }
fn DeterministicTasks::first_success(fail_first: bool, first: u64, second: u64) -> u64 {
    if fail_first { return second; }
    return first;
}
fn DeterministicTasks::first_error(code1: u64, code2: u64) -> u64 { return code1; }
fn DeterministicTasks::total_set_bits(bytes: u8[:]) -> u64 {
    var sum: u64 = 0;
    for b in bytes {
        let v = b as u64;
        for bit in 8 { if (v >> bit) % 2 == 1 { sum += 1; } }
    }
    return sum;
}
fn DeterministicTasks::widen(bytes: u8[:], out: u8[>..]&) { out.append(bytes); }

fn PoolTasks::mode() -> u8[:] { return "pool"; }
fn PoolTasks::all_add(x: u64, y: u64) -> u64 { return (x * 2) + (y + 3); }
fn PoolTasks::first_success(fail_first: bool, first: u64, second: u64) -> u64 {
    if fail_first { return second; }
    return first;
}
fn PoolTasks::first_error(code1: u64, code2: u64) -> u64 { return code1; }
fn PoolTasks::total_set_bits(bytes: u8[:]) -> u64 {
    var counts: u64[>..] = [];
    counts.resize(bytes.len, 0);
    par for i in bytes.len {
        let v = bytes[i] as u64;
        var c: u64 = 0;
        for bit in 8 { if (v >> bit) % 2 == 1 { c += 1; } }
        counts[i] = c;
    }
    var sum: u64 = 0;
    for c in counts { sum += c; }
    return sum;
}
fn PoolTasks::widen(bytes: u8[:], out: u8[>..]&) { out.append(bytes); }

fn run_deterministic() provide { Tasks = DeterministicTasks } {
    fn scenario() uses { Tasks } {
        let sum = Tasks::all_add(10, 4);
        let winner = Tasks::first_success(true, 0, 41);
        let code = Tasks::first_error(7, 9);
        let bytes: u8[3] = [65, 66, 255];
        let bits = Tasks::total_set_bits(bytes);
        var order: u8[>..] = [];
        Tasks::widen(bytes, order);
        print("deterministic: ", Tasks::mode(), " ", sum, " ", winner, " ", code,
              " bits=", bits, " order=", order[0], " ", order[1], " ", order[2]);
    }
    scenario();
}

fn run_pool() provide { Tasks = PoolTasks } {
    fn scenario() uses { Tasks } {
        let sum = Tasks::all_add(10, 4);
        let winner = Tasks::first_success(true, 0, 41);
        let code = Tasks::first_error(7, 9);
        let bytes: u8[3] = [65, 66, 255];
        let bits = Tasks::total_set_bits(bytes);
        var order: u8[>..] = [];
        Tasks::widen(bytes, order);
        print("pool: ", Tasks::mode(), " ", sum, " ", winner, " ", code,
              " bits=", bits, " order=", order[0], " ", order[1], " ", order[2]);
    }
    scenario();
}

fn main() {
    run_deterministic();
    run_pool();
}
