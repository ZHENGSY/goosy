#!/usr/bin/env python3
"""capaudit — external capability-surface snapshot/diff library and CLI.

Reads `goosy check --claims-json` output and extracts a normalized capability
surface per function: expanded uses, provides, capability calls and redirects.
This is a tool/library-level realization of the planned audit-baseline idea;
it requires no compiler changes and no new Goosy syntax.

Usage:
  python3 tools/capaudit.py snapshot report.json [--out surface.json]
  python3 tools/capaudit.py diff before.json after.json [--json]
  python3 tools/capaudit.py snapshot -        # read report from stdin
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path
from typing import Any, Dict, Iterable, List


def load_report(path: str) -> Dict[str, Any]:
    if path == "-":
        return json.load(sys.stdin)
    return json.loads(Path(path).read_text(encoding="utf-8"))


def _fn_key(fn: Dict[str, Any]) -> str:
    name = str(fn.get("name", ""))
    params = [str(p) for p in fn.get("params", [])]
    return f"{name}({', '.join(params)})" if params else name


def _sorted_unique(items: Iterable[Any]) -> List[Any]:
    seen = set()
    out = []
    for item in items:
        key = json.dumps(item, sort_keys=True)
        if key not in seen:
            seen.add(key)
            out.append(item)
    return sorted(out, key=lambda x: json.dumps(x, sort_keys=True))


def capability_surface(report: Dict[str, Any]) -> Dict[str, Any]:
    """Return a stable, normalized capability surface for a claims report."""
    functions: Dict[str, Any] = {}
    for fn in report.get("functions", []):
        key = _fn_key(fn)
        provides = _sorted_unique(
            {"cap": str(p.get("cap", "")), "impl": str(p.get("impl", ""))}
            for p in fn.get("provides", [])
        )
        calls = _sorted_unique(
            {
                "callee": str(c.get("callee", "")),
                "cap": str(c.get("cap", "")),
                "via": str(c.get("via", "")),
                "line": int(c.get("line", 0)),
            }
            for c in fn.get("capabilityCalls", [])
        )
        redirects = _sorted_unique(
            {
                "cap": str(c.get("cap", "")),
                "impl": str(c.get("impl", "")),
                "op": str(c.get("op", "")),
                "line": int(c.get("line", 0)),
            }
            for c in fn.get("capabilityRedirects", [])
        )
        entry = {
            "uses": _sorted_unique(str(u) for u in fn.get("uses", [])),
            "provides": provides,
            "capabilityCalls": calls,
            "capabilityRedirects": redirects,
        }
        declared = fn.get("usesDeclared")
        if declared:
            entry["usesDeclared"] = _sorted_unique(str(u) for u in declared)
        functions[key] = entry
    return {"functions": functions}


def diff_surfaces(before: Dict[str, Any], after: Dict[str, Any]) -> Dict[str, Any]:
    """Compare two surfaces returned by capability_surface."""
    bf = before.get("functions", {})
    af = after.get("functions", {})
    result: Dict[str, Any] = {"addedFunctions": [], "removedFunctions": [], "functions": {}}
    result["addedFunctions"] = sorted(set(af) - set(bf))
    result["removedFunctions"] = sorted(set(bf) - set(af))
    for name in sorted(set(bf) & set(af)):
        b, a = bf[name], af[name]
        entry = {}
        for field in ("uses", "usesDeclared", "provides", "capabilityCalls", "capabilityRedirects"):
            old = b.get(field, [])
            new = a.get(field, [])
            old_keys = {json.dumps(x, sort_keys=True): x for x in old}
            new_keys = {json.dumps(x, sort_keys=True): x for x in new}
            added = [new_keys[k] for k in sorted(set(new_keys) - set(old_keys))]
            removed = [old_keys[k] for k in sorted(set(old_keys) - set(new_keys))]
            if added or removed:
                entry[field] = {"added": added, "removed": removed}
        if entry:
            result["functions"][name] = entry
    return result


def format_diff(diff: Dict[str, Any]) -> str:
    lines = ["Capability audit diff"]
    for name in diff.get("addedFunctions", []):
        lines += [f"  Added function: {name}"]
    for name in diff.get("removedFunctions", []):
        lines += [f"  Removed function: {name}"]
    for name, changes in diff.get("functions", {}).items():
        lines.append(f"\n{name}:")
        for field, delta in changes.items():
            if delta.get("added"):
                lines.append(f"  Added {field}:")
                for item in delta["added"]:
                    lines.append(f"    + {json.dumps(item, sort_keys=True)}")
            if delta.get("removed"):
                lines.append(f"  Removed {field}:")
                for item in delta["removed"]:
                    lines.append(f"    - {json.dumps(item, sort_keys=True)}")
    if len(lines) == 1:
        lines.append("  (no capability surface changes)")
    return "\n".join(lines) + "\n"


def main(argv: List[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    snap = sub.add_parser("snapshot", help="emit the normalized capability surface")
    snap.add_argument("report")
    snap.add_argument("--out")
    df = sub.add_parser("diff", help="compare two claims JSON reports")
    df.add_argument("before")
    df.add_argument("after")
    df.add_argument("--json", action="store_true", help="emit diff as JSON")
    args = ap.parse_args(argv)
    if args.cmd == "snapshot":
        surface = capability_surface(load_report(args.report))
        text = json.dumps(surface, indent=2, sort_keys=True) + "\n"
        if args.out:
            Path(args.out).write_text(text, encoding="utf-8")
        else:
            sys.stdout.write(text)
        return 0
    diff = diff_surfaces(capability_surface(load_report(args.before)),
                         capability_surface(load_report(args.after)))
    if args.json:
        sys.stdout.write(json.dumps(diff, indent=2, sort_keys=True) + "\n")
    else:
        sys.stdout.write(format_diff(diff))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
