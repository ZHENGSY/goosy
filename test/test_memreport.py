#!/usr/bin/env python3
"""Self-checks for tools/memreport.py (static / run / check gate contracts).

Usage: python3 test/test_memreport.py [--goosy build/goosy]

Requires the Goosy compiler and a working C toolchain (the `run` subcommand
builds a small fixture). Uses only the Python standard library. Prints
`ok <case>` per passing case and exits nonzero on the first failure.
"""

from __future__ import annotations

import argparse
import copy
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TOOL = ROOT / "tools" / "memreport.py"
FIX = ROOT / "test" / "runtime"
BUILD_ID_RE = re.compile(r"^[0-9a-f]{16}$")


def run(cmd: list[str], timeout: int = 180) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, timeout=timeout)


class Checker:
    def __init__(self, goosy: str, td: Path) -> None:
        self.goosy = goosy
        self.td = td
        self.count = 0

    def path(self, name: str) -> Path:
        self.count += 1
        return self.td / f"{self.count:02d}_{name}"

    def write_json(self, name: str, obj: object) -> Path:
        p = self.path(name)
        p.write_text(json.dumps(obj, indent=2) + "\n", encoding="utf-8")
        return p

    def tool(self, *args: str) -> subprocess.CompletedProcess[str]:
        return run([sys.executable, str(TOOL), *args])

    def expect(self, name: str, p: subprocess.CompletedProcess[str], rc: int) -> None:
        if p.returncode != rc:
            raise AssertionError(
                f"{name}: expected exit {rc}, got {p.returncode}\n"
                f"stdout:\n{p.stdout[-2000:]}\nstderr:\n{p.stderr[-2000:]}"
            )
        print(f"ok {name}")

    def expect_fail_contains(self, name: str, p, rc: int, needle: str) -> None:
        self.expect(name, p, rc)
        if needle not in (p.stdout + p.stderr):
            raise AssertionError(f"{name}: expected {needle!r} in output:\n{p.stdout}\n{p.stderr}")

    def budget(self, name: str, obj: object) -> Path:
        return self.write_json(name, obj)

    def load(self, p: Path) -> dict:
        return json.loads(p.read_text(encoding="utf-8"))

    def check_item(self, report: dict, item: str) -> dict:
        for c in report["budget"]["checks"]:
            if c["item"] == item:
                return c
        raise AssertionError(f"missing budget check {item!r} in {report['budget']['checks']}")


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--goosy", default=str(ROOT / "build" / "goosy"))
    args = ap.parse_args(argv)
    goosy = args.goosy if os.path.isabs(args.goosy) else str(ROOT / args.goosy)
    if not Path(goosy).exists():
        print(f"goosy compiler not found: {goosy}", file=sys.stderr)
        return 2

    bounded = str(FIX / "memory_bounded_loop.goose")
    states = str(FIX / "memory_states.goose")
    multi = str(FIX / "memory_multi_workers.goose")
    worker = str(FIX / "memory_worker_bounds.goose")

    with tempfile.TemporaryDirectory(prefix="memreport_test_") as td_s:
        ck = Checker(goosy, Path(td_s))

        ok_budget = ck.budget("ok.json", {
            "version": 1,
            "profile": "host",
            "limits": {
                "dataStackBytes": 65536,
                "allowUnknown": True,
                "allowUnbounded": True,
            },
            "slots": {"main": {"maxBytes": 65536}},
        })

        # 1) static pass, schema fields and proven bound.
        out = ck.path("static_pass.json")
        p = ck.tool("static", "--goosy", goosy, "--src", bounded,
                    "--budget", str(ok_budget), "--out", str(out))
        ck.expect("static_pass", p, 0)
        rep = ck.load(out)
        if rep["mode"] != "static" or rep["result"] != "pass" or not BUILD_ID_RE.match(rep["buildId"]):
            raise AssertionError(f"static report header wrong: {rep.get('mode')} {rep.get('result')} {rep.get('buildId')}")
        if rep["static"]["version"] != 2 or rep["observed"] is not None:
            raise AssertionError("static report embedded schema/observed wrong")
        c = ck.check_item(rep, "slots.main.maxBytes")
        if c["status"] != "pass" or c["proven"] != 8192 or c["limit"] != 65536:
            raise AssertionError(f"static slot check wrong: {c}")
        c = ck.check_item(rep, "limits.dataStackBytes")
        if c["status"] != "pass" or c["proven"] != 8192:
            raise AssertionError(f"static dataStackBytes check wrong: {c}")

        # 2) run pass on a bounded program: observed peak must be checked and
        #    runtime record buildId must equal the static buildId.
        run_out = ck.path("run_pass.json")
        p = ck.tool("run", "--goosy", goosy, "--src", bounded,
                    "--budget", str(ok_budget), "--out", str(run_out))
        ck.expect("run_pass", p, 0)
        rep_run = ck.load(run_out)
        if rep_run["mode"] != "run" or rep_run["observed"]["runs"] != 1:
            raise AssertionError("run report header wrong")
        recs = rep_run["observed"]["threads"]
        if not recs or any(r.get("buildId") != rep_run["buildId"] for r in recs):
            raise AssertionError("runtime record buildId does not match static buildId")
        if ck.check_item(rep_run, "observed.bounds.main")["status"] != "pass":
            raise AssertionError("observed.bounds.main did not pass")
        c = ck.check_item(rep_run, "limits.dataStackBytes")
        if c["status"] != "pass" or not (isinstance(c["observedPeak"], int) and c["observedPeak"] <= 65536):
            raise AssertionError(f"run dataStackBytes check wrong: {c}")

        # 3) offline check of the saved run report.
        chk_out = ck.path("check_pass.json")
        p = ck.tool("check", "--report", str(run_out), "--budget", str(ok_budget),
                    "--out", str(chk_out))
        ck.expect("check_offline_pass", p, 0)
        if ck.load(chk_out)["result"] != "pass":
            raise AssertionError("offline check result not pass")

        # 4) unknown gate failure.
        b_unknown = ck.budget("no_unknown.json", {
            "version": 1,
            "limits": {"dataStackBytes": 1 << 20, "allowUnknown": False, "allowUnbounded": True},
        })
        p = ck.tool("static", "--goosy", goosy, "--src", states, "--budget", str(b_unknown))
        ck.expect("gate_unknown", p, 1)
        greport = json.loads(p.stdout)
        c = ck.check_item(greport, "gate.allowUnknown")
        if c["status"] != "fail" or not any(m.startswith("main") for m in c.get("matching", [])):
            raise AssertionError(f"unknown gate check wrong: {c}")

        # 5) unbounded gate failure.
        b_unb = ck.budget("no_unbounded.json", {
            "version": 1,
            "limits": {"dataStackBytes": 1 << 20, "allowUnknown": True, "allowUnbounded": False},
        })
        p = ck.tool("static", "--goosy", goosy, "--src", states, "--budget", str(b_unb))
        ck.expect("gate_unbounded", p, 1)
        greport = json.loads(p.stdout)
        c = ck.check_item(greport, "gate.allowUnbounded")
        if c["status"] != "fail" or not any(m.startswith("main") for m in c.get("matching", [])):
            raise AssertionError(f"unbounded gate check wrong: {c}")

        # 6) budget too small: static proof exceeds dataStackBytes and slot budget.
        b_small = ck.budget("small.json", {
            "version": 1,
            "limits": {"dataStackBytes": 4096, "allowUnknown": True, "allowUnbounded": True},
            "slots": {"main": {"maxBytes": 4096}},
        })
        p = ck.tool("static", "--goosy", goosy, "--src", bounded, "--budget", str(b_small))
        ck.expect("budget_too_small_static", p, 1)
        greport = json.loads(p.stdout)
        if ck.check_item(greport, "slots.main.maxBytes")["status"] != "fail" or \
                ck.check_item(greport, "limits.dataStackBytes")["status"] != "fail":
            raise AssertionError("expected both slot and dataStack limits to fail")
        p = ck.tool("run", "--goosy", goosy, "--src", bounded, "--budget", str(b_small))
        ck.expect("budget_too_small_run", p, 1)
        greport = json.loads(p.stdout)
        c = ck.check_item(greport, "limits.dataStackBytes")
        if c["status"] != "fail" or "observed programPeakLiveMemoryBytes" not in (c.get("detail") or ""):
            raise AssertionError(f"run limit failure detail wrong: {c}")

        # 7) maxConcurrentWorkers is forwarded to the compiler and verified.
        b_workers = ck.budget("workers.json", {
            "version": 1,
            "limits": {"maxConcurrentWorkers": 8, "allowUnknown": True, "allowUnbounded": True},
        })
        p = ck.tool("static", "--goosy", goosy, "--src", multi, "--budget", str(b_workers))
        ck.expect("concurrency_contract", p, 0)
        greport = json.loads(p.stdout)
        if greport["static"]["concurrency"]["maxConcurrentWorkers"] != 8 or \
                ck.check_item(greport, "concurrency.maxConcurrentWorkers")["status"] != "pass":
            raise AssertionError("concurrency contract check failed")

        # 8) run with a worker program: worker records match a static worker.
        b_run_worker = ck.budget("run_worker.json", {
            "version": 1,
            "limits": {"allowUnknown": True, "allowUnbounded": True},
        })
        p = ck.tool("run", "--goosy", goosy, "--src", worker, "--budget", str(b_run_worker))
        ck.expect("run_worker", p, 0)
        greport = json.loads(p.stdout)
        if not any(c["item"].startswith("observed.bounds.workerRecord.") and c["status"] == "pass"
                   for c in greport["budget"]["checks"]):
            raise AssertionError("worker run produced no passing workerRecord check")

        # 9) nativeStackBytes is honestly reported as unverifiable (not silently passed).
        b_native = ck.budget("native.json", {
            "version": 1,
            "limits": {"nativeStackBytes": 65536, "allowUnknown": True, "allowUnbounded": True},
        })
        p = ck.tool("static", "--goosy", goosy, "--src", bounded, "--budget", str(b_native))
        ck.expect("native_stack_unverifiable", p, 1)
        greport = json.loads(p.stdout)
        c = ck.check_item(greport, "limits.nativeStackBytes")
        if c["status"] != "fail" or "not implemented" not in (c.get("detail") or ""):
            raise AssertionError(f"nativeStackBytes check wrong: {c}")

        # 10) buildId mismatch in a saved report or record is a tool error (exit 2).
        bad_report = copy.deepcopy(rep_run)
        bad_report["buildId"] = "0000000000000000"
        bp = ck.write_json("bad_buildid.json", bad_report)
        p = ck.tool("check", "--report", str(bp), "--budget", str(ok_budget))
        ck.expect_fail_contains("buildid_top_mismatch", p, 2, "buildId")

        bad_rec = copy.deepcopy(rep_run)
        bad_rec["observed"]["threads"][0]["buildId"] = "0000000000000000"
        bp = ck.write_json("bad_rec_buildid.json", bad_rec)
        p = ck.tool("check", "--report", str(bp), "--budget", str(ok_budget))
        ck.expect_fail_contains("buildid_record_mismatch", p, 2, "buildId")

        # 11) malformed report/budget and bad inputs are tool errors (exit 2).
        bad = ck.path("bad.json")
        bad.write_text("{not json\n", encoding="utf-8")
        p = ck.tool("check", "--report", str(bad), "--budget", str(ok_budget))
        ck.expect_fail_contains("malformed_report_json", p, 2, "not valid JSON")
        p = ck.tool("check", "--report", str(bad), "--budget", str(bad))
        ck.expect_fail_contains("malformed_budget_json", p, 2, "not valid JSON")
        for name, obj in (
            ("bad_version", {"version": 2, "limits": {}}),
            ("bad_key", {"version": 1, "limits": {"unknownKey": 1}}),
            ("bad_slot", {"version": 1, "slots": {"main": {"maxBytes": -1}}}),
            ("bad_origin", {"version": 1, "native": {"safetyMarginBytes": {"value": 1, "origin": "guess"}}}),
            ("bad_limits_type", {"version": 1, "limits": {"allowUnknown": "false"}}),
        ):
            bp = ck.write_json(name + ".json", obj)
            p = ck.tool("static", "--goosy", goosy, "--src", bounded, "--budget", str(bp))
            ck.expect_fail_contains("budget_" + name, p, 2, "memreport: error")

        # 12) usage errors exit 3 and diagnostics stay on stderr.
        p = ck.tool()
        ck.expect("usage_no_subcommand", p, 3)
        p = ck.tool("static", "--goosy", goosy, "--src", bounded, "--budget", str(ok_budget),
                    "--bogus-flag")
        ck.expect_fail_contains("usage_unknown_flag", p, 3, "usage error")
        p = ck.tool("run", "--goosy", goosy, "--src", bounded, "--budget", str(ok_budget),
                    "--runs", "0")
        ck.expect_fail_contains("usage_bad_runs", p, 3, "usage error")

        # 13) M5.4: native .su/.ci hand-checked chain, origins and budget.
        su = ck.path("native_hand.su")
        su.write_text(
            "app.c:4:1:main\t16\tstatic\n"
            "app.c:2:1:branch_a\t32\tstatic\n"
            "app.c:3:1:branch_b\t48\tstatic\n"
            "app.c:1:1:leaf\t64\tstatic\n",
            encoding="utf-8",
        )
        ci = ck.path("native_hand.ci")
        ci.write_text(json.dumps({
            "formatversion": 1,
            "function": [
                {"name": "leaf", "callees": []},
                {"name": "branch_a", "callees": [{"name": "leaf"}]},
                {"name": "branch_b", "callees": [{"name": "leaf"}]},
                {"name": "main", "callees": [{"name": "branch_a"}, {"name": "branch_b"}]},
            ],
        }), encoding="utf-8")
        native_budget = ck.budget("native_hand_budget.json", {
            "version": 1,
            "limits": {"nativeStackBytes": 256, "allowUnknown": True, "allowUnbounded": True},
            "native": {
                "isrNestedBytes": {"value": 0, "origin": "measured"},
                "romUnresolvedBytes": {"value": 0, "origin": "assumed"},
                "safetyMarginBytes": {"value": 16, "origin": "derived"},
            },
        })
        nout = ck.path("native_hand_report.json")
        p = ck.tool("native", "--su", str(su), "--ci", str(ci),
                    "--budget", str(native_budget), "--out", str(nout))
        ck.expect("native_hand_chain", p, 0)
        nrep = ck.load(nout)
        chain = nrep["native"]["callChain"]
        if chain["classification"] != "bounded" or chain["maxCallChainBytes"] != 128 or \
                chain["maxCallChain"] != ["main", "branch_b", "leaf"]:
            raise AssertionError(f"native hand call chain wrong: {chain}")
        if nrep["static"] is not None or nrep["summary"]["dataStack"]["provenBoundBytes"] is not None:
            raise AssertionError("native report must keep native estimate separate from data stack")
        c = ck.check_item(nrep, "limits.nativeStackBytes")
        if c["status"] != "pass" or c["nativeEstimateBytes"] != 144 or \
                c["terms"]["maxCallChainBytes"]["value"] != 128 or \
                c["origins"] != {
                    "maxCallChainBytes": "derived",
                    "isrNestedBytes": "measured",
                    "romUnresolvedBytes": "assumed",
                    "safetyMarginBytes": "derived",
                }:
            raise AssertionError(f"native budget check/origins wrong: {c}")
        nsum = nrep["summary"]["native"]
        if nsum["classification"] != "bounded" or nsum["estimateBytes"] != 144 or \
                nsum["terms"]["safetyMarginBytes"]["origin"] != "derived":
            raise AssertionError(f"native summary wrong: {nsum}")

        # offline check of the saved native report, and tighter native budget failure.
        p = ck.tool("check", "--report", str(nout), "--budget", str(native_budget))
        ck.expect("native_check_offline", p, 0)
        tight_native = ck.budget("native_tight.json", {
            "version": 1,
            "limits": {"nativeStackBytes": 100, "allowUnknown": True, "allowUnbounded": True},
            "native": {
                "isrNestedBytes": {"value": 0, "origin": "measured"},
                "romUnresolvedBytes": {"value": 0, "origin": "assumed"},
                "safetyMarginBytes": {"value": 16, "origin": "derived"},
            },
        })
        p = ck.tool("check", "--report", str(nout), "--budget", str(tight_native))
        ck.expect("native_tight_budget", p, 1)
        trep = json.loads(p.stdout)
        if ck.check_item(trep, "limits.nativeStackBytes")["status"] != "fail":
            raise AssertionError("tight native budget should fail")

        # 14) M5.4: missing native budget term origin is reported honestly.
        missing_budget = ck.budget("native_missing.json", {
            "version": 1,
            "limits": {"nativeStackBytes": 256, "allowUnknown": True, "allowUnbounded": True},
            "native": {
                "isrNestedBytes": {"value": 0, "origin": "measured"},
                "safetyMarginBytes": {"value": 16, "origin": "derived"},
            },
        })
        p = ck.tool("native", "--su", str(su), "--ci", str(ci), "--budget", str(missing_budget))
        ck.expect("native_missing_term_origin", p, 1)
        mrep = json.loads(p.stdout)
        c = ck.check_item(mrep, "limits.nativeStackBytes")
        if c["classification"] != "unknown" or \
                c["terms"]["romUnresolvedBytes"] != {"value": None, "origin": "unset"} or \
                "missing budget native.romUnresolvedBytes" not in (c.get("detail") or ""):
            raise AssertionError(f"missing native term handling wrong: {c}")

        # 15) M5.4: VLA/alloca (dynamic,bounded) is unknown with reason.
        su_dyn = ck.path("native_dyn.su")
        su_dyn.write_text(
            "app.c:1:1:main\t16\tstatic\n"
            "app.c:2:1:vla\t48\tdynamic,bounded\n",
            encoding="utf-8",
        )
        ci_dyn = ck.path("native_dyn.ci")
        ci_dyn.write_text("main -> vla\n", encoding="utf-8")
        p = ck.tool("native", "--su", str(su_dyn), "--ci", str(ci_dyn),
                    "--budget", str(native_budget))
        ck.expect("native_vla_unknown", p, 1)
        drep = json.loads(p.stdout)
        if drep["native"]["callChain"]["classification"] != "unknown" or \
                not any("dynamic" in r and "VLA/alloca" in r for r in drep["native"]["callChain"]["reasons"]):
            raise AssertionError("VLA reason missing from callChain")
        vla = next(f for f in drep["native"]["functions"] if f["function"] == "vla")
        if vla["classification"] != "unknown" or not vla["boundedDynamic"] or \
                "VLA/alloca" not in (vla["reason"] or ""):
            raise AssertionError(f"VLA function classification wrong: {vla}")
        if ck.check_item(drep, "limits.nativeStackBytes")["status"] != "fail":
            raise AssertionError("unknown native estimate must fail nativeStackBytes")

        # 16) M5.4: recursion and indirect calls are unknown with reasons.
        su_rec = ck.path("native_rec.su")
        su_rec.write_text(
            "app.c:1:1:a\t32\tstatic\n"
            "app.c:2:1:b\t48\tstatic\n"
            "app.c:3:1:keep\t16\tstatic\n",
            encoding="utf-8",
        )
        ci_rec = ck.path("native_rec.ci")
        ci_rec.write_text("a -> b\nb -> a\nkeep -> ?\n", encoding="utf-8")
        p = ck.tool("native", "--su", str(su_rec), "--ci", str(ci_rec),
                    "--budget", str(native_budget))
        ck.expect("native_recursion_indirect_unknown", p, 1)
        rrep = json.loads(p.stdout)
        funcs = {f["function"]: f for f in rrep["native"]["functions"]}
        if "recursion cycle" not in (funcs["a"]["reason"] or "") or \
                "recursion cycle" not in (funcs["b"]["reason"] or ""):
            raise AssertionError(f"recursion reason wrong: {funcs['a']} {funcs['b']}")
        if "indirect call" not in (funcs["keep"]["reason"] or ""):
            raise AssertionError(f"indirect call reason wrong: {funcs['keep']}")
        if rrep["native"]["callChain"]["classification"] != "unknown":
            raise AssertionError("recursive/indirect call chain must be unknown")

        # 17) M5.4: .su without callgraph is honestly unknown.
        p = ck.tool("native", "--su", str(su), "--budget", str(native_budget))
        ck.expect("native_no_callgraph_unknown", p, 1)
        ncrep = json.loads(p.stdout)
        if not any("no callgraph" in r for r in ncrep["native"]["callChain"]["reasons"]):
            raise AssertionError("missing-callgraph reason not reported")

        # 18) M5.5: assigned capacity < proven bound is rejected by default and
        #     never reported as the proven bound.
        b_assigned_bad = ck.budget("assigned_bad.json", {
            "version": 1,
            "limits": {"dataStackBytes": 65536, "allowUnknown": True, "allowUnbounded": True},
            "slots": {"main": {"maxBytes": 65536, "assignedCapacityBytes": 4096}},
        })
        p = ck.tool("static", "--goosy", goosy, "--src", bounded,
                    "--budget", str(b_assigned_bad))
        ck.expect("assigned_less_than_proven_rejected", p, 1)
        arep = json.loads(p.stdout)
        c = ck.check_item(arep, "slots.main.assignedCapacityBytes")
        if c["status"] != "fail" or c["risk"] != "truncated-capacity" or \
                c["provenBoundBytes"] != 8192 or c["assignedCapacityBytes"] != 4096 or \
                c["override"] is not False or "truncated-capacity" not in (c.get("detail") or ""):
            raise AssertionError(f"truncated-capacity check wrong: {c}")
        mc = ck.check_item(arep, "slots.main.maxBytes")
        if mc["status"] != "pass" or mc["provenBoundBytes"] != 8192 or \
                mc["assignedCapacityBytes"] != 4096:
            raise AssertionError(f"maxBytes check conflated assigned/proven: {mc}")
        asum = arep["summary"]["slots"]["main"]
        if asum["provenBoundBytes"] != 8192 or asum["assignedCapacityBytes"] != 4096:
            raise AssertionError(f"summary slots wrong: {asum}")
        if "provenBoundBytes" not in arep["summary"]["semantics"] or \
                "assignedCapacityBytes" not in arep["summary"]["semantics"]:
            raise AssertionError("summary semantics missing")

        # 19) M5.5: explicit opt-in override with reason accepts the risk and
        #     records it; missing/invalid override fields are validation errors.
        reason_text = "host region is 4 KiB; strict bounded check aborts on overflow"
        b_assigned_ok = ck.budget("assigned_override.json", {
            "version": 1,
            "limits": {"dataStackBytes": 65536, "allowUnknown": True, "allowUnbounded": True},
            "slots": {"main": {
                "maxBytes": 65536,
                "assignedCapacityBytes": 4096,
                "allowTruncatedCapacity": True,
                "truncatedCapacityReason": reason_text,
            }},
        })
        p = ck.tool("static", "--goosy", goosy, "--src", bounded,
                    "--budget", str(b_assigned_ok))
        ck.expect("assigned_truncated_override", p, 0)
        orep = json.loads(p.stdout)
        c = ck.check_item(orep, "slots.main.assignedCapacityBytes")
        if c["status"] != "pass" or c["risk"] != "truncated-capacity" or \
                c["override"] is not True or c["overrideReason"] != reason_text or \
                "opt-in override" not in (c.get("detail") or ""):
            raise AssertionError(f"override check wrong: {c}")
        for name, spec in (
            ("override_no_reason", {
                "maxBytes": 65536, "assignedCapacityBytes": 4096,
                "allowTruncatedCapacity": True,
            }),
            ("reason_no_override", {
                "maxBytes": 65536, "assignedCapacityBytes": 4096,
                "truncatedCapacityReason": "because",
            }),
            ("override_no_assigned", {
                "maxBytes": 65536, "allowTruncatedCapacity": True,
                "truncatedCapacityReason": "because",
            }),
        ):
            bp = ck.budget(name + ".json", {"version": 1, "slots": {"main": spec}})
            p = ck.tool("static", "--goosy", goosy, "--src", bounded, "--budget", str(bp))
            ck.expect_fail_contains("budget_" + name, p, 2, "memreport: error")

        # 20) M5.5: run report distinguishes proven / assigned / observed fields.
        b_distinct = ck.budget("distinct.json", {
            "version": 1,
            "limits": {"dataStackBytes": 65536, "allowUnknown": True, "allowUnbounded": True},
            "slots": {"main": {"maxBytes": 65536, "assignedCapacityBytes": 16384}},
        })
        dout = ck.path("distinct_run.json")
        p = ck.tool("run", "--goosy", goosy, "--src", bounded,
                    "--budget", str(b_distinct), "--out", str(dout))
        ck.expect("run_distinguishes_proven_assigned_observed", p, 0)
        drep2 = ck.load(dout)
        ds = drep2["summary"]["slots"]["main"]
        if ds["provenBoundBytes"] != 8192 or ds["assignedCapacityBytes"] != 16384 or \
                not isinstance(ds["observedPeakBytes"], int) or \
                not isinstance(ds["observedHighWaterBytes"], int):
            raise AssertionError(f"run summary fields wrong: {ds}")
        mc = ck.check_item(drep2, "slots.main.maxBytes")
        if mc["provenBoundBytes"] != 8192 or mc["assignedCapacityBytes"] != 16384 or \
                not isinstance(mc["observedPeakBytes"], int):
            raise AssertionError(f"run slot check fields wrong: {mc}")
        dc = ck.check_item(drep2, "limits.dataStackBytes")
        if dc["provenBoundBytes"] != 8192 or dc["observedPeakBytes"] is None or \
                dc["observedHighWaterBytes"] is None:
            raise AssertionError(f"run dataStack check fields wrong: {dc}")
        ac = ck.check_item(drep2, "slots.main.assignedCapacityBytes")
        if ac["status"] != "pass" or ac["risk"] is not None:
            raise AssertionError(f"assigned>=proven check wrong: {ac}")

        print("memreport tests ok")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except AssertionError as e:
        print(f"FAIL {e}", file=sys.stderr)
        raise SystemExit(1)
