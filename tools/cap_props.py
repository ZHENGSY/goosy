#!/usr/bin/env python3
"""cap_props — small property/composition test runner for the capability core.

Uses the existing compiler and Goosy syntax only; it generates temporary
programs and checks composition properties:

  * Monotonicity / availability: adding provided capabilities never breaks a
    passing capability check, while removing a required one rejects.
  * Scope isolation / Lexical Provision Boundary: local provide redirects
    direct and nested code, not an independently checked top-level helper.
  * Bundle normalization: nested/reordered bundle spellings normalize to the
    same requirement set.
  * Generic forwarding: uses { F } propagates through two generic layers for
    pure and effectful handles.
  * Erasure equivalence: equivalent direct implementation calls and static
    provide calls produce the same observable output.

Usage:
  python3 tools/cap_props.py [--exe build/goosy]
"""

from __future__ import annotations

import argparse
import subprocess
import sys
import tempfile
from pathlib import Path


CASES = [
    (
        "monotonicity_more_capabilities_pass",
        True,
        """
cap A;
cap B;
fn A::touch() -> u64 uses { A } { return 1; }
fn B::touch() -> u64 uses { B } { return 2; }
fn ImplA::touch() -> u64 { return 1; }
fn ImplB::touch() -> u64 { return 2; }
fn need_a() -> u64 uses { A } { return A::touch(); }
fn main() {
    provide { A = ImplA, B = ImplB } {
        print(need_a());
    }
}
""",
        "1",
    ),
    (
        "monotonicity_missing_required_rejects",
        False,
        """
cap A;
cap B;
fn A::touch() -> u64 uses { A } { return 1; }
fn B::touch() -> u64 uses { B } { return 2; }
fn ImplB::touch() -> u64 { return 2; }
fn need_a() -> u64 uses { A } { return A::touch(); }
fn main() {
    provide { B = ImplB } {
        print(need_a());
    }
}
""",
        "",
    ),
    (
        "lexical_provision_boundary",
        True,
        """
cap Clock;
fn Clock::now() -> u64 uses { Clock } { return 100; }
fn MockClock::now() -> u64 { return 7; }
fn helper() -> u64 uses { Clock } { return Clock::now(); }
fn main() uses { Clock } {
    var x: u64 = 0;
    provide { Clock = MockClock } {
        x = Clock::now();
        fn nested() -> u64 uses { Clock } { return Clock::now(); }
        x = x + nested();
    }
    print(helper(), " ", x, " ", Clock::now());
}
""",
        "100 14 100",
    ),
    (
        "bundle_normalization_equivalence",
        True,
        """
cap A;
cap B;
cap C;
cap BC = { B, C };
cap N1 = { A, B, C };
cap N2 = { C, A, BC };
cap N3 = { A, BC };
fn A::op() -> u64 uses { A } { return 1; }
fn B::op() -> u64 uses { B } { return 2; }
fn C::op() -> u64 uses { C } { return 3; }
fn f1() -> u64 uses { N1 } { return A::op() + B::op() + C::op(); }
fn f2() -> u64 uses { N2 } { return A::op() + B::op() + C::op(); }
fn f3() -> u64 uses { N3 } { return A::op() + B::op() + C::op(); }
fn main() uses { N1 } { print(f1(), " ", f2(), " ", f3()); }
""",
        "6 6 6",
    ),
    (
        "generic_forwarding_effectful_and_pure",
        True,
        """
cap Clock;
fn Clock::now() -> u64 uses { Clock } { return 100; }
fn MockClock::now() -> u64 { return 7; }
fn apply<F>() -> u64 uses { F } { return F(); }
fn forward<F>() -> u64 uses { F } { return apply(F); }
fn pure() -> u64 { return forward(MockClock::now); }
fn main() uses { Clock } { print(forward(Clock::now), " ", pure()); }
""",
        "100 7",
    ),
    (
        "generic_forwarding_effectful_needs_clock",
        False,
        """
cap Clock;
fn Clock::now() -> u64 uses { Clock } { return 100; }
fn apply<F>() -> u64 uses { F } { return F(); }
fn forward<F>() -> u64 uses { F } { return apply(F); }
fn main() { print(forward(Clock::now)); }
""",
        "",
    ),
    (
        "erasure_equivalence_direct_vs_provide",
        True,
        """
cap Clock;
fn Clock::now() -> u64 uses { Clock } { return 100; }
fn MockClock::now() -> u64 { return 7; }
fn main() {
    var a: u64 = 0;
    provide { Clock = MockClock } {
        a = Clock::now();
    }
    print(a, " ", MockClock::now());
}
""",
        "7 7",
    ),
    (
        "coroutine_body_requires_caller_capability",
        False,
        """
cap Clock;
fn Clock::now() -> u64 uses { Clock } { return 10; }
coro fn tick() yield u64 uses { Clock } { yield Clock::now(); }
fn main() { var c = tick {}; let v = resume(c); print(v); }
""",
        "",
    ),
    (
        "thread_spawn_requires_caller_capability",
        False,
        """
cap Clock;
fn Clock::now() -> u64 uses { Clock } { return 10; }
thread_fn worker() uses { Clock } { print(Clock::now()); }
fn main() { let t = thread_spawn(worker); thread_wait(t); }
""",
        "",
    ),
    (
        "namespaced_capability_roundtrip",
        True,
        """
namespace app;
cap Clock;
fn app::Clock::now() -> u64 uses { app::Clock } { return 10; }
fn ::main() uses { app::Clock } { print(app::Clock::now()); }
""",
        "10",
    ),
]


def run_case(exe: str, name: str, expect_ok: bool, source: str, expect_out: str) -> bool:
    with tempfile.TemporaryDirectory(prefix="cap_props_") as td:
        f = Path(td) / f"{name}.goose"
        f.write_text(source, encoding="utf-8")
        if expect_ok:
            proc = subprocess.run([exe, "run", str(f)], capture_output=True, text=True, timeout=60)
            out = proc.stdout.strip()
            ok = proc.returncode == 0 and out == expect_out.strip()
            print(("PASS " if ok else "FAIL ") + name)
            if not ok:
                print("  stdout:", repr(proc.stdout))
                print("  stderr:", proc.stderr.strip())
            return ok
        proc = subprocess.run([exe, "check", str(f)], capture_output=True, text=True, timeout=60)
        ok = proc.returncode != 0
        print(("PASS " if ok else "FAIL ") + name)
        if not ok:
            print("  expected rejection, got success")
        return ok


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--exe", default="build/goosy")
    args = ap.parse_args()
    if not Path(args.exe).exists():
        print(f"compiler not found: {args.exe}", file=sys.stderr)
        return 2
    passed = 0
    for name, expect_ok, source, expected in CASES:
        if run_case(args.exe, name, expect_ok, source, expected):
            passed += 1
    print(f"---\ncapability properties: {passed}/{len(CASES)} passed")
    return 0 if passed == len(CASES) else 1


if __name__ == "__main__":
    raise SystemExit(main())
