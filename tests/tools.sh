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
WORK="$TMP_BASE/om-tools-$$"
mkdir -p "$WORK"

cleanup() {
    rm -rf "$WORK"
}
trap cleanup EXIT

if [[ -n "${DIVA_DRIVER:-}" ]]; then
    DRIVER=$DIVA_DRIVER
else
    DRIVER="$TMP_BASE/diva-om-tools-driver"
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
}

ASM_SRC="$REPO_ROOT/tools/assembler.diva"
DIS_SRC="$REPO_ROOT/tools/disassembler.diva"
RUN_SRC="$REPO_ROOT/vm/run_bin.diva"

build_tool "$ASM_SRC" asm
build_tool "$DIS_SRC" dis
build_tool "$RUN_SRC" runbin

ASM="$WORK/asm"
DIS="$WORK/dis"
RUNBIN="$WORK/runbin"

out=$("$ASM" 2>&1) || true
case "$out" in *"usage: assembler"*) pass "assembler usage" ;; *) fail "assembler usage: $out" ;; esac
out=$("$DIS" 2>&1) || true
case "$out" in *"usage: disassembler"*) pass "disassembler usage" ;; *) fail "disassembler usage: $out" ;; esac

for ex in "$REPO_ROOT"/dbis/examples/*.dbis; do
    base=$(basename "$ex" .dbis)
    bin="$WORK/$base.bin"
    out=$("$ASM" "$ex" "$bin" 2>&1) || { printf '%s\n' "$out"; fail "assemble $base"; }
    [[ -f "$bin" ]] || fail "missing bin for $base"
    sz=$(wc -c < "$bin")
    [[ "$sz" -gt 0 ]] || fail "empty bin for $base"
    pass "assemble $base"
done

check_mnemonic() {
    local bin=$1
    local mnem=$2
    local listing
    listing=$("$DIS" "$bin" 2>&1) || { printf '%s\n' "$listing"; fail "disasm $bin"; }
    case "$listing" in *"$mnem"*) pass "disasm has $mnem $(basename "$bin")" ;; *) printf '%s\n' "$listing"; fail "missing $mnem in $bin" ;; esac
}

check_mnemonic "$WORK/ping.bin" "MOVI"
check_mnemonic "$WORK/ping.bin" "OUT"
check_mnemonic "$WORK/add.bin" "ADD"
check_mnemonic "$WORK/loop.bin" "JMP"
check_mnemonic "$WORK/fib.bin" "ADD"
check_mnemonic "$WORK/factorial.bin" "MUL"
check_mnemonic "$WORK/gcd.bin" "SUB"

assert_text() {
    local bin=$1
    local expected=$2
    local name=$3
    "$RUNBIN" "$bin" > "$WORK/$name.out" || fail "run $name"
    local actual
    actual=$(cat "$WORK/$name.out")
    [[ "$actual" == "$expected" ]] || fail "output mismatch $name: [$actual] != [$expected]"
    pass "run $name"
}

assert_bytes() {
    local bin=$1
    local expected=$2
    local name=$3
    "$RUNBIN" "$bin" > "$WORK/$name.out" || fail "run $name"
    local actual
    actual=$(od -An -v -tu1 "$WORK/$name.out" | tr -s ' ' | sed 's/^ //;s/ $//')
    [[ "$actual" == "$expected" ]] || fail "byte output mismatch $name: [$actual] != [$expected]"
    pass "run $name"
}

assert_text "$WORK/ping.bin" "Ping" "ping"
assert_bytes "$WORK/add.bin" "8" "add"
assert_bytes "$WORK/loop.bin" "55" "loop"
assert_bytes "$WORK/fib.bin" "55" "fib"
assert_bytes "$WORK/factorial.bin" "120" "factorial"
assert_bytes "$WORK/gcd.bin" "6" "gcd"
assert_bytes "$WORK/prime.bin" "1" "prime"

expect_err() {
    local src=$1
    local msg=$2
    local name=$3
    local f="$WORK/$name.dbis"
    printf '%s\n' "$src" > "$f"
    set +e
    local out
    out=$("$ASM" "$f" "$WORK/$name.bin" 2>&1)
    local rc=$?
    set -e
    if [[ $rc -eq 0 ]]; then
        printf '%s\n' "$out"
        fail "expected error for $name"
    fi
    case "$out" in *"$msg"*) pass "error $name" ;; *) printf '%s\n' "$out"; fail "missing '$msg' for $name" ;; esac
}

expect_err 'FOO R0, R1' "unknown mnemonic 'FOO'" "bad-mnemonic"
expect_err $'JMP DONE\nHALT' "undefined label 'DONE'" "undef-label"
expect_err $'MOVI R16, 1\nHALT' "register out of range" "bad-reg"

cat > "$WORK/labels.dbis" << 'SRC'
    JMP SKIP
    MOVI R0, 1
SKIP:
    MOVI R0, 2
    OUT R0
    HALT
SRC
"$ASM" "$WORK/labels.dbis" "$WORK/labels.bin" >/dev/null
listing=$("$DIS" "$WORK/labels.bin")
case "$listing" in *"JMP 5"*) pass "label resolution" ;; *) printf '%s\n' "$listing"; fail "label resolution" ;; esac
assert_bytes "$WORK/labels.bin" "2" "label target"

cat > "$WORK/pseudo.dbis" << 'SRC'
MOVI R0, 10
CMP R0, 10
JZ OK
MOVI R0, 1
OUT R0
HALT
OK:
MOVI R0, 79
OUT R0
MOVI R0, 75
OUT R0
HALT
SRC
"$ASM" "$WORK/pseudo.dbis" "$WORK/pseudo.bin" >/dev/null
assert_text "$WORK/pseudo.bin" "OK" "pseudo-immediate CMP"
listing=$("$DIS" "$WORK/pseudo.bin")
case "$listing" in *"CMPI R0, 10"*) pass "CMP pseudo expands to CMPI" ;; *) printf '%s\n' "$listing"; fail "CMPI expansion" ;; esac

cat > "$WORK/pseudo-alu.dbis" << 'SRC'
MOVI R0, 5
ADD R0, 3
OUT R0
HALT
SRC
"$ASM" "$WORK/pseudo-alu.dbis" "$WORK/pseudo-alu.bin" >/dev/null
assert_bytes "$WORK/pseudo-alu.bin" "8" "pseudo-immediate ALU"
listing=$("$DIS" "$WORK/pseudo-alu.bin")
case "$listing" in *"MOVI R15, 3"*"ADD R0, R15"*) pass "ALU pseudo expands via R15" ;; *) printf '%s\n' "$listing"; fail "ALU pseudo expansion" ;; esac

cat > "$WORK/all.dbis" << 'SRC'
NOP
MOVI R0, 1
MOV R1, R0
LOAD R2, R1
STORE R1, R2
LOADI R3, 0
STOREI R3, 0
ADD R0, R1
SUB R0, R1
MUL R0, R1
DIV R0, R1
MOD R0, R1
SHL R0, R1
SHR R0, R1
AND R0, R1
OR R0, R1
XOR R0, R1
NOT R0
NEG R0
CMP R0, R1
TEST R0, R1
CMPI R0, 1
JMP L1
L1:
JZ L2
L2:
JNZ L3
L3:
JG L4
L4:
JL L5
L5:
JGE L6
L6:
JLE L7
L7:
CALL L8
JMP L9
L8:
RET
JC L9
JNC L9
L9:
PUSH R0
POP R0
PUSHI R0, 1
PUSHF
IN R0
OUT R0
OUTS R0, R1, 0
SYS 0
MALLOC R0, 1
FREE R0
COPY R0, R1, 0
SPAWN R0, R1
YIELD
JOIN R0, 1
SEND R0, R1
RECV R0
HALT
SRC
"$ASM" "$WORK/all.dbis" "$WORK/all.bin" >/dev/null
listing=$("$DIS" "$WORK/all.bin")
for m in NOP HALT MOV MOVI LOAD STORE LOADI STOREI ADD SUB MUL DIV MOD SHL SHR AND OR XOR NOT NEG CMP TEST CMPI JMP JZ JNZ JG JL JGE JLE CALL RET JC JNC PUSH POP PUSHI PUSHF IN OUT OUTS SYS MALLOC FREE COPY SPAWN YIELD JOIN SEND RECV; do
    case "$listing" in *"$m"*) ;; *) fail "coverage missing $m" ;; esac
done
pass "opcode coverage 50/50"

printf 'TOOLS GATE OK\n'
