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
WORK="$TMP_BASE/om-docs-$$"
mkdir -p "$WORK/build"
: > "$WORK/build/diva-native-exe"

cleanup() {
    rm -rf "$WORK"
}
trap cleanup EXIT

if [[ -n "${DIVA_DRIVER:-}" ]]; then
    DRIVER=$DIVA_DRIVER
else
    DRIVER="$TMP_BASE/diva-om-docs-driver"
    (
        cd "$DIVA_ROOT"
        DI_STDLIB_DIR="$DIVA_ROOT/stdlib" \
        DIVA_NO_EXTERNAL=1 \
        DI_RUNTIME_O="$DIVA_ROOT/bootstrap/runtime-linux-amd64.o" \
        ./bootstrap/diva-linux-amd64 build "$DIVA_ROOT/compiler" "$DRIVER"
    )
fi

[[ -x "$DRIVER" ]] || fail "Diva driver not executable: $DRIVER"

run_ref() {
    local src=$1
    local marker=$2
    local out
    if ! out=$(ROOT_DIR="$WORK" DI_STDLIB_DIR="$DIVA_ROOT/stdlib" \
        "$DRIVER" run "$REPO_ROOT/$src" 2>&1); then
        printf '%s\n' "$out"
        fail "$src exited nonzero"
    fi
    printf '%s\n' "$out"
    case "$out" in
        *"$marker"*) pass "$src -> $marker" ;;
        *) fail "$src missing marker: $marker" ;;
    esac
}

run_ref dbis/opcodes.diva "DBIS v0.4 opcodes (50)"
run_ref dbis/spec.diva "=== DBIS v0.4 specification ==="
run_ref dbis/errors.diva "=== DBIS v0.4 VM traps ==="
run_ref dbis/memory.diva "=== DBIS v0.4 memory map ==="
run_ref dbis/ascii.diva "ASCII"
run_ref dbis/lib.diva "=== Modules used by deepiri-metal-omelette ==="
run_ref vm/boot.diva "VMCORE BOOT OK"
run_ref vm/registers.diva "VMCORE REGS OK"
run_ref vm/state.diva "VMCORE STATE OK"
run_ref vm/emulator.diva "VMCORE EMU OK"
run_ref README.diva "=== deepiri-metal-omelette: DBIS v0.4 ==="

opcodes_out=$(ROOT_DIR="$WORK" DI_STDLIB_DIR="$DIVA_ROOT/stdlib" \
    "$DRIVER" run "$REPO_ROOT/dbis/opcodes.diva")
printf '%s\n' "$opcodes_out" | grep -q 'JC' || fail "opcodes missing JC"
printf '%s\n' "$opcodes_out" | grep -q 'JNC' || fail "opcodes missing JNC"
pass "opcode table lists JC/JNC"

spec_out=$(ROOT_DIR="$WORK" DI_STDLIB_DIR="$DIVA_ROOT/stdlib" \
    "$DRIVER" run "$REPO_ROOT/dbis/spec.diva")
printf '%s\n' "$spec_out" | grep -q 'SYS 4' || fail "spec missing SYS 4"
printf '%s\n' "$spec_out" | grep -q 'JC  C=1' || fail "spec missing JC"
printf '%s\n' "$spec_out" | grep -q 'first-fit' || fail "spec missing first-fit heap"
pass "spec summary matches v0.4 allocator and carry branches"

mem_out=$(ROOT_DIR="$WORK" DI_STDLIB_DIR="$DIVA_ROOT/stdlib" \
    "$DRIVER" run "$REPO_ROOT/dbis/memory.diva")
printf '%s\n' "$mem_out" | grep -q 'FREE releases' || fail "memory map still describes FREE as a no-op"
pass "memory map describes reusable heap"

# Spec markdown must agree with the ISA and the new opcodes.
grep -q 'DBIS: Deepiri Binary Instruction Set v0.4' "$REPO_ROOT/dbis/spec.md" \
    || fail "spec.md is not v0.4"
grep -q '| 57 | 0x39 | JC' "$REPO_ROOT/dbis/spec.md" || fail "spec.md missing JC"
grep -q '| 58 | 0x3A | JNC' "$REPO_ROOT/dbis/spec.md" || fail "spec.md missing JNC"
grep -q '| 4 | Print remaining free heap bytes' "$REPO_ROOT/dbis/spec.md" \
    || fail "spec.md missing SYS 4"
grep -q '| 7 | Set `R0` to remaining input bytes' "$REPO_ROOT/dbis/spec.md" \
    || fail "spec.md missing SYS 7"
pass "spec.md documents JC/JNC and SYS 4-7"

printf 'DOCS GATE OK\n'
