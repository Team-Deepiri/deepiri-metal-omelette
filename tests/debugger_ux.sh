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
WORK="$TMP_BASE/om-debugger-ux-$$"
mkdir -p "$WORK"

cleanup() {
    rm -rf "$WORK"
}
trap cleanup EXIT

if [[ -n "${DIVA_DRIVER:-}" ]]; then
    DRIVER=$DIVA_DRIVER
else
    DRIVER="$TMP_BASE/diva-om-debugger-ux-driver"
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

cat > "$WORK/help.cmds" << 'CMDS'
help
quit
CMDS
run_ome debug "$REPO_ROOT/dbis/examples/echo_in.dbis" --script "$WORK/help.cmds" \
    > "$WORK/help.out" || fail "debugger help"
for c in "breakdel" "breakclear" "next" "list" "unwatch" "watchpoint" "input" "reset"; do
    grep -q "  $c" "$WORK/help.out" || fail "debugger help missing: $c"
done
pass "debugger help lists UX commands"

cat > "$WORK/listing.cmds" << 'CMDS'
break 2
list 0 3
breaks
breakdel 2
breaks
break 0
breakclear
breaks
quit
CMDS
run_ome debug "$REPO_ROOT/dbis/examples/echo_in.dbis" --script "$WORK/listing.cmds" \
    > "$WORK/listing.out" 2> "$WORK/listing.err" || fail "debugger listing/breakpoint script"
for marker in "*  0000:" " B 0002:" "breakpoints (1): 0x02" \
              "breakpoint removed at 0x02" "breakpoints (0): (none)" "breakpoints cleared"; do
    grep -Fq -- "$marker" "$WORK/listing.out" || {
        cat "$WORK/listing.out" "$WORK/listing.err" >&2
        fail "listing/breakpoint output missing: $marker"
    }
done
pass "debugger list markers and breakpoint management"

cat > "$WORK/input.cmds" << 'CMDS'
input as Z
input
input 5A
input
continue
reset
input 41
input
continue
quit
CMDS
run_ome debug "$REPO_ROOT/dbis/examples/echo_in.dbis" --script "$WORK/input.cmds" \
    > "$WORK/input.out" 2> "$WORK/input.err" || fail "debugger input script"
for marker in "input len=1 pos=0 bytes=5A" "halted" "reloaded " "input len=1 pos=0 bytes=41"; do
    grep -Fq -- "$marker" "$WORK/input.out" || {
        cat "$WORK/input.out" "$WORK/input.err" >&2
        fail "input output missing: $marker"
    }
done
grep -q '^Zhalted$' "$WORK/input.out" || fail "debugger hex input did not echo byte 90"
grep -q '^Ahalted$' "$WORK/input.out" || fail "debugger reset + input 41 did not echo byte 65"
pass "debugger input hex/ascii, continue, and reset"

cat > "$WORK/badinput.cmds" << 'CMDS'
input 5
quit
CMDS
run_ome debug "$REPO_ROOT/dbis/examples/echo_in.dbis" --script "$WORK/badinput.cmds" \
    > "$WORK/badinput.out" 2> "$WORK/badinput.err" || fail "debugger bad input"
grep -q 'input expects hex byte pairs' "$WORK/badinput.err" || fail "bad input error missing"
pass "debugger rejects malformed hex input"

cat > "$WORK/next.cmds" << 'CMDS'
break 3
continue
next
regs
quit
CMDS
run_ome debug "$REPO_ROOT/dbis/examples/call_fact.dbis" --script "$WORK/next.cmds" \
    > "$WORK/next.out" 2> "$WORK/next.err" || fail "debugger next script"
grep -q 'stopped at breakpoint pc=3' "$WORK/next.out" || {
    cat "$WORK/next.out" "$WORK/next.err" >&2
    fail "next did not stop at CALL"
}
grep -q 'step: PC=5 SP=255 FLAGS=1 HALTED=0' "$WORK/next.out" || {
    cat "$WORK/next.out" "$WORK/next.err" >&2
    fail "next did not step over CALL to return address"
}
grep -q 'R0=120' "$WORK/next.out" || fail "next did not preserve R0=120"
pass "debugger next steps over CALL/RET"

cat > "$WORK/wp.cmds" << 'CMDS'
watch R0
watchpoint R0
continue
state
unwatch R0
unwatchpoint R0
quit
CMDS
run_ome debug "$REPO_ROOT/dbis/examples/add.dbis" --script "$WORK/wp.cmds" \
    > "$WORK/wp.out" 2> "$WORK/wp.err" || fail "debugger watchpoint script"
for marker in "watchpoints: R0=0" "watchpoint R0 changed 0 -> 5" \
              "watchpoints: R0=5" "(no watches)" "watchpoints: (none)" \
              "stop_reason=4"; do
    grep -Fq -- "$marker" "$WORK/wp.out" || {
        cat "$WORK/wp.out" "$WORK/wp.err" >&2
        fail "watchpoint output missing: $marker"
    }
done
pass "debugger register watchpoints break on change"

cat > "$WORK/repl.cmds" << EOF
.help
.load $REPO_ROOT/dbis/examples/echo_in.dbis
.list 0 3
.break 2
.list 0 3
.breaks
.breakdel 2
.breakclear
.watch R0
.unwatch R0
.input as Z
.input
.input as Y
.reset
.input 41
.input
.run
.quit
EOF
run_ome repl --script "$WORK/repl.cmds" > "$WORK/repl.out" 2> "$WORK/repl.err" || fail "repl UX script"
for marker in ".watchpoint" ".unwatchpoint" ".list [start]" "breakpoints (1): 0x02" \
              "breakpoints cleared" "(no watches)" "input len=1 pos=0 bytes=5A" \
              "input len=1 pos=0 bytes=41" "reloaded "; do
    grep -Fq -- "$marker" "$WORK/repl.out" || {
        cat "$WORK/repl.out" "$WORK/repl.err" >&2
        fail "repl UX output missing: $marker"
    }
done
pass "repl listing/breakpoints/watches/input/reset"

cat > "$WORK/repl-next.cmds" << EOF
.load $REPO_ROOT/dbis/examples/call_fact.dbis
.break 3
.run
.next
.backtrace
.quit
EOF
run_ome repl --script "$WORK/repl-next.cmds" > "$WORK/repl-next.out" 2> "$WORK/repl-next.err" || fail "repl next script"
grep -q 'step: PC=5 SP=255 FLAGS=1 HALTED=0' "$WORK/repl-next.out" || {
    cat "$WORK/repl-next.out" "$WORK/repl-next.err" >&2
    fail "repl next did not step over CALL"
}
grep -q '#0 pc=0x05' "$WORK/repl-next.out" || fail "repl backtrace missing frame"
pass "repl next and backtrace"

printf 'DEBUGGER UX GATE OK\n'
