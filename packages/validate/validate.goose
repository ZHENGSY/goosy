// validate — explicit runtime validation helpers at Goosy refinement trust
// boundaries. Refinement aliases are compile-time metadata only: a runtime
// value assigned or returned as a refined alias is accepted without a trap.
// These helpers check untrusted input first with ordinary code, and only then
// return the refined alias from the trusted side using the trailing bool.
namespace validate;
import std;

// Domain refinement aliases. Their runtime layout is the base scalar's.
type Port = u32 where self > 0 && self < 65536;
type Percent = u8 where self <= 100;
type Positive = i64 where self > 0;

// ---- Port: 1..65535 -----------------------------------------------------

fn is_port(value: u32) -> bool {
    return value > 0 && value < 65536;
}

// Validate an untrusted numeric port, then cross into the refined alias only
// when it passed. On failure the value is default<Port>() and ok is false.
fn accept_port(value: u32) -> Port, bool {
    if !is_port(value) { return default<Port>(), false; }
    return value, true;
}

// Parse a whole decimal port string, then validate and accept it.
fn parse_port(text: const u8[:]) -> Port, bool {
    let raw, parsed = parse_uint(text);
    if !parsed || raw == 0 || raw > 65535 { return default<Port>(), false; }
    return accept_port(raw as u32);
}

// ---- Percent: 0..100 ----------------------------------------------------

fn is_percent(value: u8) -> bool {
    return value <= 100;
}

fn accept_percent(value: u8) -> Percent, bool {
    if !is_percent(value) { return default<Percent>(), false; }
    return value, true;
}

fn parse_percent(text: const u8[:]) -> Percent, bool {
    let raw, parsed = parse_uint(text);
    if !parsed || raw > 100 { return default<Percent>(), false; }
    return accept_percent(raw as u8);
}

// ---- Positive: signed integer > 0 --------------------------------------

fn is_positive(value: i64) -> bool {
    return value > 0;
}

fn accept_positive(value: i64) -> Positive, bool {
    if !is_positive(value) { return default<Positive>(), false; }
    return value, true;
}

fn parse_positive(text: const u8[:]) -> Positive, bool {
    let raw, parsed = parse_int(text);
    if !parsed || !is_positive(raw) { return default<Positive>(), false; }
    return accept_positive(raw);
}
