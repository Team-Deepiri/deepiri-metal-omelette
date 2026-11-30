#!/usr/bin/env bash
set -euo pipefail

fail() {
    printf 'FAIL: %s\n' "$*" >&2
    exit 1
}

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
DIVA_ROOT=${DIVA_ROOT:-"$REPO_ROOT/../../diva"}
VM="$REPO_ROOT/vm"
TMP_BASE=${TMPDIR:-/tmp}
RUN_DIR="$TMP_BASE/om-vmcore-run"

if [[ -n "${DIVA_DRIVER:-}" ]]; then
    DRIVER=$DIVA_DRIVER
else
    DRIVER="$TMP_BASE/diva-om-vmcore-driver"
    (
        cd "$DIVA_ROOT"
        DI_STDLIB_DIR="$DIVA_ROOT/stdlib" \
        DIVA_NO_EXTERNAL=1 \
        DI_RUNTIME_O="$DIVA_ROOT/bootstrap/runtime-linux-amd64.o" \
        ./bootstrap/diva-linux-amd64 build "$DIVA_ROOT/compiler" "$DRIVER"
    )
fi

[[ -x "$DRIVER" ]] || fail "Diva driver not executable: $DRIVER"
mkdir -p "$RUN_DIR/build"
: > "$RUN_DIR/build/diva-native-exe"

run_case() {
    local name=$1
    local marker=$2
    local out
    if ! out=$(ROOT_DIR="$RUN_DIR" DI_STDLIB_DIR="$DIVA_ROOT/stdlib" \
        "$DRIVER" run "$VM/$name.diva" 2>&1); then
        printf '%s\n' "$out"
        fail "$name.diva exited nonzero"
    fi
    printf '%s\n' "$out"
    case "$out" in
        *"$marker"*) ;;
        *) fail "$name.diva missing marker: $marker" ;;
    esac
}

check_fixture() {
    local name=$1
    local expected=$2
    local actual
    actual=$(od -An -v -tx1 "$REPO_ROOT/bin/$name.bin" | tr -d ' \n')
    [[ "$actual" == "$expected" ]] || fail "$name.bin: expected $expected, got $actual"
}

run_case boot "VMCORE BOOT OK"
run_case registers "VMCORE REGS OK"
run_case state "VMCORE STATE OK"
run_case emulator "VMCORE EMU OK"
run_case omelette "VMCORE OK 48/48 OPCODES"
run_case tests "VMCORE TESTS OK"
run_case test_suite "VMCORE SUITE OK"
run_case benchmarks "VMCORE BENCH OK"

check_fixture ping 0300505100030069510003006e5100030067510001
check_fixture add 0300050301031001510001
check_fixture echo 5000510001

printf 'VMCORE GATE OK\n'
