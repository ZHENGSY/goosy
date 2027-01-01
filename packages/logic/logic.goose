// logic — a small fixed-capacity binary-relation engine (mini Datalog-style
// package). It is a library-level DSL engine over Goose's value/data-stack
// model, not a language feature: facts live in fixed arrays, closure adds
// derived facts in place, and queries are ordinary Goose functions.
namespace logic;
import std;

struct Pair {
    a: u32,
    b: u32,
}

var FACTS: Pair[128];
var FACT_COUNT: u32 = 0;

fn clear() {
    FACT_COUNT = 0;
}

fn count() -> u32 { return FACT_COUNT; }
fn capacity() -> u32 { return 128; }

fn has(a: u32, b: u32) -> bool {
    for i in 0..FACT_COUNT {
        if FACTS[i].a == a && FACTS[i].b == b { return true; }
    }
    return false;
}

fn add(a: u32, b: u32) -> bool {
    if has(a, b) || FACT_COUNT >= 128 { return false; }
    FACTS[FACT_COUNT] = Pair { a: a, b: b };
    FACT_COUNT += 1;
    return true;
}

// Fixed-point transitive closure of FACTS. Returns the number of derived pairs.
fn transitive_closure() -> u32 {
    var added: u32 = 0;
    var changed = true;
    while changed {
        changed = false;
        let n = FACT_COUNT;
        for i in 0..n {
            for j in 0..n {
                let a = FACTS[i].a;
                let b = FACTS[i].b;
                let c = FACTS[j].a;
                let d = FACTS[j].b;
                if b == c && !has(a, d) && add(a, d) {
                    added += 1;
                    changed = true;
                }
            }
        }
        if FACT_COUNT >= 128 { break; }
    }
    return added;
}

// Append the out-neighbours of start (in fact order) to out.
fn neighbours(start: u32, out: u32[>..]&) -> u32 {
    var n: u32 = 0;
    for i in 0..FACT_COUNT {
        if FACTS[i].a == start {
            out.push(FACTS[i].b);
            n += 1;
        }
    }
    return n;
}
