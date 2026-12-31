#!/usr/bin/env python3
"""capaudit — external capability-surface, graph, provenance and audit CLI.

Reads `goosy check --claims-json` output. It is a library/tool-level
realization of capability graph/provenance/audit-baseline ideas over the
existing compiler report: no compiler syntax change and no runtime capability
representation are required.

Commands:
  snapshot report.json [--out surface.json]
  diff before.json after.json [--json]
  graph report.json [--json|--dot]
  unused report.json [--json]
  explain report.json function [--json]
  interface-hash report.json [--json]
  snapshot -                            # read report from stdin
"""

from __future__ import annotations

import argparse
import hashlib
import json
import sys
from collections import defaultdict
from pathlib import Path
from typing import Any, Dict, Iterable, List, Optional, Set, Tuple


def load_report(path: str) -> Dict[str, Any]:
    if path == "-":
        return json.load(sys.stdin)
    return json.loads(Path(path).read_text(encoding="utf-8"))


def _fn_key(fn: Dict[str, Any]) -> str:
    name = str(fn.get("name", ""))
    params = [str(p) for p in fn.get("params", [])]
    return f"{name}({', '.join(params)})" if params else name


def _fn_base_name(fn: Dict[str, Any]) -> str:
    return str(fn.get("name", ""))


def _sorted_unique(items: Iterable[Any]) -> List[Any]:
    seen = set()
    out = []
    for item in items:
        key = json.dumps(item, sort_keys=True)
        if key not in seen:
            seen.add(key)
            out.append(item)
    return sorted(out, key=lambda x: json.dumps(x, sort_keys=True))


def _provides(fn: Dict[str, Any]) -> List[Dict[str, str]]:
    return _sorted_unique(
        {"cap": str(p.get("cap", "")), "impl": str(p.get("impl", ""))}
        for p in fn.get("provides", [])
    )


def _calls(fn: Dict[str, Any]) -> List[Dict[str, Any]]:
    return _sorted_unique(
        {
            "callee": str(c.get("callee", "")),
            "cap": str(c.get("cap", "")),
            "via": str(c.get("via", "")),
            "line": int(c.get("line", 0)),
        }
        for c in fn.get("capabilityCalls", [])
    )


def _redirects(fn: Dict[str, Any]) -> List[Dict[str, Any]]:
    return _sorted_unique(
        {
            "cap": str(c.get("cap", "")),
            "impl": str(c.get("impl", "")),
            "op": str(c.get("op", "")),
            "line": int(c.get("line", 0)),
        }
        for c in fn.get("capabilityRedirects", [])
    )


def capability_names(report: Dict[str, Any]) -> Set[str]:
    names = {str(c.get("name", "")) for c in report.get("capabilities", [])}
    names.discard("")
    if names:
        return names
    # Older reports without a capabilities catalog: infer from uses.
    for fn in report.get("functions", []):
        for u in fn.get("uses", []):
            names.add(str(u))
    return names


def _as_surface(obj: Dict[str, Any]) -> Dict[str, Any]:
    if isinstance(obj.get("functions"), dict):
        return obj
    return capability_surface(obj)


def capability_surface(report: Dict[str, Any]) -> Dict[str, Any]:
    """Return a stable, normalized capability surface for a claims report."""
    functions: Dict[str, Any] = {}
    modules: Dict[str, Any] = defaultdict(
        lambda: {
            "uses": set(),
            "provides": set(),
            "capabilityCalls": set(),
            "capabilityRedirects": set(),
        }
    )
    for fn in report.get("functions", []):
        key = _fn_key(fn)
        provides = _provides(fn)
        calls = _calls(fn)
        redirects = _redirects(fn)
        uses = _sorted_unique(str(u) for u in fn.get("uses", []))
        entry: Dict[str, Any] = {
            "uses": uses,
            "provides": provides,
            "capabilityCalls": calls,
            "capabilityRedirects": redirects,
        }
        declared = fn.get("usesDeclared")
        if declared:
            entry["usesDeclared"] = _sorted_unique(str(u) for u in declared)
        functions[key] = entry
        mod = str(fn.get("file", ""))
        if mod:
            m = modules[mod]
            m["uses"].update(uses)
            m["provides"].update(json.dumps(x, sort_keys=True) for x in provides)
            m["capabilityCalls"].update(json.dumps(x, sort_keys=True) for x in calls)
            m["capabilityRedirects"].update(json.dumps(x, sort_keys=True) for x in redirects)
    normalized_modules = {}
    for mod in sorted(modules):
        m = modules[mod]
        normalized_modules[mod] = {
            k: sorted(v) for k, v in m.items()
        }
    return {
        "functions": functions,
        "modules": normalized_modules,
        "capabilities": report.get("capabilities", []),
    }


def diff_surfaces(before: Dict[str, Any], after: Dict[str, Any]) -> Dict[str, Any]:
    """Compare two surfaces returned by capability_surface."""
    bf = before.get("functions", {})
    af = after.get("functions", {})
    result: Dict[str, Any] = {
        "addedFunctions": [],
        "removedFunctions": [],
        "functions": {},
        "modules": {},
        "interfaceChanges": {},
    }
    result["addedFunctions"] = sorted(set(af) - set(bf))
    result["removedFunctions"] = sorted(set(bf) - set(af))
    fields = ("uses", "usesDeclared", "provides", "capabilityCalls", "capabilityRedirects")
    for name in sorted(set(bf) & set(af)):
        b, a = bf[name], af[name]
        entry = {}
        for field in fields:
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
    bm = before.get("modules", {})
    am = after.get("modules", {})
    for mod in sorted(set(bm) | set(am)):
        b = bm.get(mod, {})
        a = am.get(mod, {})
        entry = {}
        for field in fields[:4]:
            old = set(b.get(field, []))
            new = set(a.get(field, []))
            if old != new:
                entry[field] = {"added": sorted(new - old), "removed": sorted(old - new)}
        if entry:
            result["modules"][mod] = entry
    bh = interface_hashes(before)
    ah = interface_hashes(after)
    for name in sorted(set(bh) | set(ah)):
        if bh.get(name) != ah.get(name):
            result["interfaceChanges"][name] = {
                "before": bh.get(name),
                "after": ah.get(name),
            }
    return result


def format_diff(diff: Dict[str, Any]) -> str:
    lines = ["Capability audit diff"]
    for name in diff.get("addedFunctions", []):
        lines.append(f"  Added function: {name}")
    for name in diff.get("removedFunctions", []):
        lines.append(f"  Removed function: {name}")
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
    for mod, changes in diff.get("modules", {}).items():
        lines.append(f"\nmodule {mod}:")
        for field, delta in changes.items():
            if delta.get("added"):
                lines.append(f"  Added {field}:")
                for item in delta["added"]:
                    lines.append(f"    + {item}")
            if delta.get("removed"):
                lines.append(f"  Removed {field}:")
                for item in delta["removed"]:
                    lines.append(f"    - {item}")
    if diff.get("interfaceChanges"):
        lines.append("\nInterface changes:")
        for name, ch in diff["interfaceChanges"].items():
            lines.append(f"  {name}: {ch.get('before')} -> {ch.get('after')}")
    if len(lines) == 1:
        lines.append("  (no capability surface changes)")
    return "\n".join(lines) + "\n"


def _canonical_capability(c: Dict[str, Any]) -> Dict[str, Any]:
    ops = []
    for op in c.get("operations", []):
        ops.append({
            "name": str(op.get("name", "")),
            "params": [str(x) for x in op.get("params", [])],
            "hasRets": bool(op.get("hasRets", False)),
            "rets": [str(x) for x in op.get("rets", [])],
        })
    return {
        "name": str(c.get("name", "")),
        "kind": str(c.get("kind", "")),
        "members": sorted(str(x) for x in c.get("members", [])),
        "operations": sorted(ops, key=lambda x: json.dumps(x, sort_keys=True)),
    }


def interface_hashes(report_or_surface: Dict[str, Any]) -> Dict[str, str]:
    caps = report_or_surface.get("capabilities", [])
    result: Dict[str, str] = {}
    for c in caps:
        canon = _canonical_capability(c)
        text = json.dumps(canon, sort_keys=True, separators=(",", ":"))
        result[canon["name"]] = hashlib.sha256(text.encode("utf-8")).hexdigest()
    return result


def unused_capabilities(report: Dict[str, Any]) -> List[Dict[str, Any]]:
    known = capability_names(report)
    warnings = []
    for fn in report.get("functions", []):
        key = _fn_key(fn)
        uses = [str(u) for u in fn.get("uses", [])]
        used = {str(c.get("cap", "")) for c in fn.get("capabilityCalls", [])}
        used.update(str(c.get("cap", "")) for c in fn.get("capabilityRedirects", []))
        base = _fn_base_name(fn)
        for u in uses:
            if u not in known:
                continue  # effect parameter or unknown non-capability name
            if u in used:
                continue
            # Calling an operation in the capability's own namespace counts as
            # using that capability even when the call requires an inner
            # implementation capability instead.
            if any(str(c.get("callee", "")).startswith(u + "::")
                   for c in fn.get("capabilityCalls", [])):
                continue
            # A capability namespace's own operation implementation commonly
            # declares its capability for convention; do not flag it alone.
            if base.startswith(u + "::"):
                continue
            warnings.append({
                "function": key,
                "capability": u,
                "message": f"{key} declares capability {u} but has no capability call/redirect using it",
            })
    return warnings


def _find_function(report: Dict[str, Any], query: str) -> Optional[Tuple[str, Dict[str, Any]]]:
    for fn in report.get("functions", []):
        key = _fn_key(fn)
        if key == query or _fn_base_name(fn) == query:
            return key, fn
    for fn in report.get("functions", []):
        key = _fn_key(fn)
        if query in key:
            return key, fn
    return None


def _fn_index(report: Dict[str, Any]) -> Dict[str, Tuple[str, Dict[str, Any]]]:
    index: Dict[str, Tuple[str, Dict[str, Any]]] = {}
    for fn in report.get("functions", []):
        key = _fn_key(fn)
        index[_fn_base_name(fn)] = (key, fn)
        index[key] = (key, fn)
    return index


def _provenance_path(report: Dict[str, Any], start: str, cap: str) -> Optional[List[Dict[str, Any]]]:
    index = _fn_index(report)
    visited: Set[str] = set()

    def dfs(fn_key: str) -> Optional[List[Dict[str, Any]]]:
        if fn_key in visited:
            return None
        visited.add(fn_key)
        item = index.get(fn_key)
        if not item:
            return None
        key, fn = item
        for call in _calls(fn):
            if call.get("cap") == cap:
                return [{"from": key, **call}]
            callee = str(call.get("callee", ""))
            target = index.get(callee)
            if target:
                rest = dfs(target[0])
                if rest is not None:
                    return [{"from": key, **call}] + rest
        return None

    result = dfs(start)
    if result is None:
        item = index.get(start)
        if item and cap in [str(u) for u in item[1].get("uses", [])]:
            return [{"from": start, "cap": cap, "callee": "", "via": "declared", "line": 0}]
    return result


def explain_function(report: Dict[str, Any], query: str) -> Dict[str, Any]:
    found = _find_function(report, query)
    if not found:
        raise SystemExit(f"function not found: {query}")
    key, fn = found
    uses = _sorted_unique(str(u) for u in fn.get("uses", []))
    entry = {
        "function": key,
        "file": fn.get("file", ""),
        "line": int(fn.get("line", 0)),
        "usesDeclared": _sorted_unique(str(u) for u in fn.get("usesDeclared", [])) or uses,
        "usesExpanded": uses,
        "provides": _provides(fn),
        "capabilityCalls": _calls(fn),
        "capabilityRedirects": _redirects(fn),
        "provenance": {},
    }
    for cap in uses:
        entry["provenance"][cap] = _provenance_path(report, key, cap)
    return entry


def format_explain(exp: Dict[str, Any]) -> str:
    lines = [f"Function: {exp['function']} ({exp['file']}:{exp['line']})"]
    lines.append("  Declared uses: " + (", ".join(exp["usesDeclared"]) or "(none)"))
    lines.append("  Expanded uses: " + (", ".join(exp["usesExpanded"]) or "(none)"))
    if exp["provides"]:
        lines.append("  Provides:")
        for p in exp["provides"]:
            lines.append(f"    {p['cap']} -> {p['impl']}")
    if exp["capabilityCalls"]:
        lines.append("  Capability calls:")
        for c in exp["capabilityCalls"]:
            lines.append(f"    {c['callee']} requires {c['cap']} ({c['via']}) at line {c['line']}")
    if exp["capabilityRedirects"]:
        lines.append("  Redirects:")
        for r in exp["capabilityRedirects"]:
            lines.append(f"    {r['cap']}::{r['op']} -> {r['impl']}::{r['op']} at line {r['line']}")
    for cap, path in exp["provenance"].items():
        lines.append(f"  Provenance for {cap}:")
        if not path:
            lines.append("    (no path found)")
        else:
            for step in path:
                callee = step.get("callee") or "(declaration)"
                lines.append(f"    {step['from']} -> {callee} requires {cap} ({step.get('via')}) at line {step.get('line', 0)}")
    return "\n".join(lines) + "\n"


def build_graph(report: Dict[str, Any]) -> Dict[str, Any]:
    index = _fn_index(report)
    nodes: Set[Tuple[str, str]] = set()
    edges: List[Dict[str, str]] = []

    def add_edge(src: str, dst: str, kind: str, label: str = "") -> None:
        e = {"from": src, "to": dst, "kind": kind}
        if label:
            e["label"] = label
        if e not in edges:
            edges.append(e)

    for fn in report.get("functions", []):
        key = _fn_key(fn)
        fn_node = f"fn:{key}"
        nodes.add(("function", key))
        for u in fn.get("uses", []):
            cap = str(u)
            nodes.add(("capability", cap))
            add_edge(fn_node, f"cap:{cap}", "uses")
        for p in _provides(fn):
            cap, impl = p["cap"], p["impl"]
            nodes.add(("capability", cap))
            nodes.add(("implementation", impl))
            add_edge(fn_node, f"cap:{cap}", "provides-binding")
            add_edge(f"cap:{cap}", f"impl:{impl}", "provided-by")
        for c in _calls(fn):
            cap = str(c["cap"])
            nodes.add(("capability", cap))
            add_edge(fn_node, f"cap:{cap}", "capability-call", str(c["callee"]))
            callee = str(c["callee"])
            if callee in index:
                target_key = index[callee][0]
                nodes.add(("function", target_key))
                add_edge(fn_node, f"fn:{target_key}", "calls")
        for r in _redirects(fn):
            cap, impl = r["cap"], r["impl"]
            nodes.add(("capability", cap))
            nodes.add(("implementation", impl))
            add_edge(f"cap:{cap}", f"impl:{impl}", "redirected-to", f"{r['op']}")
    return {
        "nodes": [{"kind": k, "id": i} for k, i in sorted(nodes)],
        "edges": edges,
    }


def _node_id(node: Dict[str, Any]) -> str:
    prefix = {"function": "fn", "capability": "cap", "implementation": "impl"}.get(
        str(node.get("kind", "")), str(node.get("kind", ""))
    )
    return f"{prefix}:{node['id']}"


def format_graph_text(graph: Dict[str, Any]) -> str:
    by_node: Dict[str, List[Dict[str, str]]] = defaultdict(list)
    for e in graph["edges"]:
        by_node[e["from"]].append(e)
    lines = ["Capability graph"]
    for node in graph["nodes"]:
        node_id = _node_id(node)
        outs = by_node.get(node_id, [])
        if not outs:
            continue
        lines.append(f"  {node_id}")
        for e in outs:
            label = f" [{e['label']}]" if e.get("label") else ""
            lines.append(f"    --{e['kind']}--> {e['to']}{label}")
    return "\n".join(lines) + "\n"


def format_graph_dot(graph: Dict[str, Any]) -> str:
    lines = ["digraph capabilities {"]
    for node in graph["nodes"]:
        nid = _node_id(node)
        lines.append(f'  "{nid}" [label="{node["id"]}"];')
    for e in graph["edges"]:
        label = e["kind"] + (f': {e["label"]}' if e.get("label") else "")
        lines.append(f'  "{e["from"]}" -> "{e["to"]}" [label="{label}"];')
    lines.append("}")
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
    gr = sub.add_parser("graph", help="emit the capability/function graph")
    gr.add_argument("report")
    gr.add_argument("--json", action="store_true")
    gr.add_argument("--dot", action="store_true")
    un = sub.add_parser("unused", help="list declared capabilities with no direct capability call/redirect")
    un.add_argument("report")
    un.add_argument("--json", action="store_true")
    ex = sub.add_parser("explain", help="explain a function's capabilities and provenance")
    ex.add_argument("report")
    ex.add_argument("function")
    ex.add_argument("--json", action="store_true")
    ih = sub.add_parser("interface-hash", help="print stable hashes of declared capability interfaces")
    ih.add_argument("report")
    ih.add_argument("--json", action="store_true")
    args = ap.parse_args(argv)

    if args.cmd == "snapshot":
        surface = capability_surface(load_report(args.report))
        text = json.dumps(surface, indent=2, sort_keys=True) + "\n"
        if args.out:
            Path(args.out).write_text(text, encoding="utf-8")
        else:
            sys.stdout.write(text)
        return 0
    if args.cmd == "diff":
        diff = diff_surfaces(_as_surface(load_report(args.before)),
                             _as_surface(load_report(args.after)))
        if args.json:
            sys.stdout.write(json.dumps(diff, indent=2, sort_keys=True) + "\n")
        else:
            sys.stdout.write(format_diff(diff))
        return 0
    if args.cmd == "graph":
        graph = build_graph(load_report(args.report))
        if args.json:
            sys.stdout.write(json.dumps(graph, indent=2, sort_keys=True) + "\n")
        elif args.dot:
            sys.stdout.write(format_graph_dot(graph))
        else:
            sys.stdout.write(format_graph_text(graph))
        return 0
    if args.cmd == "unused":
        warnings = unused_capabilities(load_report(args.report))
        if args.json:
            sys.stdout.write(json.dumps(warnings, indent=2, sort_keys=True) + "\n")
        else:
            if not warnings:
                sys.stdout.write("No unused capabilities found.\n")
            for w in warnings:
                sys.stdout.write(f"warning: {w['message']}\n")
        return 0
    if args.cmd == "explain":
        exp = explain_function(load_report(args.report), args.function)
        if args.json:
            sys.stdout.write(json.dumps(exp, indent=2, sort_keys=True) + "\n")
        else:
            sys.stdout.write(format_explain(exp))
        return 0
    if args.cmd == "interface-hash":
        hashes = interface_hashes(load_report(args.report))
        if args.json:
            sys.stdout.write(json.dumps(hashes, indent=2, sort_keys=True) + "\n")
        else:
            for name in sorted(hashes):
                sys.stdout.write(f"{hashes[name]}  {name}\n")
        return 0
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
