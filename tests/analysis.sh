#!/usr/bin/env bash
set -euo pipefail

fail() {
    printf 'FAIL: %s\n' "$*" >&2
    exit 1
}

pass() {
    printf 'ok: %s\n' "$*"
}

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
DIVA_ROOT=${DIVA_ROOT:-"$REPO_ROOT/../../diva"}
TMP_BASE=${TMPDIR:-/tmp}
WORK="$TMP_BASE/om-analysis-$$"
mkdir -p "$WORK"

cleanup() {
    rm -rf "$WORK"
}
trap cleanup EXIT

if [[ -n "${DIVA_DRIVER:-}" ]]; then
    DRIVER=$DIVA_DRIVER
else
    DRIVER="$TMP_BASE/diva-om-analysis-driver"
    (
        cd "$DIVA_ROOT"
        DI_STDLIB_DIR="$DIVA_ROOT/stdlib" \
        DIVA_NO_EXTERNAL=1 \
        DI_RUNTIME_O="$DIVA_ROOT/bootstrap/runtime-linux-amd64.o" \
        ./bootstrap/diva-linux-amd64 build "$DIVA_ROOT/compiler" "$DRIVER"
    )
fi

[[ -x "$DRIVER" ]] || fail "Diva driver not executable: $DRIVER"

build_tool() {
    local src=$1
    local name=$2
    local out_dir="$WORK/build-$name"
    mkdir -p "$out_dir/build"
    ROOT_DIR="$out_dir" DI_STDLIB_DIR="$DIVA_ROOT/stdlib" \
        "$DRIVER" build "$src" >/dev/null
    [[ -x "$out_dir/build/diva-native-exe" ]] || fail "build failed for $name"
    cp "$out_dir/build/diva-native-exe" "$WORK/$name"
    chmod +x "$WORK/$name"
}

build_tool "$REPO_ROOT/tools/profiler.diva" profiler
build_tool "$REPO_ROOT/tools/coverage.diva" coverage
build_tool "$REPO_ROOT/tools/lint.diva" lint

PROF="$WORK/profiler"
COV="$WORK/coverage"
LINT="$WORK/lint"

out=$("$PROF" 2>&1) || true
case "$out" in *"usage: profiler"*) pass "profiler usage" ;; *) fail "profiler usage: $out" ;; esac
out=$("$COV" 2>&1) || true
case "$out" in *"usage: coverage"*) pass "coverage usage" ;; *) fail "coverage usage: $out" ;; esac
out=$("$LINT" 2>&1) || true
case "$out" in *"usage: lint"*) pass "lint usage" ;; *) fail "lint usage: $out" ;; esac

out=$("$PROF" "$REPO_ROOT/dbis/examples/fib.dbis" --top 6 2>&1) || fail "profiler fib"
case "$out" in
    *"PROFILE "*"steps=97 unique=9 output=1"*"MOV"*) pass "profiler fib histogram" ;;
    *) printf '%s\n' "$out"; fail "profiler fib histogram" ;;
esac

out=$("$PROF" "$REPO_ROOT/dbis/examples/echo_in.dbis" --input 5A 2>&1) || fail "profiler input"
case "$out" in *"0x50  IN     count=1"*) pass "profiler hex input" ;; *) printf '%s\n' "$out"; fail "profiler hex input" ;; esac

set +e
out=$("$PROF" "$REPO_ROOT/dbis/examples/fib.dbis" --limit 5 2>&1)
rc=$?
set -e
[[ "$rc" -ne 0 ]] || fail "profiler limit should fail"
case "$out" in *"step limit reached"*) pass "profiler step limit" ;; *) printf '%s\n' "$out"; fail "profiler step limit" ;; esac

set +e
out=$("$PROF" "$REPO_ROOT/dbis/examples/echo_in.dbis" --input ZZ 2>&1)
rc=$?
set -e
[[ "$rc" -ne 0 ]] || fail "profiler bad hex should fail"
case "$out" in *"--input expects hex byte pairs"*) pass "profiler bad input" ;; *) printf '%s\n' "$out"; fail "profiler bad input" ;; esac

out=$("$COV" "$REPO_ROOT"/dbis/examples/*.dbis "$REPO_ROOT"/bin/*.bin 2>&1) || {
    printf '%s\n' "$out"
    fail "coverage examples and fixtures"
}
cov_lines=$(printf '%s\n' "$out" | grep -c '^COVERAGE OK ')
[[ "$cov_lines" -eq 29 ]] || fail "expected 29 coverage reports, got $cov_lines"
pass "coverage all examples and fixtures"

printf '\xff' > "$WORK/badop.bin"
set +e
out=$("$COV" "$WORK/badop.bin" 2>&1)
rc=$?
set -e
[[ "$rc" -ne 0 ]] || fail "invalid opcode should fail"
case "$out" in *"COVERAGE FAIL invalid opcode 0xFF at 0x00"*) pass "coverage invalid opcode" ;; *) printf '%s\n' "$out"; fail "coverage invalid opcode" ;; esac

printf '\x03' > "$WORK/trunc.bin"
set +e
out=$("$COV" "$WORK/trunc.bin" 2>&1)
rc=$?
set -e
[[ "$rc" -ne 0 ]] || fail "truncated instruction should fail"
case "$out" in *"COVERAGE FAIL truncated instruction at 0x00"*) pass "coverage truncated instruction" ;; *) printf '%s\n' "$out"; fail "coverage truncated instruction" ;; esac

out=$("$LINT" "$REPO_ROOT"/dbis/examples/*.dbis 2>&1) || {
    printf '%s\n' "$out"
    fail "lint examples"
}
lint_lines=$(printf '%s\n' "$out" | grep -c '^LINT OK ')
[[ "$lint_lines" -eq 26 ]] || fail "expected 26 clean examples, got $lint_lines"
pass "lint all examples"

printf 'MOVI R0, 1   \nJMP NOWHERE\nHALT\nHALT\n' > "$WORK/bad.dbis"
set +e
out=$("$LINT" "$WORK/bad.dbis" 2>&1)
rc=$?
set -e
[[ "$rc" -ne 0 ]] || fail "lint should reject bad source"
for code in L001 L004 L006; do
    case "$out" in *"$code"*) ;; *) printf '%s\n' "$out"; fail "missing $code" ;; esac
done
pass "lint diagnostics L001/L004/L006"

printf 'MOVI R0, 1\nHALT\nA:\nA:\nRET\n' > "$WORK/dup.dbis"
set +e
out=$("$LINT" "$WORK/dup.dbis" 2>&1)
rc=$?
set -e
[[ "$rc" -ne 0 ]] || fail "lint should reject duplicate label"
case "$out" in *"L005"*) pass "lint duplicate label" ;; *) printf '%s\n' "$out"; fail "lint duplicate label" ;; esac

printf 'MOVI R0, 1\n' > "$WORK/nohalt.dbis"
set +e
out=$("$LINT" "$WORK/nohalt.dbis" 2>&1)
rc=$?
set -e
[[ "$rc" -ne 0 ]] || fail "lint should reject missing HALT"
case "$out" in *"L003"*) pass "lint missing HALT" ;; *) printf '%s\n' "$out"; fail "lint missing HALT" ;; esac

"$LINT" --format "$REPO_ROOT/dbis/examples/ping.dbis" > "$WORK/ping.fmt.dbis"
grep -q '    MOVI R0, 80' "$WORK/ping.fmt.dbis" || fail "format indentation"
"$COV" "$WORK/ping.fmt.dbis" >/dev/null || fail "formatted source coverage"
pass "format canonical output"

printf 'ANALYSIS GATE OK\n'
