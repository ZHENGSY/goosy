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
import re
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
ALLOWED_SLOT_KEYS = {
    "maxBytes",
    "assignedCapacityBytes",
    "allowTruncatedCapacity",
    "truncatedCapacityReason",
}
ALLOWED_NATIVE_KEYS = {"isrNestedBytes", "romUnresolvedBytes", "safetyMarginBytes"}
ALLOWED_NATIVE_ITEM_KEYS = {"value", "origin"}
ORIGINS = {"measured", "assumed", "derived"}
NATIVE_TERMS = ("isrNestedBytes", "romUnresolvedBytes", "safetyMarginBytes")
_NO_CALLEE = object()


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
    out_slots: dict[str, dict[str, Any]] = {}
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
            out_slot: dict[str, Any] = {
                "maxBytes": _req_nonneg_int(spec["maxBytes"], f"budget plan: slots.{name}.maxBytes")
            }
            if "assignedCapacityBytes" in spec:
                out_slot["assignedCapacityBytes"] = _req_nonneg_int(
                    spec["assignedCapacityBytes"],
                    f"budget plan: slots.{name}.assignedCapacityBytes",
                )
            if "allowTruncatedCapacity" in spec:
                if not isinstance(spec["allowTruncatedCapacity"], bool):
                    raise ToolError(
                        f"budget plan: slots.{name}.allowTruncatedCapacity must be true or false"
                    )
                out_slot["allowTruncatedCapacity"] = spec["allowTruncatedCapacity"]
            if "truncatedCapacityReason" in spec:
                reason = spec["truncatedCapacityReason"]
                if not isinstance(reason, str) or not reason.strip():
                    raise ToolError(
                        f"budget plan: slots.{name}.truncatedCapacityReason must be a non-empty string"
                    )
                out_slot["truncatedCapacityReason"] = reason
            if out_slot.get("allowTruncatedCapacity") is True and "truncatedCapacityReason" not in out_slot:
                raise ToolError(
                    f"budget plan: slots.{name}.allowTruncatedCapacity=true requires "
                    "truncatedCapacityReason"
                )
            if "truncatedCapacityReason" in out_slot and out_slot.get("allowTruncatedCapacity") is not True:
                raise ToolError(
                    f"budget plan: slots.{name}.truncatedCapacityReason requires "
                    "allowTruncatedCapacity=true"
                )
            if ("allowTruncatedCapacity" in out_slot or "truncatedCapacityReason" in out_slot) and \
                    "assignedCapacityBytes" not in out_slot:
                raise ToolError(
                    f"budget plan: slots.{name} truncated-capacity override requires "
                    "assignedCapacityBytes"
                )
            out_slots[name] = out_slot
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
# native C stack (.su + optional .ci callgraph) analysis


def _collect_artifacts(paths: list[str], suffix: str, label: str) -> list[str]:
    out: list[str] = []
    for raw in paths:
        path = Path(raw)
        if not path.exists():
            raise ToolError(f"{label} path not found: {raw}")
        if path.is_dir():
            out.extend(str(p) for p in sorted(path.rglob(f"*{suffix}")))
        else:
            out.append(str(path))
    return out


def parse_su_text(text: str, source: str = "<su>") -> list[dict[str, Any]]:
    entries: list[dict[str, Any]] = []
    for lineno, raw in enumerate(text.splitlines(), 1):
        line = raw.rstrip("\r\n")
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        parts = line.split("\t")
        if len(parts) < 3:
            raise ToolError(f"{source}:{lineno}: malformed stack-usage line: {line!r}")
        left = parts[0]
        try:
            static_bytes = int(parts[1].strip())
        except ValueError as e:
            raise ToolError(f"{source}:{lineno}: invalid static byte count {parts[1]!r}") from e
        if static_bytes < 0:
            raise ToolError(f"{source}:{lineno}: negative stack usage {static_bytes}")
        qualifier = ",".join(parts[2:]).strip()
        tokens = {t.strip() for t in qualifier.split(",") if t.strip()}
        dynamic = "dynamic" in tokens
        bounded_dynamic = dynamic and "bounded" in tokens
        qualifier_ok = bool(tokens) and (tokens <= {"static", "dynamic", "bounded"})
        m = re.match(r"^(.*):(\d+):(\d+):(.*)$", left)
        if m:
            file_name, line_no, col_no, func = m.group(1), int(m.group(2)), int(m.group(3)), m.group(4)
        else:
            m = re.match(r"^(.*):(\d+):(.*)$", left)
            if not m:
                file_name, line_no, col_no, func = "", 0, 0, left
            else:
                file_name, line_no, col_no, func = m.group(1), int(m.group(2)), 0, m.group(3)
        func = func.strip()
        if not func:
            raise ToolError(f"{source}:{lineno}: empty function name in stack-usage line")
        entries.append({
            "function": func,
            "file": file_name,
            "line": line_no,
            "column": col_no,
            "staticBytes": static_bytes,
            "qualifier": qualifier,
            "dynamic": dynamic,
            "boundedDynamic": bounded_dynamic,
            "qualifierOk": qualifier_ok,
        })
    return entries


def parse_su_files(paths: list[str]) -> tuple[list[dict[str, Any]], list[str]]:
    entries: list[dict[str, Any]] = []
    files: list[str] = []
    for path in paths:
        try:
            text = Path(path).read_text(encoding="utf-8")
        except OSError as e:
            raise ToolError(f"cannot read stack-usage file {path}: {e}") from e
        files.append(path)
        entries.extend(parse_su_text(text, path))
    return entries, files


def _ci_add(graph: dict[str, dict[str, Any]], caller: Any, callee: Any = _NO_CALLEE,
            indirect: bool = False) -> None:
    if not isinstance(caller, str) or not caller:
        return
    ent = graph.setdefault(caller, {"callees": [], "indirect": False, "present": True})
    if indirect or (
        callee is not _NO_CALLEE
        and (callee is None or callee in ("", "?", "*", "<unknown>", "indirect"))
    ):
        ent["indirect"] = True
        return
    if callee is _NO_CALLEE:
        return
    if isinstance(callee, str):
        if callee not in ent["callees"]:
            ent["callees"].append(callee)


def _parse_ci_json(obj: Any, graph: dict[str, dict[str, Any]]) -> None:
    if isinstance(obj, list):
        for item in obj:
            _parse_ci_json(item, graph)
        return
    if not isinstance(obj, dict):
        return
    edges = obj.get("edges")
    if isinstance(edges, list):
        for e in edges:
            if isinstance(e, dict):
                caller = e.get("caller") or e.get("from")
                callee = e.get("callee") or e.get("to")
                ind = bool(e.get("indirect")) or callee in (None, "?", "*", "<unknown>")
                _ci_add(graph, caller, callee, ind)
    calls = obj.get("calls")
    if isinstance(calls, list) and any(isinstance(c, dict) and ("caller" in c or "callee" in c or "from" in c or "to" in c) for c in calls):
        for e in calls:
            if isinstance(e, dict):
                caller = e.get("caller") or e.get("from")
                callee = e.get("callee") or e.get("to")
                ind = bool(e.get("indirect")) or callee in (None, "?", "*", "<unknown>")
                _ci_add(graph, caller, callee, ind)
    for key in ("function", "functions"):
        if isinstance(obj.get(key), list):
            for item in obj[key]:
                _parse_ci_json(item, graph)
    if isinstance(obj.get("name"), str) and any(
        k in obj for k in ("callees", "calls", "indirect", "su")
    ):
        caller = obj["name"]
        _ci_add(graph, caller)
        if obj.get("indirect") is True:
            _ci_add(graph, caller, None, True)
        for c in obj.get("callees", obj.get("calls", []) if isinstance(obj.get("calls"), list) else []) or []:
            if isinstance(c, str):
                _ci_add(graph, caller, c)
            elif isinstance(c, dict):
                nm = c.get("name") or c.get("callee") or c.get("to")
                ind = bool(c.get("indirect")) or c.get("type") == "indirect" or nm in (None, "?", "*", "<unknown>")
                _ci_add(graph, caller, nm, ind)
    if isinstance(obj.get("callgraph"), (list, dict)):
        _parse_ci_json(obj["callgraph"], graph)


def parse_ci_text(text: str, source: str, graph: dict[str, dict[str, Any]]) -> None:
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or line.startswith("//"):
            continue
        if "->" in line or "=>" in line:
            caller, target = re.split(r"\s*(?:->|=>)\s*", line, maxsplit=1)
            caller = caller.strip()
            target = target.strip().split()[0] if target.strip() else ""
            ind = target in ("?", "*", "<unknown>", "indirect")
            _ci_add(graph, caller, target, ind)
            continue
        if "\t" in line:
            parts = line.split("\t")
            _ci_add(graph, parts[0].strip(), parts[1].strip() if len(parts) > 1 else None)
            continue
        toks = line.split()
        if len(toks) >= 2:
            ind = toks[1] in ("?", "*", "<unknown>", "indirect")
            _ci_add(graph, toks[0], toks[1], ind)
            continue
        raise ToolError(f"{source}: malformed callgraph line: {line!r}")


def parse_ci_files(paths: list[str]) -> tuple[dict[str, dict[str, Any]], list[str]]:
    graph: dict[str, dict[str, Any]] = {}
    files: list[str] = []
    for path in paths:
        try:
            text = Path(path).read_text(encoding="utf-8")
        except OSError as e:
            raise ToolError(f"cannot read callgraph file {path}: {e}") from e
        files.append(path)
        stripped = text.lstrip()
        if stripped.startswith("{") or stripped.startswith("["):
            try:
                obj = json.loads(text)
            except ValueError as e:
                raise ToolError(f"callgraph file {path} is not valid JSON: {e}") from e
            _parse_ci_json(obj, graph)
        else:
            parse_ci_text(text, path, graph)
    return graph, files


def analyze_native(
    su_entries: list[dict[str, Any]],
    ci_graph: dict[str, dict[str, Any]],
    has_callgraph: bool,
    su_files: list[str],
    ci_files: list[str],
) -> dict[str, Any]:
    funcs: dict[str, dict[str, Any]] = {}
    for e in su_entries:
        name = e["function"]
        if name in funcs:
            old = funcs[name]
            if (old["staticBytes"], old["qualifier"]) != (e["staticBytes"], e["qualifier"]):
                old["duplicateConflict"] = True
            continue
        funcs[name] = dict(e)
    if not funcs:
        raise ToolError("no functions found in stack-usage (.su) input")

    adj: dict[str, list[str]] = {name: [] for name in funcs}
    for name, f in funcs.items():
        reasons: list[str] = []
        if f.get("duplicateConflict"):
            reasons.append("duplicate function name with conflicting stack-usage entries")
        if f["dynamic"]:
            extra = " (bounded dynamic)" if f["boundedDynamic"] else ""
            reasons.append(f"dynamic stack allocation (VLA/alloca; qualifier {f['qualifier']}){extra}")
        if not f["qualifierOk"]:
            reasons.append(f"unrecognized stack-usage qualifier: {f['qualifier']}")
        f["_reasons"] = reasons
        f["callees"] = []
        f["indirectCalls"] = []
        if not has_callgraph:
            reasons.append("no callgraph (.ci) provided; callees and call chain are unknown")
            continue
        ci = ci_graph.get(name)
        if ci is None:
            reasons.append("function missing from callgraph (.ci)")
            continue
        if ci.get("indirect"):
            f["indirectCalls"] = ["<indirect>"]
            reasons.append("indirect call (function pointer or unresolved callee)")
        for callee in ci.get("callees", []):
            f["callees"].append(callee)
            if callee not in funcs:
                reasons.append(f"callee {callee} missing from stack-usage (.su)")
            elif callee not in adj[name]:
                adj[name].append(callee)

    # Mark recursion cycles (SCC size > 1 or self edge).
    order: list[str] = []
    visited: set[str] = set()
    for start in funcs:
        if start in visited:
            continue
        visited.add(start)
        stack: list[tuple[str, Any]] = [(start, iter(adj[start]))]
        while stack:
            node, it = stack[-1]
            try:
                nxt = next(it)
            except StopIteration:
                order.append(node)
                stack.pop()
                continue
            if nxt not in visited:
                visited.add(nxt)
                stack.append((nxt, iter(adj[nxt])))
    rev: dict[str, list[str]] = {name: [] for name in funcs}
    for caller, callees in adj.items():
        for c in callees:
            rev[c].append(caller)
    assigned: set[str] = set()
    for start in reversed(order):
        if start in assigned:
            continue
        comp: list[str] = []
        stack2 = [start]
        assigned.add(start)
        while stack2:
            node = stack2.pop()
            comp.append(node)
            for pred in rev[node]:
                if pred not in assigned:
                    assigned.add(pred)
                    stack2.append(pred)
        cyclic = len(comp) > 1 or (len(comp) == 1 and comp[0] in adj[comp[0]])
        if cyclic:
            desc = ", ".join(sorted(comp))
            for node in comp:
                funcs[node]["_reasons"].append(f"recursion cycle: {desc}")

    # Propagate unknown status from callees to callers.
    changed = True
    while changed:
        changed = False
        for caller in funcs:
            if funcs[caller]["_reasons"]:
                continue
            for c in adj[caller]:
                if funcs[c]["_reasons"]:
                    funcs[caller]["_reasons"].append(f"calls unknown function {c}")
                    changed = True
                    break

    for f in funcs.values():
        f["unknown"] = bool(f["_reasons"])
        f["reason"] = "; ".join(f["_reasons"]) if f["_reasons"] else None

    known = [name for name in funcs if not funcs[name]["unknown"]]
    # Topological order of the known DAG, then weighted longest path.
    indeg = {name: 0 for name in known}
    for caller in known:
        for c in adj[caller]:
            if c in indeg:
                indeg[c] += 1
    queue = [name for name in known if indeg[name] == 0]
    topo: list[str] = []
    while queue:
        node = queue.pop(0)
        topo.append(node)
        for c in adj[node]:
            if c in indeg:
                indeg[c] -= 1
                if indeg[c] == 0:
                    queue.append(c)
    best: dict[str, tuple[int, list[str]]] = {}
    for node in reversed(topo):
        b_bytes = funcs[node]["staticBytes"]
        b_path = [node]
        for c in adj[node]:
            if c not in best:
                continue
            cb, cp = best[c]
            cand_bytes = funcs[node]["staticBytes"] + cb
            cand_path = [node] + cp
            if cand_bytes > b_bytes or (cand_bytes == b_bytes and cand_path < b_path):
                b_bytes, b_path = cand_bytes, cand_path
        best[node] = (b_bytes, b_path)

    functions: list[dict[str, Any]] = []
    for name, f in funcs.items():
        out = {
            "function": name,
            "file": f["file"],
            "line": f["line"],
            "column": f["column"],
            "staticBytes": f["staticBytes"],
            "qualifier": f["qualifier"],
            "dynamic": f["dynamic"],
            "boundedDynamic": f["boundedDynamic"],
            "classification": "unknown" if f["unknown"] else "bounded",
            "reason": f["reason"],
            "callees": f["callees"],
            "indirectCalls": f["indirectCalls"],
            "chainBytes": best[name][0] if name in best else None,
            "callChain": best[name][1] if name in best else None,
        }
        functions.append(out)

    unknown_entries = [
        {"function": name, "reason": funcs[name]["reason"]}
        for name in funcs if funcs[name]["unknown"]
    ]
    reasons: list[str] = []
    for u in unknown_entries:
        msg = f"{u['function']}: {u['reason']}"
        if msg not in reasons:
            reasons.append(msg)
    rooted = [
        name for name in funcs
        if not any(name in adj[caller] for caller in funcs)
    ]
    if best:
        top_name = sorted(best, key=lambda n: (-best[n][0], best[n][1]))[0]
        known_bytes, known_path = best[top_name]
    else:
        known_bytes, known_path = None, []
    if has_callgraph and not unknown_entries:
        call_chain: dict[str, Any] = {
            "classification": "bounded",
            "maxCallChainBytes": known_bytes,
            "maxCallChain": known_path,
            "knownMaxCallChainBytes": known_bytes,
            "knownMaxCallChain": known_path,
            "reasons": [],
        }
    else:
        if not has_callgraph:
            reasons.insert(0, "no callgraph (.ci) provided; call chain cannot be computed")
        call_chain = {
            "classification": "unknown",
            "maxCallChainBytes": None,
            "maxCallChain": [],
            "knownMaxCallChainBytes": known_bytes,
            "knownMaxCallChain": known_path,
            "reasons": reasons,
        }
    return {
        "tool": "goosy-memreport-native",
        "suFiles": su_files,
        "ciFiles": ci_files,
        "hasCallgraph": has_callgraph,
        "functions": functions,
        "roots": rooted,
        "unknownFunctions": unknown_entries,
        "callChain": call_chain,
    }


def build_native_estimate(native: dict[str, Any], native_plan: dict[str, Any]) -> dict[str, Any]:
    chain = native.get("callChain", {})
    reasons: list[str] = []
    terms: dict[str, dict[str, Any]] = {}
    chain_bounded = chain.get("classification") == "bounded" and _is_int(chain.get("maxCallChainBytes"))
    terms["maxCallChainBytes"] = {
        "value": chain.get("maxCallChainBytes") if chain_bounded else None,
        "origin": "derived",
    }
    if not chain_bounded:
        reasons.extend(chain.get("reasons", []) or ["native call chain is unknown"])
    for term in NATIVE_TERMS:
        item = native_plan.get(term)
        if item is None:
            terms[term] = {"value": None, "origin": "unset"}
            reasons.append(
                f"missing budget native.{term} (value and measured|assumed|derived origin required)"
            )
        else:
            terms[term] = {"value": item["value"], "origin": item["origin"]}
    all_present = all(terms[t]["value"] is not None for t in terms)
    if chain_bounded and all_present:
        total = sum(int(terms[t]["value"]) for t in terms)
        classification = "bounded"
    else:
        total = None
        classification = "unknown"
    return {
        "classification": classification,
        "maxCallChainBytes": terms["maxCallChainBytes"]["value"],
        "terms": terms,
        "totalBytes": total,
        "formula": "maxCallChainBytes + isrNestedBytes + romUnresolvedBytes + safetyMarginBytes",
        "reasons": reasons,
    }


def compile_native_sources(
    sources: list[str], cc: str, cc_args: list[str], workdir: str
) -> tuple[list[str], list[str]]:
    su_paths: list[str] = []
    ci_paths: list[str] = []
    for idx, src in enumerate(sources):
        if not Path(src).exists():
            raise ToolError(f"C source not found: {src}")
        obj = str(Path(workdir) / f"native_{idx}.o")
        base = [cc] + list(cc_args) + ["-fstack-usage", "-fcallgraph-info=su", "-c", src, "-o", obj]
        p = run_cmd(base)
        if p.returncode != 0 and any(
            msg in p.stderr.lower()
            for msg in ("unknown argument", "unrecognized", "not supported", "invalid argument")
        ):
            base = [cc] + list(cc_args) + ["-fstack-usage", "-c", src, "-o", obj]
            p = run_cmd(base)
        if p.returncode != 0:
            raise ToolError(f"native C compile failed (exit {p.returncode}):\n{p.stderr.strip()}")
        stem = Path(obj).with_suffix("")
        su_file = Path(str(stem) + ".su")
        if not su_file.exists():
            alt = Path(obj).with_suffix(".su")
            if alt.exists():
                su_file = alt
        if not su_file.exists():
            raise ToolError(f"compiler produced no .su file for {src}")
        su_paths.append(str(su_file))
        ci_file = Path(str(stem) + ".ci")
        if not ci_file.exists():
            alt = Path(obj).with_suffix(".ci")
            if alt.exists():
                ci_file = alt
        if ci_file.exists():
            ci_paths.append(str(ci_file))
    return su_paths, ci_paths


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
    static: dict[str, Any] | None,
    observed: dict[str, Any] | None,
    *,
    native: dict[str, Any] | None = None,
    require_static_data_limit: bool = False,
) -> tuple[list[dict[str, Any]], str]:
    """Builds the budget checks. Returns (checks, 'pass'|'fail')."""
    checks: list[dict[str, Any]] = []

    def add(item: str, ok: bool, **fields: Any) -> None:
        c: dict[str, Any] = {"item": item, "status": "pass" if ok else "fail"}
        c.update(fields)
        checks.append(c)

    limits = plan["limits"]

    if static is not None:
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

        # Static slot budgets and M5.5 assigned-capacity checks.
        for sname, spec in plan["slots"].items():
            max_bytes = spec["maxBytes"]
            assigned = spec.get("assignedCapacityBytes")
            prog = find_program(static, sname)
            hw, peak = observed_for_program(static, observed, sname)
            if prog is None:
                add(
                    f"slots.{sname}.maxBytes",
                    False,
                    proven=None,
                    provenBoundBytes=None,
                    assignedCapacityBytes=assigned,
                    observedHighWaterBytes=hw,
                    observedPeakBytes=peak,
                    limit=max_bytes,
                    detail="slot not found in static report",
                )
                continue
            cls = prog.get("classification")
            bound = prog.get("boundBytes")
            bound_present = cls == "bounded" and _is_int(bound)
            proven = bound if bound_present else None
            add(
                f"slots.{sname}.maxBytes",
                bound_present and int(bound) <= max_bytes,
                proven=proven,
                provenBoundBytes=proven,
                assignedCapacityBytes=assigned,
                observedHighWaterBytes=hw,
                observedPeakBytes=peak,
                limit=max_bytes,
                classification=cls,
                detail=None if bound_present else "budget slot requires a statically bounded program",
            )

            if "assignedCapacityBytes" in spec:
                override = spec.get("allowTruncatedCapacity") is True
                override_reason = spec.get("truncatedCapacityReason")
                if not bound_present:
                    add(
                        f"slots.{sname}.assignedCapacityBytes",
                        False,
                        provenBoundBytes=None,
                        assignedCapacityBytes=assigned,
                        classification=cls,
                        risk="truncated-capacity" if _is_int(assigned) else None,
                        override=override,
                        overrideReason=override_reason,
                        detail=(
                            f"static classification is {cls}; cannot prove assigned capacity "
                            f"{assigned} is sufficient"
                        ),
                    )
                elif assigned < int(bound):
                    risk_detail = (
                        f"assignedCapacityBytes {assigned} < provenBoundBytes {bound}: "
                        "truncated-capacity risk"
                    )
                    if override:
                        add(
                            f"slots.{sname}.assignedCapacityBytes",
                            True,
                            provenBoundBytes=int(bound),
                            assignedCapacityBytes=assigned,
                            classification=cls,
                            risk="truncated-capacity",
                            override=True,
                            overrideReason=override_reason,
                            detail=(
                                f"{risk_detail}; accepted by explicit opt-in override "
                                f"(reason: {override_reason})"
                            ),
                        )
                    else:
                        add(
                            f"slots.{sname}.assignedCapacityBytes",
                            False,
                            provenBoundBytes=int(bound),
                            assignedCapacityBytes=assigned,
                            classification=cls,
                            risk="truncated-capacity",
                            override=False,
                            overrideReason=None,
                            detail=(
                                f"{risk_detail}; set allowTruncatedCapacity=true with "
                                "truncatedCapacityReason to opt in"
                            ),
                        )
                else:
                    add(
                        f"slots.{sname}.assignedCapacityBytes",
                        True,
                        provenBoundBytes=int(bound),
                        assignedCapacityBytes=assigned,
                        classification=cls,
                        risk=None,
                        override=override,
                        overrideReason=override_reason,
                        detail=None,
                    )

        # Data stack limit: static proof if bounded; run mode also checks observed peak.
        if "dataStackBytes" in limits:
            limit = limits["dataStackBytes"]
            tot_cls = static.get("total", {}).get("classification")
            tot_bound = static.get("total", {}).get("boundBytes")
            observed_peak: int | None = None
            observed_hw: int | None = None
            if observed is not None:
                peaks = [
                    r.get("programPeakLiveMemoryBytes")
                    for r in observed.get("threads", [])
                    if _is_int(r.get("programPeakLiveMemoryBytes"))
                ]
                if peaks and len(peaks) == len(observed.get("threads", [])):
                    observed_peak = max(peaks)
                hws = [
                    rg.get("regionHighWatermarkBytes")
                    for r in observed.get("threads", [])
                    for rg in r.get("regions", [])
                    if _is_int(rg.get("regionHighWatermarkBytes"))
                ]
                if hws:
                    observed_hw = max(hws)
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
                provenBoundBytes=proven,
                assignedCapacityBytes=None,
                staticClassification=tot_cls,
                observedPeak=observed_peak,
                observedPeakBytes=observed_peak,
                observedHighWaterBytes=observed_hw,
                limit=limit,
                detail="; ".join(detail_parts) if detail_parts else None,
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
                    add("observed.bounds.total", True, proven=tbound, provenBoundBytes=tbound)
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

    # Native C stack is kept separate from data-stack proven bounds.
    if native is not None:
        estimate = build_native_estimate(native, plan["native"])
        chain = native.get("callChain", {})
        chain_ok = chain.get("classification") == "bounded"
        add(
            "native.callChain",
            chain_ok,
            classification=chain.get("classification"),
            maxCallChainBytes=chain.get("maxCallChainBytes"),
            maxCallChain=chain.get("maxCallChain"),
            knownMaxCallChainBytes=chain.get("knownMaxCallChainBytes"),
            reasons=chain.get("reasons", []),
            detail=None if chain_ok else "; ".join(chain.get("reasons", [])) or "native call chain is unknown",
        )
        if "nativeStackBytes" in limits:
            limit = limits["nativeStackBytes"]
            if estimate["classification"] == "bounded" and _is_int(estimate["totalBytes"]):
                total = estimate["totalBytes"]
                add(
                    "limits.nativeStackBytes",
                    total <= limit,
                    classification="bounded",
                    nativeEstimateBytes=total,
                    terms=estimate["terms"],
                    origins={k: v["origin"] for k, v in estimate["terms"].items()},
                    limit=limit,
                    detail=None if total <= limit else f"native stack estimate {total} exceeds limit {limit}",
                )
            else:
                add(
                    "limits.nativeStackBytes",
                    False,
                    classification="unknown",
                    nativeEstimateBytes=None,
                    terms=estimate["terms"],
                    origins={k: v["origin"] for k, v in estimate["terms"].items()},
                    limit=limit,
                    detail="native stack estimate is unknown: " + "; ".join(estimate["reasons"]),
                )
    elif static is not None and "nativeStackBytes" in limits:
        add(
            "limits.nativeStackBytes",
            False,
            proven=None,
            limit=limits["nativeStackBytes"],
            detail="native C stack (SU) analysis is not implemented in memreport v1; cannot verify",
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


def observed_for_program(
    static: dict[str, Any] | None,
    observed: dict[str, Any] | None,
    name: str,
) -> tuple[int | None, int | None]:
    """Return (observedHighWaterBytes, observedPeakBytes) for a budget slot."""
    if static is None or observed is None:
        return None, None
    recs: list[dict[str, Any]] = []
    if name == "main":
        recs = [r for r in observed.get("threads", []) if r.get("thread") == "main"]
    elif name.startswith("worker:"):
        target = find_program(static, name)
        if target is not None:
            for r in observed.get("threads", []):
                if r.get("thread") == "main":
                    continue
                if _match_worker(static, r) is target:
                    recs.append(r)
    peaks = [
        r.get("programPeakLiveMemoryBytes")
        for r in recs
        if _is_int(r.get("programPeakLiveMemoryBytes"))
    ]
    hws = [
        rg.get("regionHighWatermarkBytes")
        for r in recs
        for rg in r.get("regions", [])
        if _is_int(rg.get("regionHighWatermarkBytes"))
    ]
    return (max(hws) if hws else None, max(peaks) if peaks else None)


def build_summary(
    static: dict[str, Any] | None,
    observed: dict[str, Any] | None,
    plan: dict[str, Any],
    native: dict[str, Any] | None,
) -> dict[str, Any]:
    slots: dict[str, Any] = {}
    data_stack: dict[str, Any] = {
        "classification": None,
        "provenBoundBytes": None,
        "assignedCapacityBytes": None,
        "observedHighWaterBytes": None,
        "observedPeakBytes": None,
    }
    if static is not None:
        total = static.get("total", {})
        tot_cls = total.get("classification")
        tot_bound = total.get("boundBytes")
        peaks = [
            r.get("programPeakLiveMemoryBytes")
            for r in (observed or {}).get("threads", [])
            if _is_int(r.get("programPeakLiveMemoryBytes"))
        ]
        hws = [
            rg.get("regionHighWatermarkBytes")
            for r in (observed or {}).get("threads", [])
            for rg in r.get("regions", [])
            if _is_int(rg.get("regionHighWatermarkBytes"))
        ]
        data_stack = {
            "classification": tot_cls,
            "provenBoundBytes": tot_bound if tot_cls == "bounded" and _is_int(tot_bound) else None,
            "assignedCapacityBytes": None,
            "observedHighWaterBytes": max(hws) if hws else None,
            "observedPeakBytes": max(peaks) if peaks else None,
        }
        for name, prog in program_records(static):
            cls = prog.get("classification")
            bound = prog.get("boundBytes")
            hw, peak = observed_for_program(static, observed, name)
            spec = plan["slots"].get(name, {})
            slots[name] = {
                "classification": cls,
                "provenBoundBytes": bound if cls == "bounded" and _is_int(bound) else None,
                "assignedCapacityBytes": spec.get("assignedCapacityBytes"),
                "observedHighWaterBytes": hw,
                "observedPeakBytes": peak,
            }
    native_summary: dict[str, Any] | None = None
    if native is not None:
        estimate = native.get("estimate") or {}
        native_summary = {
            "classification": estimate.get("classification"),
            "estimateBytes": estimate.get("totalBytes"),
            "terms": estimate.get("terms", {}),
            "note": (
                "native C stack estimate, kept separate from data-stack provenBoundBytes; "
                "observed high-water/peak does not apply to native C frames"
            ),
        }
    return {
        "semantics": {
            "provenBoundBytes": "static compiler proof; null when not statically bounded",
            "assignedCapacityBytes": "capacity explicitly assigned by budget-plan.json; never a proof",
            "observedHighWaterBytes": "max per-region runtime high-watermark across runs; observation, not a proof",
            "observedPeakBytes": "max programPeakLiveMemoryBytes across runs; observation, not a proof",
        },
        "dataStack": data_stack,
        "slots": slots,
        "native": native_summary,
    }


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
        "native": None,
        "observed": None,
        "budget": {"plan": plan, "checks": checks},
        "result": result,
        "summary": build_summary(static, None, plan, None),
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
        "native": None,
        "observed": observed,
        "budget": {"plan": plan, "checks": checks},
        "result": result,
        "summary": build_summary(static, observed, plan, None),
    }
    write_report(report, args.out)
    return EXIT_PASS if result == "pass" else EXIT_GATE


def cmd_native(args: argparse.Namespace) -> int:
    if not args.su and not args.c_src:
        raise UsageError("native requires at least one --su file/directory or --c-src file")
    if args.budget:
        plan = load_budget(args.budget)
    else:
        plan = {
            "version": 1,
            "profile": None,
            "limits": {},
            "slots": {},
            "native": {},
        }
    with tempfile.TemporaryDirectory(prefix="memreport-native-") as td:
        su_paths = _collect_artifacts(args.su, ".su", "stack-usage")
        ci_paths = _collect_artifacts(args.ci, ".ci", "callgraph")
        if args.c_src:
            cc = args.cc or os.environ.get("CC") or "cc"
            compiled_su, compiled_ci = compile_native_sources(
                list(args.c_src), cc, list(args.cc_args), td
            )
            su_paths.extend(compiled_su)
            ci_paths.extend(compiled_ci)
        entries, su_files = parse_su_files(su_paths)
        ci_graph, ci_files = parse_ci_files(ci_paths)
        native = analyze_native(entries, ci_graph, bool(ci_files), su_files, ci_files)
        native["estimate"] = build_native_estimate(native, plan["native"])
        checks, result = check_budget(plan, None, None, native=native)
    report = {
        "version": 1,
        "tool": "goosy-memreport",
        "mode": "native",
        "buildId": None,
        "source": None,
        "static": None,
        "native": native,
        "observed": None,
        "budget": {"plan": plan, "checks": checks},
        "result": result,
        "summary": build_summary(None, None, plan, native),
    }
    write_report(report, args.out)
    return EXIT_PASS if result == "pass" else EXIT_GATE


def validate_report(report: Any) -> None:
    if not isinstance(report, dict):
        raise ToolError("report: top level must be an object")
    if report.get("version") != 1:
        raise ToolError("report: version must be 1")
    static = report.get("static")
    native = report.get("native")
    if static is None and native is None:
        raise ToolError("report: must contain a static section or a native section")
    if static is not None:
        if not isinstance(report.get("buildId"), str) or not report["buildId"]:
            raise ToolError("report: missing buildId")
        if not isinstance(static, dict) or static.get("version") != 2:
            raise ToolError("report: missing schema v2 static section")
        for key in ("main", "workers", "total", "concurrency"):
            if key not in static:
                raise ToolError(f"report: static section missing {key}")
    else:
        if not isinstance(native, dict):
            raise ToolError("report: native section must be an object")
    if native is not None:
        if not isinstance(native, dict) or not isinstance(native.get("functions"), list) \
                or not isinstance(native.get("callChain"), dict):
            raise ToolError("report: malformed native section")
    observed = report.get("observed")
    if observed is not None:
        if not isinstance(observed, dict) or not isinstance(observed.get("threads"), list):
            raise ToolError("report: observed must be null or hold a threads array")
        for rec in observed["threads"]:
            if not isinstance(rec, dict) or not isinstance(rec.get("regions"), list):
                raise ToolError("report: malformed observed thread record")
            if rec.get("buildId") != report.get("buildId"):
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
    static = report.get("static")
    native = report.get("native")
    if static is not None and report.get("buildId") != static.get("buildId"):
        raise ToolError("report: top-level buildId does not match static.buildId")
    if native is not None:
        native = dict(native)
        native["estimate"] = build_native_estimate(native, plan["native"])
    observed = report.get("observed")
    checks, result = check_budget(
        plan,
        static,
        observed,
        native=native,
        require_static_data_limit=(static is not None and observed is None),
    )
    out_report = dict(report)
    out_report["mode"] = "check"
    out_report["native"] = native if native is not None else report.get("native")
    out_report["budget"] = {"plan": plan, "checks": checks}
    out_report["result"] = result
    out_report["summary"] = build_summary(static, observed, plan, native)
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

    np = sub.add_parser(
        "native",
        help="analyze native C stack .su (and optional .ci callgraph) separately from data stacks",
    )
    np.add_argument("--su", "--stack-usage", action="append", default=[], dest="su",
                    help="Clang/GCC -fstack-usage .su file or directory (repeatable)")
    np.add_argument("--ci", "--callgraph", action="append", default=[], dest="ci",
                    help="optional callgraph .ci file or directory (repeatable)")
    np.add_argument("--c-src", action="append", default=[], dest="c_src",
                    help="optional C source to compile with -fstack-usage (repeatable)")
    np.add_argument("--cc", default=None, help="C compiler for --c-src (default $CC or cc)")
    np.add_argument("--cc-arg", action="append", default=[], dest="cc_args",
                    help="extra C compiler argument for --c-src (repeatable)")
    np.add_argument("--budget", default=None)
    np.add_argument("--out")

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
        if args.cmd == "native":
            return cmd_native(args)
        raise UsageError(f"unknown command {args.cmd}")
    except UsageError as e:
        eprint(f"memreport: usage error: {e}")
        return EXIT_USAGE
    except ToolError as e:
        eprint(f"memreport: error: {e}")
        return EXIT_ERROR


if __name__ == "__main__":
    sys.exit(main())
