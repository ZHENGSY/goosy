// capkit — an ordinary Goose package for library-level capability/provenance
// support. Nothing here is a language feature: it records runtime calls made
// by capability implementations and provides a small deterministic test clock.
namespace capkit;

var EVENT_LOG: u8[..2048] = [];
var EVENT_COUNT: u64 = 0;
var TEST_CLOCK: u64 = 0;

fn reset() {
    EVENT_LOG.clear();
    EVENT_COUNT = 0;
    TEST_CLOCK = 0;
}

fn reset_audit() {
    EVENT_LOG.clear();
    EVENT_COUNT = 0;
}

// Record one capability implementation call as `cap::op impl` on its own line.
fn record(cap: const u8[:], op: const u8[:], impl: const u8[:]) {
    EVENT_LOG.append(cap);
    EVENT_LOG.append("::");
    EVENT_LOG.append(op);
    EVENT_LOG.append(" ");
    EVENT_LOG.append(impl);
    EVENT_LOG.append("\n");
    EVENT_COUNT += 1;
}

fn count() -> u64 { return EVENT_COUNT; }

fn report(out: u8[>..]&) {
    out.append(EVENT_LOG[..]);
}

fn set_test_clock(v: u64) { TEST_CLOCK = v; }
fn advance_test_clock(delta: u64) { TEST_CLOCK += delta; }
fn test_clock_now() -> u64 { return TEST_CLOCK; }
