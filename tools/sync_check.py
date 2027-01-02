#!/usr/bin/env python3
"""sync_check — post-upstream-merge verification for the Goosy fork.

Runs the Goosy-specific language checks without modifying generated outputs:
Goosy positive/rejection fixtures, roundtrip/format, package capability fixture,
claims/capaudit smoke checks, capability property tests, and sample checks.
Use it after merging an upstream Goose update and rebuilding the compiler.

Usage:
  python3 tools/sync_check.py [--exe build/goosy] [--build] [--clean-build]
                              [--with-blood] [--skip-samples]
"""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent


def run(cmd, timeout=180, cwd=ROOT):
    return subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, timeout=timeout)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--exe", default="build/goosy")
    ap.add_argument("--build", action="store_true", help="configure/build before checking")
    ap.add_argument("--clean-build", action="store_true", help="with --build, clean-first rebuild")
    ap.add_argument("--with-blood", action="store_true", help="also run Blood parity/example suites")
    ap.add_argument("--skip-samples", action="store_true")
    args = ap.parse_args()

    failures: list[str] = []

    def fail(msg: str, detail: str = ""):
        failures.append(msg)
        print(f"FAIL {msg}")
        if detail:
            print(detail.rstrip())

    if args.clean_build:
        args.build = True
    if args.build:
        print("== configure/build ==")
        p = run(["cmake", "-B", "build", "-G", "Ninja", "-DCMAKE_BUILD_TYPE=Release"], timeout=300)
        if p.returncode != 0:
            fail("cmake configure", p.stdout + p.stderr)
            return 1
        cmd = ["cmake", "--build", "build"]
        if args.clean_build:
            cmd += ["--clean-first"]
        p = run(cmd, timeout=600)
        if p.returncode != 0:
            fail("cmake build", p.stdout + p.stderr)
            return 1
        print("ok build")

    exe = str((ROOT / args.exe).resolve()) if not os.path.isabs(args.exe) else args.exe
    if not Path(exe).exists():
        print(f"compiler not found: {exe}", file=sys.stderr)
        return 2

    # Optional git baseline diagnostics.
    p = run(["git", "merge-base", "--is-ancestor", "upstream/master", "HEAD"])
    if p.returncode == 0:
        up = run(["git", "rev-parse", "--short", "upstream/master"]).stdout.strip()
        print(f"upstream/master {up} is in HEAD history")
    else:
        print("note: upstream/master is not an ancestor of HEAD (fetch/merge may be pending)")

    # Positive fixtures.
    print("== Goosy positive fixtures ==")
    for f in sorted((ROOT / "test" / "typing").glob("goosy_*.goose")):
        p = run([exe, "run", str(f)], timeout=120)
        stderr = p.stderr
        if p.returncode != 0:
            if "JIT mode does not support threads yet" in stderr:
                # Thread fixture is checked by native builds; accept JIT skip.
                print(f"skip JIT {f.name}")
                continue
            fail(f"positive fixture {f.name}", p.stdout + stderr)
            continue
        exp = ROOT / "test" / "expected" / (f.stem + ".out")
        if exp.exists():
            want = exp.read_text(encoding="utf-8").rstrip("\n")
            got = p.stdout.rstrip("\n")
            if got != want:
                fail(f"positive output {f.name}", f"--- got:\n{got}\n--- want:\n{want}")
                continue
        if stderr.strip() and f.name != "goosy_refinement_diagnostics.goose" \
                and f.name != "goosy_thread_capability.goose":
            fail(f"unexpected stderr {f.name}", stderr)
            continue
        print(f"ok {f.name}")

    # Rejection fixtures.
    print("== Goosy rejection fixtures ==")
    for folder in ("errors", "errors_tc"):
        for f in sorted((ROOT / "test" / folder).glob("goosy_*.goose")):
            p = run([exe, "--check", str(f)], timeout=120)
            out = p.stdout + p.stderr
            if p.returncode == 0:
                fail(f"rejection {folder}/{f.name}", "expected failure, got success")
                continue
            markers = re.findall(r"^// error: (.+)$", f.read_text(encoding="utf-8"), re.MULTILINE)
            missing = [m for m in markers if m not in out]
            if missing:
                fail(f"rejection marker {folder}/{f.name}", "\n".join(missing) + "\n" + out)
                continue
    print("ok rejection fixtures")

    # Package capability fixture.
    print("== package capability fixture ==")
    p = run([exe, "run", str(ROOT / "test" / "packages" / "pkg_capmod.goose")], timeout=120)
    if p.returncode != 0 or p.stdout.strip() != "10":
        fail("test/packages/pkg_capmod.goose", p.stdout + p.stderr)
    else:
        print("ok pkg_capmod")

    # Roundtrip and format on Goosy fixtures.
    print("== roundtrip / format ==")
    goose_files = [str(f) for f in sorted((ROOT / "test" / "typing").glob("goosy_*.goose"))]
    all_goose_files = goose_files + [
        str(f) for f in sorted((ROOT / "test" / "errors").glob("goosy_*.goose"))
    ] + [
        str(f) for f in sorted((ROOT / "test" / "errors_tc").glob("goosy_*.goose"))
    ]
    for f in goose_files:
        p = run([exe, "--roundtrip", "--check", f], timeout=120)
        if p.returncode != 0:
            fail(f"roundtrip {Path(f).name}", p.stdout + p.stderr)
            break
    p = run([exe, "format", "--verify"] + all_goose_files, timeout=180)
    if p.returncode != 0:
        fail("format --verify", p.stdout + p.stderr)
    else:
        print("ok roundtrip / format")

    # Opt-in memory report and watermark checks.
    print("== memory reporting ==")
    for name in ("52_goosy_capabilities_uses.goose", "67_goosy_showcase.goose",
                 "65_goosy_thread_capability.goose"):
        src = ROOT / "samples" / name
        p = run([exe, "check", "--memory-report", str(src)], timeout=120)
        text = p.stdout + p.stderr
        if p.returncode != 0 or "Memory Analysis" not in text or \
                "Note: \"unknown/unbounded\" means no finite static bound is proved" not in text:
            fail(f"memory-report {name}", text)
            break
        p = run([exe, "check", "--memory-json", str(src)], timeout=120)
        try:
            report = json.loads(p.stdout) if p.returncode == 0 else None
        except ValueError:
            report = None
        if not report or report.get("version") != 1 or "main" not in report or \
                "workers" not in report or "total" not in report:
            fail(f"memory-json {name}", p.stdout + p.stderr)
            break
    else:
        with tempfile.TemporaryDirectory(prefix="goosy_mem_") as td:
            source = Path(td) / "bounds.goose"
            source.write_text(
                "fn consume(x: u8[:]) -> i64 { return x.len; }\n"
                "fn main() {\n"
                "    var fixed: u8[8192] = default<u8[8192]>();\n"
                "    var dyn: u8[>..] = [1];\n"
                "    fixed[0] = (consume(fixed[..]) + dyn.len) as u8;\n"
                "}\n")
            p = run([exe, "check", "--memory-json", str(source)], timeout=120)
            try:
                report = json.loads(p.stdout) if p.returncode == 0 else None
            except ValueError:
                report = None
            stacks = report and report.get("main", {}).get("stacks", [])
            if not stacks or stacks[0].get("classification") != "bounded" or \
                    stacks[0].get("boundBytes") != 8192 or \
                    len(stacks) < 2 or stacks[1].get("classification") != "unknown" or \
                    not stacks[1].get("reason"):
                fail("memory classification", p.stdout + p.stderr)
            else:
                p = run([exe, "run", "-DGS_STACK_WATERMARK=1", str(source)], timeout=120)
                if p.returncode != 0 or "M_peak" not in p.stderr:
                    fail("stack watermark run", p.stdout + p.stderr)
                else:
                    print("ok memory report / watermark")
    # Claims / capaudit smoke checks.
    print("== claims / capaudit ==")
    sample46 = ROOT / "samples" / "46_goosy_capability_patterns.goose"
    with tempfile.TemporaryDirectory(prefix="goosy_sync_") as td:
        report = Path(td) / "claims.json"
        p = run([exe, "check", "--claims-json", str(sample46)], timeout=120)
        if p.returncode != 0:
            fail("claims-json sample 46", p.stdout + p.stderr)
        else:
            report.write_text(p.stdout, encoding="utf-8")
            for sub in (["snapshot", str(report)],
                        ["graph", str(report)],
                        ["unused", str(report)],
                        ["explain", str(report), "wider"],
                        ["interface-hash", str(report)]):
                q = run([sys.executable, str(HERE / "capaudit.py")] + sub, timeout=120)
                if q.returncode != 0:
                    fail(f"capaudit {' '.join(sub[:1])}", q.stdout + q.stderr)
                    break
            else:
                print("ok claims / capaudit")

    # P0.2 HIR Adapter + Semantic Facts transition checks.
    print("== HIR adapter / semantic facts ==")
    p = run([sys.executable, str(HERE / "hir_check.py"), "--exe", exe], timeout=180)
    if p.returncode != 0:
        fail("HIR adapter", p.stdout + p.stderr)
    else:
        print("ok HIR adapter")

    # Capability property tests.
    print("== capability properties ==")
    p = run([sys.executable, str(HERE / "cap_props.py"), "--exe", exe], timeout=180)
    if p.returncode != 0:
        fail("cap_props", p.stdout + p.stderr)
    else:
        print("ok cap_props")

    if not args.skip_samples:
        print("== samples ==")
        p = run([sys.executable, str(ROOT / "samples" / "run_samples.py"),
                 "--exe", exe, "--nocgen", "-j", "8"], timeout=300)
        if p.returncode != 0:
            fail("samples nocgen", p.stdout + p.stderr)
        else:
            print("ok samples")

    if args.with_blood:
        print("== Blood suites ==")
        for script in ("test/blood-parity/run.sh", "test/blood-examples/run.sh"):
            p = run(["bash", str(ROOT / script), exe], timeout=300)
            if p.returncode != 0:
                fail(script, p.stdout + p.stderr)
            else:
                print(f"ok {script}")

    print("---")
    if failures:
        print(f"sync_check: {len(failures)} failure(s):")
        for f in failures:
            print("  -", f)
        return 1
    print("sync_check: all checks passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
