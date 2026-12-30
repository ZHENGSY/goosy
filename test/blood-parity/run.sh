#!/usr/bin/env bash
# Run Goosy's adaptations of Blood's effect-system golden tests.
#
# Usage:
#   test/blood-parity/run.sh [path/to/goose]
#
# GOOSE may also be set in the environment; it defaults to build/goosy at the
# repository root. Positive fixtures declare their required output one line per
# `// EXPECT:` marker. Rejection fixtures declare each required diagnostic
# substring with `// error:` and must fail `goosy --check`.
set -u

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
goose="${1:-${GOOSE:-$root/build/goosy}}"
fixtures="$here/goosy"

if [[ ! -x "$goose" ]]; then
    echo "error: Goosy compiler not found or not executable: $goose" >&2
    echo "build it first: cmake --build build" >&2
    exit 2
fi

fail=0
pass=0
count=0

for f in "$fixtures"/*.goose; do
    name="$(basename "$f" .goose)"
    count=$((count + 1))

    if grep -q '^// error:' "$f"; then
        out="$("$goose" --check "$f" 2>&1)"
        code=$?
        if [[ $code -eq 0 ]]; then
            echo "FAIL $name (expected rejection, but --check succeeded)"
            fail=$((fail + 1))
            continue
        fi
        bad=0
        while IFS= read -r expected; do
            if ! printf '%s\n' "$out" | grep -Fq -- "$expected"; then
                echo "FAIL $name (missing diagnostic: $expected)"
                bad=1
            fi
        done < <(sed -n 's|^// error: *||p' "$f")
        if [[ $bad -eq 0 ]]; then
            echo "PASS $name (rejected as expected)"
            pass=$((pass + 1))
        else
            fail=$((fail + 1))
        fi
    else
        out="$("$goose" run "$f" 2>/dev/null)"
        code=$?
        if [[ $code -ne 0 ]]; then
            echo "FAIL $name (run exited $code)"
            fail=$((fail + 1))
            continue
        fi
        expected="$(sed -n 's|^// EXPECT: *||p' "$f")"
        if [[ "$out" == "$expected" ]]; then
            echo "PASS $name"
            pass=$((pass + 1))
        else
            echo "FAIL $name (output mismatch)"
            echo "  expected: $(printf '%s' "$expected" | tr '\n' '|')"
            echo "  actual:   $(printf '%s' "$out" | tr '\n' '|')"
            fail=$((fail + 1))
        fi
    fi
done

echo "---"
echo "blood parity: $pass/$count passed"
[[ $fail -eq 0 ]]
