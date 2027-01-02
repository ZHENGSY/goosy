#!/usr/bin/env python3
"""memreport - static + observed + budget gate for Goosy data-stack memory.

Usage:
  python3 tools/memreport.py static --goosy build/goosy --src app.goose \
      --budget budget-plan.json [--out memreport.json]
  python3 tools/memreport.py run    --goosy build/goosy --src app.goose \
      --budget budget-plan.json [--runs N] [--out memreport.json] [-- args...]
  python3 tools/memreport.py check  --report memreport.json \
      --budget budget-plan.json [--out memreport.json]

Exit codes: 0 pass; 1 budget/gate failure; 2 input/build/buildId/tool error;
3 usage error. Machine-readable JSON goes to --out or stdout; diagnostics go
to stderr. Only the Python standard library is used.

Schemas are defined in docs/memreport-tool.md and
docs/goosy-memory-report-schema.md.
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any

EXIT_PASS = 0
EXIT_GATE = 1
EXIT_ERROR = 2
EXIT_USAGE = 3

WATERMARK_PREFIX = "goose stack watermark json: "

ALLOWED_PLAN_KEYS = {"version", "profile", "limits", "slots", "native"}
ALLOWED_LIMIT_KEYS = {
    "dataStackBytes",
    "nativeStackBytes",
    "maxConcurrentWorkers",
    "allowUnknown",
    "allowUnbounded",
}
ALLOWED_SLOT_KEYS = {"maxBytes"}
ALLOWED_NATIVE_KEYS = {"isrNestedBytes", "romUnresolvedBytes", "safetyMarginBytes"}
ALLOWED_NATIVE_ITEM_KEYS = {"value", "origin"}
ORIGINS = {"measured", "assumed", "derived"}


class ToolError(Exception):
    """Input, build, fingerprint or internal tool error (exit 2)."""


class UsageError(Exception):
    """Command-line usage error (exit 3)."""


def eprint(*args: Any) -> None:
    print(*args, file=sys.stderr)


# ---------------------------------------------------------------------------
# budget-plan.json v1 validation


def _is_int(v: Any) -> bool:
    return isinstance(v, int) and not isinstance(v, bool)


def _req_nonneg_int(v: Any, where: str) -> int:
    if not _is_int(v) or v < 0:
        raise ToolError(f"{where}: expected a non-negative integer, got {v!r}")
    return v


def validate_budget(plan: Any) -> dict[str, Any]:
    if not isinstance(plan, dict):
        raise ToolError("budget plan: top level must be an object")
    unknown = sorted(set(plan) - ALLOWED_PLAN_KEYS)
    if unknown:
        raise ToolError(f"budget plan: unknown top-level field(s): {', '.join(unknown)}")
    if plan.get("version") != 1 or not _is_int(plan.get("version")):
        raise ToolError("budget plan: version must be integer 1")
    if "profile" in plan and (not isinstance(plan["profile"], str) or not plan["profile"]):
        raise ToolError("budget plan: profile must be a non-empty string")
    limits = plan.get("limits")
    if limits is None:
        limits = {}
    if not isinstance(limits, dict):
        raise ToolError("budget plan: limits must be an object")
    unknown = sorted(set(limits) - ALLOWED_LIMIT_KEYS)
    if unknown:
        raise ToolError(f"budget plan: unknown limits field(s): {', '.join(unknown)}")
    out_limits: dict[str, Any] = {}
    for k in ("dataStackBytes", "nativeStackBytes"):
        if k in limits:
            out_limits[k] = _req_nonneg_int(limits[k], f"budget plan: limits.{k}")
    if "maxConcurrentWorkers" in limits:
        m = limits["maxConcurrentWorkers"]
        if not _is_int(m) or m < 1:
            raise ToolError("budget plan: limits.maxConcurrentWorkers must be an integer >= 1")
        out_limits["maxConcurrentWorkers"] = m
    for k in ("allowUnknown", "allowUnbounded"):
        if k in limits:
            if not isinstance(limits[k], bool):
                raise ToolError(f"budget plan: limits.{k} must be true or false")
            out_limits[k] = limits[k]
    slots = plan.get("slots")
    out_slots: dict[str, int] = {}
    if slots is not None:
        if not isinstance(slots, dict):
            raise ToolError("budget plan: slots must be an object")
        for name, spec in slots.items():
            if not isinstance(name, str) or not name:
                raise ToolError("budget plan: slots keys must be non-empty strings")
            if not isinstance(spec, dict):
                raise ToolError(f"budget plan: slots.{name} must be an object")
            unknown = sorted(set(spec) - ALLOWED_SLOT_KEYS)
            if unknown:
                raise ToolError(f"budget plan: unknown slots.{name} field(s): {', '.join(unknown)}")
            if "maxBytes" not in spec:
                raise ToolError(f"budget plan: slots.{name} requires maxBytes")
            out_slots[name] = _req_nonneg_int(spec["maxBytes"], f"budget plan: slots.{name}.maxBytes")
    native = plan.get("native")
    out_native: dict[str, Any] = {}
    if native is not None:
        if not isinstance(native, dict):
            raise ToolError("budget plan: native must be an object")
        unknown = sorted(set(native) - ALLOWED_NATIVE_KEYS)
        if unknown:
            raise ToolError(f"budget plan: unknown native field(s): {', '.join(unknown)}")
        for name, item in native.items():
            if not isinstance(item, dict):
                raise ToolError(f"budget plan: native.{name} must be an object")
            unknown = sorted(set(item) - ALLOWED_NATIVE_ITEM_KEYS)
            if unknown:
                raise ToolError(f"budget plan: unknown native.{name} field(s): {', '.join(unknown)}")
            if "value" not in item or "origin" not in item:
                raise ToolError(f"budget plan: native.{name} requires value and origin")
            _req_nonneg_int(item["value"], f"budget plan: native.{name}.value")
            if item["origin"] not in ORIGINS:
                raise ToolError(
                    f"budget plan: native.{name}.origin must be one of {sorted(ORIGINS)}"
                )
            out_native[name] = {"value": item["value"], "origin": item["origin"]}
    return {
        "version": 1,
        "profile": plan.get("profile"),
        "limits": out_limits,
        "slots": out_slots,
        "native": out_native,
    }


def load_budget(path: str) -> dict[str, Any]:
    try:
        with open(path, "r", encoding="utf-8") as f:
            raw = json.load(f)
    except OSError as e:
        raise ToolError(f"cannot read budget plan {path}: {e}") from e
    except ValueError as e:
        raise ToolError(f"budget plan {path} is not valid JSON: {e}") from e
    return validate_budget(raw)


# ---------------------------------------------------------------------------
# compiler invocation and static/observation parsing


def run_cmd(cmd: list[str], cwd: str | None = None, timeout: int = 180) -> subprocess.CompletedProcess:
    try:
        return subprocess.run(
            cmd, cwd=cwd, capture_output=True, text=True, timeout=timeout
        )
    except FileNotFoundError as e:
        raise ToolError(f"cannot execute {cmd[0]}: {e}") from e
    except subprocess.TimeoutExpired as e:
        raise ToolError(f"command timed out after {timeout}s: {' '.join(cmd)}") from e


def check_goosy(goosy: str) -> None:
    if not Path(goosy).exists():
        raise ToolError(f"goosy compiler not found: {goosy}")


def static_analyze(goosy: str, src: str, plan: dict[str, Any]) -> dict[str, Any]:
    if not Path(src).exists():
        raise ToolError(f"source file not found: {src}")
    cmd = [goosy, "check", "--memory-json"]
    mcw = plan["limits"].get("maxConcurrentWorkers")
    if mcw is not None:
        cmd += ["--max-concurrent-workers", str(mcw)]
    cmd.append(src)
    p = run_cmd(cmd)
    if p.returncode != 0:
        raise ToolError(f"goosy check failed (exit {p.returncode}):\n{p.stderr.strip()}")
    try:
        rep = json.loads(p.stdout)
    except ValueError as e:
        raise ToolError(f"goosy --memory-json output is not valid JSON: {e}") from e
    if not isinstance(rep, dict) or rep.get("version") != 2:
        raise ToolError("static report is not schema version 2")
    bid = rep.get("buildId")
    if not isinstance(bid, str) or not bid:
        raise ToolError("static report has no buildId (compiler too old or corrupt report)")
    for key in ("main", "workers", "total", "concurrency"):
        if key not in rep:
            raise ToolError(f"static report missing field: {key}")
    if mcw is not None:
        conc = rep.get("concurrency", {})
        if conc.get("maxConcurrentWorkers") != mcw or conc.get("bounded") is not True:
            raise ToolError(
                "compiler concurrency contract does not match budget maxConcurrentWorkers "
                f"({conc.get('maxConcurrentWorkers')!r} != {mcw})"
            )
    return rep


def parse_watermark_stderr(text: str) -> list[dict[str, Any]]:
    records: list[dict[str, Any]] = []
    for line in text.splitlines():
        if line.startswith(WATERMARK_PREFIX):
            try:
                rec = json.loads(line[len(WATERMARK_PREFIX) :])
            except ValueError as e:
                raise ToolError(f"invalid watermark JSON record: {e}") from e
            if not isinstance(rec, dict) or rec.get("version") != 1:
                raise ToolError("watermark record is not JSON version 1")
            records.append(rec)
    return records


def program_records(static: dict[str, Any]) -> list[tuple[str, dict[str, Any]]]:
    """(budget slot name, static program object) for main and every worker."""
    out = [("main", static["main"])]
    for w in static.get("workers", []):
        out.append((f"worker:{w.get('name')}", w))
    return out


def find_program(static: dict[str, Any], name: str) -> dict[str, Any] | None:
    if name == "main":
        return static.get("main")
    if name.startswith("worker:"):
        wname = name[len("worker:") :]
        for w in static.get("workers", []):
            if w.get("name") == wname:
                return w
    return None


def check_budget(
    plan: dict[str, Any],
    static: dict[str, Any],
    observed: dict[str, Any] | None,
    *,
    require_static_data_limit: bool = False,
) -> tuple[list[dict[str, Any]], str]:
    """Builds the budget checks. Returns (checks, 'pass'|'fail')."""
    checks: list[dict[str, Any]] = []

    def add(item: str, ok: bool, **fields: Any) -> None:
        c: dict[str, Any] = {"item": item, "status": "pass" if ok else "fail"}
        c.update(fields)
        checks.append(c)

    limits = plan["limits"]
    progs = program_records(static)

    # Gate: unknown / unbounded classifications anywhere, at slot granularity
    # as well as program/total summaries (a program summary dominated by a
    # worse slot must not hide an unknown slot from allowUnknown=false).
    for cls, key, label in (
        ("unknown", "allowUnknown", "allowUnknown"),
        ("unbounded", "allowUnbounded", "allowUnbounded"),
    ):
        if key in limits:
            allowed = limits[key]
            bad: list[str] = []
            for name, prog in progs:
                for st in prog.get("stacks", []):
                    if st.get("classification") == cls:
                        bad.append(f"{name}.stack[{st.get('index')}]")
                for e in prog.get("dedicatedEntries", []):
                    if e.get("classification") == cls:
                        bad.append(f"{name}.dedicated[{e.get('slot')}]")
                if prog.get("classification") == cls:
                    bad.append(name)
            if static.get("total", {}).get("classification") == cls:
                bad.append("total")
            ok = allowed or not bad
            add(
                f"gate.{label}",
                ok,
                allowed=allowed,
                classification=cls,
                matching=bad,
            )

    # Static slot budgets.
    for sname, max_bytes in plan["slots"].items():
        prog = find_program(static, sname)
        if prog is None:
            add(f"slots.{sname}.maxBytes", False, limit=max_bytes, detail="slot not found in static report")
            continue
        cls = prog.get("classification")
        bound = prog.get("boundBytes")
        if cls == "bounded" and _is_int(bound):
            add(
                f"slots.{sname}.maxBytes",
                bound <= max_bytes,
                proven=bound,
                limit=max_bytes,
                classification=cls,
            )
        else:
            add(
                f"slots.{sname}.maxBytes",
                False,
                proven=None,
                limit=max_bytes,
                classification=cls,
                detail="budget slot requires a statically bounded program",
            )

    # Data stack limit: static proof if bounded; run mode also checks observed peak.
    if "dataStackBytes" in limits:
        limit = limits["dataStackBytes"]
        tot_cls = static.get("total", {}).get("classification")
        tot_bound = static.get("total", {}).get("boundBytes")
        observed_peak: int | None = None
        if observed is not None:
            peaks = [
                r.get("programPeakLiveMemoryBytes")
                for r in observed.get("threads", [])
                if _is_int(r.get("programPeakLiveMemoryBytes"))
            ]
            if peaks and len(peaks) == len(observed.get("threads", [])):
                observed_peak = max(peaks)
        proven = tot_bound if tot_cls == "bounded" and _is_int(tot_bound) else None
        ok = True
        detail_parts: list[str] = []
        if proven is not None:
            if proven > limit:
                ok = False
                detail_parts.append(f"static total bound {proven} exceeds limit {limit}")
        elif require_static_data_limit or observed is None:
            ok = False
            detail_parts.append(
                f"static total classification is {tot_cls}; cannot prove <= {limit}"
            )
        if observed is not None:
            if observed_peak is None:
                ok = False
                detail_parts.append("observed peak missing from run records")
            elif observed_peak > limit:
                ok = False
                detail_parts.append(
                    f"observed programPeakLiveMemoryBytes {observed_peak} exceeds limit {limit}"
                )
        if proven is None and observed is not None and ok:
            detail_parts.append(
                f"static total is {tot_cls}; observed peak {observed_peak} <= {limit} is a run observation, not a proof"
            )
        add(
            "limits.dataStackBytes",
            ok,
            proven=proven,
            staticClassification=tot_cls,
            observedPeak=observed_peak,
            limit=limit,
            detail="; ".join(detail_parts) if detail_parts else None,
        )

    if "nativeStackBytes" in limits:
        add(
            "limits.nativeStackBytes",
            False,
            proven=None,
            limit=limits["nativeStackBytes"],
            detail="native C stack (SU) analysis is not implemented in memreport v1; cannot verify",
        )

    if observed is not None:
        # Static vs dynamic bound cross-checks on every bounded stack/slot.
        by_thread: dict[str, list[dict[str, Any]]] = {}
        for rec in observed.get("threads", []):
            by_thread.setdefault(str(rec.get("thread")), []).append(rec)
        main_recs = by_thread.get("main", [])
        if not main_recs:
            add("observed.mainRecord", False, detail="no main-thread watermark record")
        else:
            ok, detail = _check_record_against_program(static["main"], main_recs[-1])
            add("observed.bounds.main", ok, detail=detail)
        for rec in observed.get("threads", []):
            if rec.get("thread") == "main":
                continue
            prog = _match_worker(static, rec)
            if prog is None:
                add(
                    f"observed.workerRecord.{rec.get('thread')}",
                    False,
                    detail="worker record does not match any static worker region layout",
                )
                continue
            ok, detail = _check_record_against_program(prog, rec)
            add(f"observed.bounds.workerRecord.{rec.get('thread')}", ok, detail=detail)
        total = static.get("total", {})
        if total.get("classification") == "bounded" and _is_int(total.get("boundBytes")):
            tbound = total["boundBytes"]
            peaks = [r.get("programPeakLiveMemoryBytes", 0) for r in observed.get("threads", [])]
            if any(not _is_int(p) or p > tbound for p in peaks):
                add("observed.bounds.total", False, detail="program peak exceeds static total bound")
            else:
                add("observed.bounds.total", True, proven=tbound)
    # Concurrency contract consistency (also validated when invoking goosy).
    if "maxConcurrentWorkers" in limits:
        m = limits["maxConcurrentWorkers"]
        conc = static.get("concurrency", {})
        add(
            "concurrency.maxConcurrentWorkers",
            conc.get("maxConcurrentWorkers") == m and conc.get("bounded") is True,
            contract=m,
            staticContract=conc.get("maxConcurrentWorkers"),
        )

    failed = any(c["status"] != "pass" for c in checks)
    return checks, ("fail" if failed else "pass")


def _match_worker(static: dict[str, Any], rec: dict[str, Any]) -> dict[str, Any] | None:
    regions = rec.get("regions", [])
    for w in static.get("workers", []):
        if _check_record_against_program(w, rec, report=False)[0]:
            return w
    # Fallback: owner of first indexed region matching worker name.
    owners = {
        rg.get("owner")
        for rg in regions
        if rg.get("regionKind") == "indexed" or rg.get("kind") == "indexed"
    }
    for w in static.get("workers", []):
        if w.get("name") in owners:
            return w
    return None


def _check_record_against_program(
    prog: dict[str, Any], rec: dict[str, Any], report: bool = True
) -> tuple[bool, str]:
    regions = rec.get("regions", [])
    expected = prog.get("dataStacks", 0) + prog.get("dedicatedStacks", 0)
    if len(regions) != expected:
        return False, f"region count {len(regions)} != static {expected}"
    for st in prog.get("stacks", []):
        idx = st.get("index")
        if not _is_int(idx) or idx < 0 or idx >= len(regions):
            return False, f"stack index {idx} out of range"
        rg = regions[idx]
        if (st.get("slotId") is not None and rg.get("slotId") != st.get("slotId")) or (
            rg.get("kind") != "indexed"
        ):
            return False, f"indexed region {idx} identity mismatch"
        if st.get("classification") == "bounded":
            hw = rg.get("regionHighWatermarkBytes")
            if not _is_int(hw) or hw > st.get("boundBytes", -1):
                return False, (
                    f"stack {idx} observed high-watermark {hw} exceeds static bound "
                    f"{st.get('boundBytes')}"
                )
    for e in prog.get("dedicatedEntries", []):
        idx = e.get("index")
        if not _is_int(idx) or idx < 0 or idx >= len(regions):
            return False, f"dedicated index {idx} out of range"
        rg = regions[idx]
        if e.get("slotId") is not None and rg.get("slotId") != e.get("slotId"):
            return False, f"dedicated region {idx} slotId mismatch"
        if e.get("kind") is not None and rg.get("regionKind") not in (None, e.get("kind")):
            return False, (
                f"dedicated region {idx} kind {rg.get('regionKind')} != static {e.get('kind')}"
            )
        if e.get("owner") is not None and rg.get("owner") not in (None, e.get("owner")):
            return False, f"dedicated region {idx} owner {rg.get('owner')} != static {e.get('owner')}"
        if e.get("classification") == "bounded":
            hw = rg.get("regionHighWatermarkBytes")
            if not _is_int(hw) or hw > e.get("boundBytes", -1):
                return False, (
                    f"dedicated slot {e.get('slot')} observed high-watermark {hw} exceeds "
                    f"static bound {e.get('boundBytes')}"
                )
    return True, ""


# ---------------------------------------------------------------------------
# subcommands


def write_report(report: dict[str, Any], out: str | None) -> None:
    text = json.dumps(report, indent=2, sort_keys=False) + "\n"
    if out:
        try:
            Path(out).write_text(text, encoding="utf-8")
        except OSError as e:
            raise ToolError(f"cannot write report {out}: {e}") from e
    else:
        sys.stdout.write(text)


def cmd_static(args: argparse.Namespace) -> int:
    plan = load_budget(args.budget)
    check_goosy(args.goosy)
    static = static_analyze(args.goosy, args.src, plan)
    checks, result = check_budget(plan, static, None, require_static_data_limit=True)
    report = {
        "version": 1,
        "tool": "goosy-memreport",
        "mode": "static",
        "buildId": static["buildId"],
        "source": args.src,
        "static": static,
        "observed": None,
        "budget": {"plan": plan, "checks": checks},
        "result": result,
    }
    write_report(report, args.out)
    return EXIT_PASS if result == "pass" else EXIT_GATE


def cmd_run(args: argparse.Namespace) -> int:
    if args.runs < 1:
        raise UsageError("--runs must be >= 1")
    plan = load_budget(args.budget)
    check_goosy(args.goosy)
    static = static_analyze(args.goosy, args.src, plan)
    with tempfile.TemporaryDirectory(prefix="memreport-") as td:
        exe = str(Path(td) / "app")
        build = [args.goosy, "build", "-DGS_STACK_WATERMARK_JSON=1", "-o", exe, args.src]
        p = run_cmd(build)
        if p.returncode != 0:
            raise ToolError(f"goosy build failed (exit {p.returncode}):\n{p.stderr.strip()}")
        if not Path(exe).exists():
            raise ToolError("goosy build succeeded but produced no executable")
        records: list[dict[str, Any]] = []
        for run_idx in range(args.runs):
            rp = run_cmd([exe] + list(args.program_args or []))
            if rp.returncode != 0:
                raise ToolError(
                    f"built program exited with {rp.returncode} on run {run_idx + 1}:\n"
                    f"{rp.stderr.strip()}"
                )
            recs = parse_watermark_stderr(rp.stderr)
            if not recs:
                raise ToolError(
                    "built program emitted no watermark JSON records "
                    "(was the -DGS_STACK_WATERMARK_JSON=1 define applied?)"
                )
            for rec in recs:
                bid = rec.get("buildId")
                if not isinstance(bid, str) or not bid:
                    raise ToolError("watermark record has no buildId")
                if bid != static["buildId"]:
                    raise ToolError(
                        f"buildId mismatch: static report {static['buildId']} vs runtime record {bid}"
                    )
                rec_copy = dict(rec)
                rec_copy["run"] = run_idx
                records.append(rec_copy)
    observed = {"runs": args.runs, "threads": records}
    checks, result = check_budget(plan, static, observed, require_static_data_limit=False)
    report = {
        "version": 1,
        "tool": "goosy-memreport",
        "mode": "run",
        "buildId": static["buildId"],
        "source": args.src,
        "static": static,
        "observed": observed,
        "budget": {"plan": plan, "checks": checks},
        "result": result,
    }
    write_report(report, args.out)
    return EXIT_PASS if result == "pass" else EXIT_GATE


def validate_report(report: Any) -> None:
    if not isinstance(report, dict):
        raise ToolError("report: top level must be an object")
    if report.get("version") != 1:
        raise ToolError("report: version must be 1")
    if not isinstance(report.get("buildId"), str) or not report["buildId"]:
        raise ToolError("report: missing buildId")
    static = report.get("static")
    if not isinstance(static, dict) or static.get("version") != 2:
        raise ToolError("report: missing schema v2 static section")
    for key in ("main", "workers", "total", "concurrency"):
        if key not in static:
            raise ToolError(f"report: static section missing {key}")
    observed = report.get("observed")
    if observed is not None:
        if not isinstance(observed, dict) or not isinstance(observed.get("threads"), list):
            raise ToolError("report: observed must be null or hold a threads array")
        for rec in observed["threads"]:
            if not isinstance(rec, dict) or not isinstance(rec.get("regions"), list):
                raise ToolError("report: malformed observed thread record")
            if rec.get("buildId") != report["buildId"]:
                raise ToolError("report: observed record buildId does not match report buildId")


def cmd_check(args: argparse.Namespace) -> int:
    plan = load_budget(args.budget)
    try:
        with open(args.report, "r", encoding="utf-8") as f:
            report = json.load(f)
    except OSError as e:
        raise ToolError(f"cannot read report {args.report}: {e}") from e
    except ValueError as e:
        raise ToolError(f"report {args.report} is not valid JSON: {e}") from e
    validate_report(report)
    if report.get("buildId") != report["static"].get("buildId"):
        raise ToolError("report: top-level buildId does not match static.buildId")
    observed = report.get("observed")
    checks, result = check_budget(
        plan, report["static"], observed, require_static_data_limit=(observed is None)
    )
    out_report = dict(report)
    out_report["mode"] = "check"
    out_report["budget"] = {"plan": plan, "checks": checks}
    out_report["result"] = result
    write_report(out_report, args.out)
    return EXIT_PASS if result == "pass" else EXIT_GATE


# ---------------------------------------------------------------------------


class Parser(argparse.ArgumentParser):
    def error(self, message: str) -> None:
        raise UsageError(message)


def main(argv: list[str] | None = None) -> int:
    ap = Parser(prog="memreport.py", description=__doc__,
                formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)

    sp = sub.add_parser("static", help="static proof + budget gate")
    sp.add_argument("--goosy", default="build/goosy")
    sp.add_argument("--src", required=True)
    sp.add_argument("--budget", required=True)
    sp.add_argument("--out")

    rp = sub.add_parser("run", help="static proof + one-run watermark observation + budget gate")
    rp.add_argument("--goosy", default="build/goosy")
    rp.add_argument("--src", required=True)
    rp.add_argument("--budget", required=True)
    rp.add_argument("--runs", type=int, default=1)
    rp.add_argument("--out")

    cp = sub.add_parser("check", help="re-check a saved report offline against a budget")
    cp.add_argument("--report", required=True)
    cp.add_argument("--budget", required=True)
    cp.add_argument("--out")

    argv = list(sys.argv[1:] if argv is None else argv)
    program_args: list[str] = []
    parse_argv = argv
    if "--" in argv:
        idx = argv.index("--")
        parse_argv = argv[:idx]
        program_args = argv[idx + 1 :]
    try:
        args, extra = ap.parse_known_args(parse_argv)
        if extra:
            raise UsageError(f"unrecognized arguments: {' '.join(extra)}")
        args.program_args = program_args if args.cmd == "run" else []
        if args.cmd == "static":
            return cmd_static(args)
        if args.cmd == "run":
            return cmd_run(args)
        if args.cmd == "check":
            return cmd_check(args)
        raise UsageError(f"unknown command {args.cmd}")
    except UsageError as e:
        eprint(f"memreport: usage error: {e}")
        return EXIT_USAGE
    except ToolError as e:
        eprint(f"memreport: error: {e}")
        return EXIT_ERROR


if __name__ == "__main__":
    sys.exit(main())
