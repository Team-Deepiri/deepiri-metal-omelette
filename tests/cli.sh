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
WORK="$TMP_BASE/om-cli-$$"
mkdir -p "$WORK"

cleanup() {
    rm -rf "$WORK"
}
trap cleanup EXIT

if [[ -n "${DIVA_DRIVER:-}" ]]; then
    DRIVER=$DIVA_DRIVER
else
    DRIVER="$TMP_BASE/diva-om-cli-driver"
    (
        cd "$DIVA_ROOT"
        DI_STDLIB_DIR="$DIVA_ROOT/stdlib" \
        DIVA_NO_EXTERNAL=1 \
        DI_RUNTIME_O="$DIVA_ROOT/bootstrap/runtime-linux-amd64.o" \
        ./bootstrap/diva-linux-amd64 build "$DIVA_ROOT/compiler" "$DRIVER"
    )
fi
[[ -x "$DRIVER" ]] || fail "Diva driver not executable: $DRIVER"

BUILD_DIR="$WORK/build"
mkdir -p "$BUILD_DIR/build"
ROOT_DIR="$BUILD_DIR" DI_STDLIB_DIR="$DIVA_ROOT/stdlib" \
    timeout 120 "$DRIVER" build "$REPO_ROOT/cli/omelette.diva" >/dev/null
[[ -x "$BUILD_DIR/build/diva-native-exe" ]] || fail "CLI build failed"

OME="$WORK/omelette"
cp "$BUILD_DIR/build/diva-native-exe" "$OME"
export DI_STDLIB_DIR="$DIVA_ROOT/stdlib"

run_ome() {
    timeout 30 "$OME" "$@"
}

# --- help -------------------------------------------------------------------
run_ome --help > "$WORK/help.out" || fail "omelette --help"
for c in run asm disasm debug repl opcodes; do
    grep -q "$c" "$WORK/help.out" || fail "help missing command: $c"
done
pass "help lists commands"

# --- opcodes ----------------------------------------------------------------
run_ome opcodes > "$WORK/opcodes.out" || fail "omelette opcodes"
count=$(grep -c '^0x' "$WORK/opcodes.out" || true)
[[ "$count" == "50" ]] || fail "expected 50 opcodes, got $count"
for m in NOP HALT MOV MOVI LOAD STORE LOADI STOREI ADD SUB MUL DIV MOD SHL SHR \
         AND OR XOR NOT NEG CMP TEST CMPI JMP JZ JNZ JG JL JGE JLE CALL RET \
         JC JNC PUSH POP PUSHI PUSHF IN OUT OUTS SYS MALLOC FREE COPY SPAWN YIELD \
         JOIN SEND RECV; do
    grep -q " $m$" "$WORK/opcodes.out" || fail "opcode missing: $m"
done
pass "opcodes 50/50"

# --- assemble / disassemble -------------------------------------------------
ADD_BIN="$WORK/add.bin"
run_ome asm "$REPO_ROOT/dbis/examples/add.dbis" "$ADD_BIN" > "$WORK/asm.out" || fail "assemble add"
grep -q '^assembled 11 bytes -> ' "$WORK/asm.out" || fail "asm size line: $(cat "$WORK/asm.out")"
[[ -s "$ADD_BIN" ]] || fail "assembled bin is empty"
pass "assembled add.dbis"

run_ome disasm "$ADD_BIN" > "$WORK/dis.out" || fail "disassemble add.bin"
grep -q 'MOVI R0, 5' "$WORK/dis.out" || fail "disasm missing MOVI"
grep -q 'ADD R0, R1' "$WORK/dis.out" || fail "disasm missing ADD"
pass "disassembled add.bin"

# --- run --------------------------------------------------------------------
run_ome run "$ADD_BIN" > "$WORK/run-bin.out" || fail "run assembled bin"
val=$(od -An -tu1 "$WORK/run-bin.out" | tr -d ' \n')
[[ "$val" == "8" ]] || fail "run .bin output expected 8, got [$val]"
pass "run .bin -> 8"

run_ome run "$REPO_ROOT/dbis/examples/add.dbis" > "$WORK/run-dbis.out" || fail "run add.dbis"
val=$(od -An -tu1 "$WORK/run-dbis.out" | tr -d ' \n')
[[ "$val" == "8" ]] || fail "run .dbis output expected 8, got [$val]"
pass "run .dbis -> 8"

# --- debugger ---------------------------------------------------------------
cat > "$WORK/debug.cmds" << 'CMDS'
break 6
continue
step
regs
mem 0 8
stack
watch R0
backtrace
state
continue
quit
CMDS
run_ome debug "$REPO_ROOT/dbis/examples/add.dbis" --script "$WORK/debug.cmds" \
    > "$WORK/debug.out" 2> "$WORK/debug.err" || fail "debugger script"
for marker in "breakpoint set at 0x06" "stopped at breakpoint pc=6" \
              "R0=8" "00: 00" "SP=255" "#0 pc=" "loaded=1" "halted" "bye"; do
    grep -q -- "$marker" "$WORK/debug.out" || {
        cat "$WORK/debug.out" "$WORK/debug.err" >&2
        fail "debug output missing: $marker"
    }
done
pass "debugger break/step/regs/mem/stack/watch/backtrace/state/continue"

printf 'state\nquit\n' | run_ome debug "$ADD_BIN" > "$WORK/debug-stdin.out" || fail "debugger stdin"
grep -q 'loaded=1' "$WORK/debug-stdin.out" || fail "debugger stdin state"
pass "debugger reads /dev/stdin"

# --- REPL -------------------------------------------------------------------
cat > "$WORK/repl.cmds" << EOF
.load $REPO_ROOT/dbis/examples/fib.dbis
.step
.regs
.run 100000
.quit
EOF
run_ome repl --script "$WORK/repl.cmds" > "$WORK/repl.out" 2> "$WORK/repl.err" || fail "repl script"
grep -q 'loaded ' "$WORK/repl.out" || fail "repl did not load fib"
grep -q 'R0=' "$WORK/repl.out" || fail "repl did not show registers"
grep -q '^bye$' "$WORK/repl.out" || fail "repl did not quit"
repl_line=$(tail -n 2 "$WORK/repl.out" | head -n 1)
repl_bytes=$(printf '%s' "$repl_line" | od -An -tu1 | tr -d ' \n')
[[ "$repl_bytes" == "55" ]] || {
    cat "$WORK/repl.out" "$WORK/repl.err" >&2
    fail "repl fib output expected byte 55, got [$repl_line] -> [$repl_bytes]"
}
pass "repl loads/steps/regs/runs fib -> 55"

printf '.quit\n' | run_ome repl > "$WORK/repl-stdin.out" || fail "repl stdin"
grep -q 'DBIS REPL' "$WORK/repl-stdin.out" || fail "repl stdin header"
grep -q 'bye' "$WORK/repl-stdin.out" || fail "repl stdin quit"
pass "repl reads /dev/stdin"

# --- failure paths ----------------------------------------------------------
set +e
run_ome frobnicate > "$WORK/unknown.out" 2> "$WORK/unknown.err"
unknown_rc=$?
set -e
[[ "$unknown_rc" == "1" ]] || fail "unknown command exit code: $unknown_rc"
grep -q 'unknown command' "$WORK/unknown.err" || fail "unknown command message"
pass "unknown command exits 1"

printf 'FOO R0, R1\nHALT\n' > "$WORK/bad.dbis"
set +e
run_ome asm "$WORK/bad.dbis" "$WORK/bad.bin" > "$WORK/bad.out" 2> "$WORK/bad.err"
bad_rc=$?
set -e
[[ "$bad_rc" == "1" ]] || fail "assembler error exit code: $bad_rc"
grep -q "unknown mnemonic 'FOO'" "$WORK/bad.err" || fail "assembler error text"
[[ ! -f "$WORK/bad.bin" ]] || fail "assembler wrote output despite error"
pass "assembler errors propagate"

printf 'CLI GATE OK\n'
