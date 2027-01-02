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
import hashlib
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

    # Default-output baseline: the opt-in memory-report flags and watermark
    # macros must leave generated C/headers byte-identical when unused
    # (test/expected/memory_baseline.json, documented in
    # docs/goosy-memory-report-schema.md §6).
    baseline = ROOT / "test" / "expected" / "memory_baseline.json"
    if baseline.exists():
        print("== default output baseline ==")
        bl = json.loads(baseline.read_text(encoding="utf-8"))
        bl_ok = True
        with tempfile.TemporaryDirectory(prefix="goosy_baseline_") as td:
            for it in bl.get("fixtures", []):
                cfile = Path(td) / "out.c"
                hfile = Path(td) / "out.h"
                cmd = [exe, "-o", str(cfile)]
                if it["kind"] == "header":
                    cmd += ["--header", str(hfile)]
                cmd.append(it["source"])
                p = run(cmd, timeout=180)
                if p.returncode != 0:
                    fail(f"baseline cgen {it['source']}", p.stdout + p.stderr)
                    bl_ok = False
                    break
                if hashlib.sha256(cfile.read_bytes()).hexdigest() != it["sha256"]:
                    fail(f"baseline C changed {it['source']}",
                         "default generated C differs from test/expected/memory_baseline.json")
                    bl_ok = False
                    break
                if it["kind"] == "header" and \
                        hashlib.sha256(hfile.read_bytes()).hexdigest() != it["headerSha256"]:
                    fail(f"baseline header changed {it['source']}",
                         "default generated header differs from test/expected/memory_baseline.json")
                    bl_ok = False
                    break
        if bl_ok:
            print(f"ok baseline ({len(bl.get('fixtures', []))} fixtures)")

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
    note_head = "bounded = statically proven finite bound"
    mem_ok = True
    for name in ("52_goosy_capabilities_uses.goose", "67_goosy_showcase.goose",
                 "65_goosy_thread_capability.goose"):
        src = ROOT / "samples" / name
        p = run([exe, "check", "--memory-report", str(src)], timeout=120)
        text = p.stdout + p.stderr
        if p.returncode != 0 or "Memory Analysis" not in text or note_head not in text or \
                "unknown/unbounded" in text:
            fail(f"memory-report {name}", text)
            mem_ok = False
            break
        p = run([exe, "check", "--memory-json", str(src)], timeout=120)
        try:
            report = json.loads(p.stdout) if p.returncode == 0 else None
        except ValueError:
            report = None
        if not report or report.get("version") != 2 or report.get("byteUnit") != "bytes" or \
                "main" not in report or "workers" not in report or "total" not in report or \
                note_head not in report.get("note", ""):
            fail(f"memory-json {name}", p.stdout + p.stderr)
            mem_ok = False
            break

    # Strict three-state classification fixture (bounded, unknown, unbounded).
    states = ROOT / "test" / "runtime" / "memory_states.goose"
    p = run([exe, "check", "--memory-json", str(states)], timeout=120)
    try:
        report = json.loads(p.stdout) if p.returncode == 0 else None
    except ValueError:
        report = None
    stacks = report and report.get("main", {}).get("stacks", [])
    if (not report or report.get("version") != 2
            or [s.get("classification") for s in stacks[:4]]
            != ["bounded", "unknown", "unknown", "unbounded"]
            or report["main"].get("boundBytes") is not None
            or report["total"].get("classification") != "unbounded"
            or len(report["total"].get("reasons", [])) < 3):
        fail("memory classification three states", p.stdout + p.stderr)
        mem_ok = False
    else:
        p = run([exe, "run", "-DGS_STACK_WATERMARK_JSON=1", str(states)], timeout=120)
        recs = []
        bad = p.returncode != 0
        for line in p.stderr.splitlines():
            if line.startswith("goose stack watermark json: "):
                try:
                    recs.append(json.loads(line[len("goose stack watermark json: "):]))
                except ValueError:
                    bad = True
        if bad or not any(r.get("thread") == "main" for r in recs):
            fail("memory watermark json states", p.stdout + p.stderr)
            mem_ok = False

    # Static/runtime cross-validation: observed per-region high-water and
    # program peak must never exceed a statically proven bound, and a failure
    # to parse either report fails the check.
    def wm_records(text):
        out = []
        for line in text.splitlines():
            if line.startswith("goose stack watermark json: "):
                try:
                    out.append(json.loads(line[len("goose stack watermark json: "):]))
                except ValueError:
                    return None
        return out

    def cross_validate(stem, worker):
        f = ROOT / "test" / "runtime" / f"{stem}.goose"
        p = run([exe, "check", "--memory-json", str(f)], timeout=120)
        try:
            rep = json.loads(p.stdout) if p.returncode == 0 else None
        except ValueError:
            rep = None
        if not rep or rep.get("version") != 2:
            return f"memory-json failed for {stem}", p.stdout + p.stderr
        if not worker:
            p = run([exe, "run", "-DGS_STACK_WATERMARK_JSON=1", str(f)], timeout=120)
            recs = wm_records(p.stderr) if p.returncode == 0 else None
            detail = p.stdout + p.stderr
        else:
            with tempfile.TemporaryDirectory(prefix="goosy_memx_") as td:
                out_exe = Path(td) / ("memx" + (".exe" if os.name == "nt" else ""))
                p = run([exe, "build", "-DGS_STACK_WATERMARK_JSON=1", "-o", str(out_exe),
                         str(f)], timeout=180)
                if p.returncode != 0:
                    return f"watermark worker build {stem}", p.stdout + p.stderr
                p = run([str(out_exe)], timeout=120)
                recs = wm_records(p.stderr) if p.returncode == 0 else None
                detail = p.stdout + p.stderr
        if recs is None or not recs:
            return f"watermark json {stem}", detail
        main = rep.get("main", {})
        total = rep.get("total", {})
        if not worker:
            if main.get("classification") != "bounded" or total.get("classification") != "bounded":
                return f"not statically bounded {stem}", json.dumps(rep)
            rec = next((r for r in recs if r.get("thread") == "main"), None)
            if rec is None or len(rec.get("regions", [])) != main.get("regions"):
                return f"main region count {stem}", detail + json.dumps(rec)
            for st in main.get("stacks", []):
                if st.get("classification") != "bounded":
                    return f"unbounded main stack {stem}", json.dumps(st)
                obs = next((rg for rg in rec["regions"] if rg.get("index") == st.get("index")),
                           None)
                if obs is None or \
                        obs.get("regionHighWatermarkBytes", 1 << 62) > st["boundBytes"]:
                    return f"high-water exceeds bound {stem} stack {st.get('index')}", \
                        detail + json.dumps(obs)
            for r in recs:
                if r.get("programPeakLiveMemoryBytes", 1 << 62) > total["boundBytes"]:
                    return f"peak exceeds total bound {stem}", detail + json.dumps(r)
        else:
            ws = rep.get("workers", [])
            wrecs = [r for r in recs if r.get("thread") != "main"]
            if len(ws) != 1 or len(wrecs) != 1 or ws[0].get("classification") != "bounded":
                return f"worker static bound {stem}", json.dumps(rep)
            for st in ws[0].get("stacks", []):
                if st.get("classification") != "bounded":
                    return f"unbounded worker stack {stem}", json.dumps(st)
                obs = next((rg for rg in wrecs[0].get("regions", [])
                            if rg.get("index") == st.get("index")), None)
                if obs is None or \
                        obs.get("regionHighWatermarkBytes", 1 << 62) > st["boundBytes"]:
                    return f"worker high-water exceeds bound {stem}", detail + json.dumps(obs)
            if total.get("boundBytes") is not None:
                for r in recs:
                    if r.get("programPeakLiveMemoryBytes", 1 << 62) > total["boundBytes"]:
                        return f"peak exceeds total bound {stem}", detail + json.dumps(r)
        return None

    if mem_ok:
        for stem, worker in (("memory_reuse_sequential", False),
                             ("memory_nested_calls", False),
                             ("memory_branch_capacity", False),
                             ("memory_bounded_loop", False),
                             ("memory_worker_bounds", True)):
            bad = cross_validate(stem, worker)
            if bad:
                fail(bad[0], bad[1])
                mem_ok = False
                break
    if mem_ok:
        # Multi-worker summaries (regression for winfo reallocation UAF), dedicated
        # entry registry indices, explicit concurrency contract flag and its validation.
        mw = ROOT / "test" / "runtime" / "memory_multi_workers.goose"
        p = run([exe, "check", "--memory-json", str(mw)], timeout=120)
        try:
            mrep = json.loads(p.stdout) if p.returncode == 0 else None
        except ValueError:
            mrep = None
        ws = mrep.get("workers", []) if mrep else []
        if (not mrep or p.stderr or [w.get("name") for w in ws] != ["alpha", "beta", "gamma"]
                or [w.get("boundBytes") for w in ws] != [8192, 16384, 32768]
                or mrep.get("concurrency", {}).get("bounded") is not False
                or mrep.get("total", {}).get("classification") == "bounded"):
            fail("memory multi-worker static bounds", p.stdout + p.stderr)
            mem_ok = False
        p8 = run([exe, "check", "--memory-json", "--max-concurrent-workers", "8", str(mw)], timeout=120)
        try:
            r8 = json.loads(p8.stdout) if p8.returncode == 0 else None
        except ValueError:
            r8 = None
        if not r8 or r8.get("concurrency") != {
                "maxConcurrentWorkers": 8, "bounded": True,
                "source": "--max-concurrent-workers", "reason": None}:
            fail("memory --max-concurrent-workers 8", p8.stdout + p8.stderr)
            mem_ok = False
        for badval in ("0", "-1", "abc", "9223372036854775808"):
            pb = run([exe, "check", "--memory-json", "--max-concurrent-workers", badval, str(mw)], timeout=120)
            if pb.returncode != 1 or "--max-concurrent-workers" not in pb.stderr:
                fail(f"memory bad --max-concurrent-workers {badval}", pb.stdout + pb.stderr)
                mem_ok = False
                break
        if mem_ok:
            with tempfile.TemporaryDirectory(prefix="goosy_memmw_") as td:
                out_exe = Path(td) / ("mw" + (".exe" if os.name == "nt" else ""))
                pb = run([exe, "build", "-DGS_STACK_WATERMARK_JSON=1", "-o", str(out_exe), str(mw)], timeout=180)
                pr = run([str(out_exe)], timeout=120) if pb.returncode == 0 else pb
                recs = wm_records(pr.stderr) if pr.returncode == 0 else None
                wrecs = [r for r in (recs or []) if r.get("thread") != "main"] if recs else []
                mrecs = [r for r in (recs or []) if r.get("thread") == "main"] if recs else []
                ok_mw = (recs is not None and len(wrecs) == 3 and len(mrecs) == 1
                         and sorted(r["regions"][0]["regionHighWatermarkBytes"] for r in wrecs)
                         == [8192, 16384, 32768]
                         and all(r["regions"][0]["kind"] == "indexed" and r.get("recordType") == "exit"
                                 for r in wrecs))
                if not ok_mw:
                    fail("memory multi-worker watermark records", pr.stdout + pr.stderr)
                    mem_ok = False

        dg = ROOT / "test" / "runtime" / "memory_dedicated_globals.goose"
        pdg = run([exe, "check", "--memory-json", str(dg)], timeout=120)
        try:
            drep = json.loads(pdg.stdout) if pdg.returncode == 0 else None
        except ValueError:
            drep = None
        dmain = (drep or {}).get("main", {})
        ded_entries = dmain.get("dedicatedEntries", [])
        if not drep or [e.get("index") for e in ded_entries] != list(range(
                dmain.get("dataStacks", 0), dmain.get("dataStacks", 0) + len(ded_entries))):
            fail("memory dedicatedEntries indices", pdg.stdout + pdg.stderr)
            mem_ok = False
        else:
            bid = drep.get("buildId")
            if not (isinstance(bid, str) and len(bid) == 16
                    and all(ch in "0123456789abcdef" for ch in bid)):
                fail("memory buildId format", pdg.stdout)
                mem_ok = False
            elif [e.get("kind") for e in ded_entries] != ["global_dedicated",
                                                           "global_dedicated",
                                                           "pool_freelist"] \
                    or [e.get("owner") for e in ded_entries] != ["grow", "pool", "pool"] \
                    or any(not e.get("contributors") for e in ded_entries):
                fail("memory region identity", json.dumps(ded_entries))
                mem_ok = False
            elif mem_ok:
                pr = run([exe, "run", "-DGS_STACK_WATERMARK_JSON=1", str(dg)], timeout=120)
                recs = wm_records(pr.stderr) if pr.returncode == 0 else None
                main_rec = next((r for r in (recs or []) if r.get("thread") == "main"), None)
                ded_runtime = [(r.get("regionKind"), r.get("owner"))
                               for r in (main_rec or {}).get("regions", [])
                               if r.get("kind") == "dedicated"]
                if (main_rec is None or main_rec.get("buildId") != bid
                        or ded_runtime != [("global_dedicated", "grow"),
                                           ("global_dedicated", "pool"),
                                           ("pool_freelist", "pool")]):
                    fail("memory identity runtime alignment",
                         pr.stdout + pr.stderr + "\n" + json.dumps(ded_runtime))
                    mem_ok = False
    if mem_ok:
        print("ok memory report / watermark / cross-validation")

    # memreport tool self-checks (budget gate, offline check, exit codes).
    print("== memreport tool ==")
    p = run([sys.executable, str(ROOT / "test" / "test_memreport.py"), "--goosy", exe],
            timeout=300)
    if p.returncode != 0:
        fail("memreport tool", p.stdout + p.stderr)
    else:
        print("ok memreport tool")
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
