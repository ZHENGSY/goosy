#!/usr/bin/env python3
"""P0.2 HIR Adapter + Semantic Facts transition-acceptance checks.

Runs the compiler's `--hir-json` and existing `--claims-json` on the same
programs and verifies that the HIR adapter extracts the compiler's semantic
decisions without a second semantic implementation:

  * schema and cross-references are valid;
  * every claims-reported function has a matching HIR function with the same
    params, generics, declared/effective uses, provides, capability calls and
    redirects;
  * capability/refinement catalogs and Semantic Facts agree with the HIR view;
  * generic specialization bindings/fn-values have GenericInstantiation facts;
  * FFI metadata, refinements, bundles, contextual bounds and function values
    are represented (covered by test/hir/p0_2_slice.goose).

Usage:
  python3 tools/hir_check.py [--exe build/goosy] [file.goose ...]
"""

from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent

ORIGINS = {
    "SourceDeclaration",
    "NameResolution",
    "GenericInstantiation",
    "CapabilityExpansion",
    "ProvisionResolution",
    "StaticAnalysis",
}
EPISTEMIC = {"Proven", "Assumed", "Unknown"}
VALIDATION = {"NotValidated", "RuntimeValidated", "ExternallyValidated"}


def run(cmd):
    return subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, timeout=120)


def params_text(hir_fn):
    out = []
    for p in hir_fn["params"]:
        if p.get("type"):
            out.append(f"{p['name']}: {p['type']}")
        else:
            out.append(str(p["name"]))
    return out


def cap_key(x):
    return (
        x.get("name"),
        x.get("kind"),
        list(x.get("members", [])),
        [
            (
                op.get("name"),
                list(op.get("params", [])),
                bool(op.get("hasRets")),
                list(op.get("rets", [])),
            )
            for op in x.get("operations", [])
        ],
    )


def check_one(exe: str, source: Path, failures: list[str]) -> None:
    with tempfile.TemporaryDirectory(prefix="goosy_hir_") as td:
        hp = Path(td) / "hir.json"
        cp = Path(td) / "claims.json"
        p = run([exe, "check", "--hir-json", str(source)])
        if p.returncode != 0:
            failures.append(f"{source.name}: --hir-json failed: {p.stdout + p.stderr}")
            return
        hp.write_text(p.stdout, encoding="utf-8")
        p = run([exe, "check", "--claims-json", str(source)])
        if p.returncode != 0:
            failures.append(f"{source.name}: --claims-json failed: {p.stdout + p.stderr}")
            return
        cp.write_text(p.stdout, encoding="utf-8")
        try:
            hir = json.loads(hp.read_text(encoding="utf-8"))
            claims = json.loads(cp.read_text(encoding="utf-8"))
        except Exception as exc:
            failures.append(f"{source.name}: invalid JSON: {exc}")
            return

    if hir.get("schema") != "goosy-hir-v0" or hir.get("schemaVersion") != 1:
        failures.append(f"{source.name}: wrong schema/version")
        return

    def fail(msg):
        failures.append(f"{source.name}: {msg}")

    # Collect IDs and validate facts.
    fn_by_id = {f["id"]: f for f in hir["functions"]}
    cap_ids = {c["id"] for c in hir["capabilities"]}
    ref_ids = {r["id"] for r in hir["refinements"]}
    spec_ids = {s["id"] for s in hir["specializations"]}
    known_ids = set(fn_by_id) | cap_ids | ref_ids | spec_ids
    if len(fn_by_id) != len(hir["functions"]):
        fail("duplicate function IDs")
    fact_ids = set()
    for fact in hir["semanticFacts"]:
        for key in ("id", "subject", "predicate", "object", "origin", "derivation",
                    "scope", "epistemicStatus", "validation"):
            if key not in fact or fact[key] == "":
                fail(f"fact missing {key}: {fact.get('id')}")
        if fact["id"] in fact_ids:
            fail(f"duplicate fact id {fact['id']}")
        fact_ids.add(fact["id"])
        if fact["origin"] not in ORIGINS:
            fail(f"bad fact origin {fact['origin']}")
        if fact["epistemicStatus"] not in EPISTEMIC:
            fail(f"bad epistemicStatus {fact['epistemicStatus']}")
        if fact["validation"] not in VALIDATION:
            fail(f"bad validation {fact['validation']}")
        if fact["subject"] not in known_ids:
            fail(f"fact subject unknown: {fact['subject']}")
        if fact["scope"] not in known_ids:
            fail(f"fact scope unknown: {fact['scope']}")

    facts_by_subject = {}
    for fact in hir["semanticFacts"]:
        facts_by_subject.setdefault(fact["subject"], []).append(fact)

    def subjects_with(predicate, obj=None):
        return {
            f["subject"]
            for f in hir["semanticFacts"]
            if f["predicate"] == predicate and (obj is None or f["object"] == obj)
        }

    # Capability catalog must match claims exactly on semantic fields.
    hcaps = [cap_key(x) for x in hir["capabilities"]]
    ccaps = [cap_key(x) for x in claims.get("capabilities", [])]
    if hcaps != ccaps:
        fail("capability catalog differs from claims")

    # Claims functions must all be present with identical semantic fields.
    h_by_key = {(f["name"], f["file"], f["line"]): f for f in hir["functions"]}
    for cfn in claims.get("functions", []):
        key = (cfn.get("name"), cfn.get("file"), cfn.get("line"))
        hfn = h_by_key.get(key)
        if not hfn:
            fail(f"claims function missing in HIR: {key}")
            continue
        if params_text(hfn) != cfn.get("params", []):
            fail(f"params differ for {key}: {params_text(hfn)} != {cfn.get('params', [])}")
        if [g["name"] for g in hfn["generics"]] != cfn.get("typeParams", []):
            fail(f"typeParams differ for {key}")
        uses = cfn.get("uses", [])
        if [u["name"] for u in hfn["usesEffective"]] != uses:
            fail(f"effective uses differ for {key}")
        declared = cfn.get("usesDeclared", uses)
        if hfn["usesDeclared"] != declared:
            fail(f"declared uses differ for {key}")
        cprov = [{"cap": p["cap"], "impl": p["impl"]} for p in cfn.get("provides", [])]
        hprov = [{"cap": p["cap"], "impl": p["impl"]} for p in hfn["provides"]]
        if hprov != cprov:
            fail(f"provides differ for {key}")
        def norm_calls(items):
            return sorted(
                (x.get("file"), x.get("line"), x.get("callee"), x.get("cap"), x.get("via"))
                for x in items
            )
        if norm_calls(hfn["capabilityCalls"]) != norm_calls(cfn.get("capabilityCalls", [])):
            fail(f"capabilityCalls differ for {key}")
        def norm_redir(items):
            return sorted(
                (x.get("file"), x.get("line"), x.get("cap"), x.get("impl"), x.get("op"))
                for x in items
            )
        if norm_redir(hfn["capabilityRedirects"]) != norm_redir(cfn.get("capabilityRedirects", [])):
            fail(f"capabilityRedirects differ for {key}")
        if bool(hfn["requires"]) != bool(cfn.get("requires")):
            fail(f"requires presence differs for {key}")
        if bool(hfn["ensures"]) != bool(cfn.get("ensures")):
            fail(f"ensures presence differs for {key}")

        # Facts must mirror HIR semantic fields.
        for u in hfn["usesEffective"]:
            if hfn["id"] not in subjects_with("requiresCapability", u["name"]):
                fail(f"missing requiresCapability fact for {key} / {u['name']}")
        for p in hfn["provides"]:
            obj = f"{p['cap']} = {p['impl']}"
            if hfn["id"] not in subjects_with("providesCapability", obj):
                fail(f"missing providesCapability fact for {key} / {obj}")
        for c in hfn["capabilityCalls"]:
            obj = f"{c['callee']} requires {c['cap']} via {c['via']}"
            if hfn["id"] not in subjects_with("callsCapability", obj):
                fail(f"missing callsCapability fact for {key} / {obj}")
        for r in hfn["capabilityRedirects"]:
            obj = f"{r['cap']}::{r['op']} -> {r['impl']}::{r['op']}"
            if hfn["id"] not in subjects_with("redirectsCapability", obj):
                fail(f"missing redirectsCapability fact for {key} / {obj}")

    # Generic specializations: every binding/fn-value has a GenericInstantiation fact.
    for spec in hir["specializations"]:
        sid = spec["id"]
        if spec["function"] not in fn_by_id:
            fail(f"specialization {sid} refers to unknown function")
        for b in spec["bindings"]:
            obj = f"{b['name']} = {b['type']}"
            if sid not in subjects_with("genericBinding", obj):
                fail(f"missing genericBinding fact {sid} / {obj}")
        for v in spec["fnValues"]:
            obj = v["name"] + " = " + ",".join(v["targets"])
            if sid not in subjects_with("genericFnValue", obj):
                fail(f"missing genericFnValue fact {sid} / {obj}")

    # Refinements have source + semantic facts.
    for ref in hir["refinements"]:
        rid = ref["id"]
        if rid not in subjects_with("declaresRefinement", ref["qualifiedName"]):
            fail(f"missing declaresRefinement fact {rid}")
        if ref.get("predicate") and rid not in subjects_with("refinementPredicate", ref["predicate"]):
            fail(f"missing refinementPredicate fact {rid}")

    # P0.2 transition matrix coverage on the dedicated slice fixture.
    if source.name == "p0_2_slice.goose":
        caps_by_name = {c["name"]: c for c in hir["capabilities"]}
        if caps_by_name.get("Io", {}).get("kind") != "bundle" or \
                caps_by_name.get("Io", {}).get("members") != ["Clock", "Fs"]:
            fail("slice: bundle Io expansion not represented")
        if not any(r["qualifiedName"] == "Port" and r["baseType"] == "u32" and r.get("predicate")
                   for r in hir["refinements"]):
            fail("slice: refinement Port not represented")
        fns_by_name = {f["name"]: f for f in hir["functions"]}
        if not fns_by_name.get("apply", {}).get("generic") or \
                not fns_by_name.get("bounded", {}).get("generics"):
            fail("slice: generic functions/bounds not represented")
        if not any("F" in [b["name"] for b in sp["bindings"]] or
                   any(v["name"] == "F" for v in sp["fnValues"])
                   for sp in hir["specializations"]):
            fail("slice: generic specialization/application not represented")
        cnow = fns_by_name.get("c_now", {})
        if not cnow.get("ffi", {}).get("isExtern") or cnow.get("ffi", {}).get("symbol") != "c_now":
            fail("slice: FFI extern metadata not represented")
        wp = fns_by_name.get("with_provide", {})
        if not any(p["cap"] == "Clock" and p["impl"] == "MockClock" for p in wp.get("provides", [])):
            fail("slice: resolved provide binding not represented")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--exe", default="build/goosy")
    ap.add_argument("files", nargs="*")
    args = ap.parse_args()
    exe = str((ROOT / args.exe).resolve()) if not os.path.isabs(args.exe) else args.exe
    files = [Path(f) for f in args.files] if args.files else [
        ROOT / "test" / "hir" / "p0_2_slice.goose",
        ROOT / "samples" / "46_goosy_capability_patterns.goose",
        ROOT / "test" / "typing" / "goosy_provide_contextual_names.goose",
    ]
    failures: list[str] = []
    for f in files:
        before = len(failures)
        check_one(exe, f, failures)
        if len(failures) == before:
            print(f"ok {f.name}")
    if failures:
        print(f"hir_check: {len(failures)} failure(s):")
        for msg in failures:
            print(" -", msg)
        return 1
    print(f"hir_check: all checks passed ({len(files)} file(s))")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
