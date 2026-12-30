#!/usr/bin/env bash
# Compare Goosy samples 37-44 with deterministic probes executed by the
# installed Blood 0.0.27 compiler, plus the refinement trap/rejection pair.
#
# Usage:
#   test/blood-examples/run.sh [path/to/goose]
#
# Environment:
#   GOOSE  override Goosy compiler (default: build/goose)
#   BLOOD  override Blood CLI (default: ~/.blood/bin/blood)
set -u

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
goose="${1:-${GOOSE:-$root/build/goose}}"
blood="${BLOOD:-$HOME/.blood/bin/blood}"

if [[ ! -x "$goose" ]]; then
    echo "error: Goosy compiler not found or not executable: $goose" >&2
    echo "build it first: cmake --build build" >&2
    exit 2
fi
if [[ ! -x "$blood" ]]; then
    echo "error: Blood CLI not found or not executable: $blood" >&2
    echo "install Blood 0.0.27 or set BLOOD=/path/to/blood" >&2
    exit 2
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

pass=0
fail=0
total=0

compare_pair() {
    local id="$1" sample="$2"
    local dir="$here/blood/$id"
    local expected="$dir/expected.out"
    total=$((total + 1))

    if [[ ! -d "$dir" ]]; then
        echo "FAIL $id (missing probe directory)"
        fail=$((fail + 1))
        return
    fi

    (cd "$dir" && "$blood" run --dev --no-color > "$tmp/blood-$id.out" 2> "$tmp/blood-$id.err")
    local bcode=$?
    if [[ $bcode -ne 0 ]]; then
        echo "FAIL $id (blood run exited $bcode)"
        head -5 "$tmp/blood-$id.err"
        fail=$((fail + 1))
        return
    fi

    if ! diff -u "$expected" "$tmp/blood-$id.out" > "$tmp/diff-expected-$id"; then
        echo "FAIL $id (Blood output differs from expected.out)"
        cat "$tmp/diff-expected-$id"
        fail=$((fail + 1))
        return
    fi

    "$goose" run "$root/samples/$sample" > "$tmp/goosy-$id.out" 2> "$tmp/goosy-$id.err"
    local gcode=$?
    if [[ $gcode -ne 0 ]]; then
        echo "FAIL $id (goose run exited $gcode)"
        head -5 "$tmp/goosy-$id.err"
        fail=$((fail + 1))
        return
    fi

    if ! diff -u "$tmp/blood-$id.out" "$tmp/goosy-$id.out" > "$tmp/diff-pair-$id"; then
        echo "FAIL $id (Goosy output differs from actual Blood output)"
        cat "$tmp/diff-pair-$id"
        fail=$((fail + 1))
        return
    fi

    echo "PASS $id <-> $sample"
    pass=$((pass + 1))
}

compare_pair b37_memfs_defer 37_blood_memfs_defer.goose
compare_pair b38_top3 38_blood_top3.goose
compare_pair b39_cli 39_blood_cli.goose
compare_pair b40_tasks 40_blood_tasks.goose
compare_pair b41_kv_protocol 41_blood_kv_protocol.goose
compare_pair b42_text_filters 42_blood_text_filters.goose
compare_pair b43_refinements 43_blood_refinements.goose
compare_pair b44_nested_layers 44_blood_nested_layers.goose

# Refinement trap: Blood accepts the invalid value at compile time and traps at
# runtime with exit code 101. Goosy rejects the same constant while typechecking.
echo "--- refinement trap/check pair ---"
(cd "$here/blood/b43_trap" && "$blood" run --dev --no-color > "$tmp/blood-trap.out" 2>&1)
trap_code=$?
if [[ $trap_code -ne 101 ]]; then
    echo "FAIL b43_trap (expected Blood exit 101, got $trap_code)"
    cat "$tmp/blood-trap.out"
    fail=$((fail + 1))
else
    if ! grep -Fq "blood trap: assertion_failed" "$tmp/blood-trap.out" ||
       ! grep -Fq "before" "$tmp/blood-trap.out"; then
        echo "FAIL b43_trap (missing trap diagnostic or prior output)"
        cat "$tmp/blood-trap.out"
        fail=$((fail + 1))
    else
        echo "PASS b43_trap (Blood runtime trap, exit 101)"
        pass=$((pass + 1))
    fi
fi

"$goose" --check "$here/goosy/percent_trap.goose" > "$tmp/goosy-trap.out" 2>&1
check_code=$?
if [[ $check_code -eq 0 ]]; then
    echo "FAIL goosy/percent_trap.goose (expected compile-time rejection)"
    fail=$((fail + 1))
elif ! grep -Fq "value 101 does not satisfy the refinement of type Percent" "$tmp/goosy-trap.out"; then
    echo "FAIL goosy/percent_trap.goose (missing refinement diagnostic)"
    cat "$tmp/goosy-trap.out"
    fail=$((fail + 1))
else
    echo "PASS goosy/percent_trap.goose (compile-time rejection)"
    pass=$((pass + 1))
fi

echo "---"
echo "blood examples: $pass/$((total + 2)) checks passed"
[[ $fail -eq 0 ]]
