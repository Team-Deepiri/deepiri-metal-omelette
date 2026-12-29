#!/usr/bin/env bash
set -euo pipefail

fail() {
    printf 'FAIL: %s\n' "$*" >&2
    exit 1
}

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
DIVA_ROOT=${DIVA_ROOT:-"$REPO_ROOT/../../diva"}
TMP_BASE=${TMPDIR:-/tmp}
WORK="$TMP_BASE/om-programs-$$"
mkdir -p "$WORK"

cleanup() {
    rm -rf "$WORK"
}
trap cleanup EXIT

if [[ -n "${DIVA_DRIVER:-}" ]]; then
    DRIVER=$DIVA_DRIVER
else
    DRIVER="$TMP_BASE/diva-om-programs-driver"
    (
        cd "$DIVA_ROOT"
        DI_STDLIB_DIR="$DIVA_ROOT/stdlib" \
        DIVA_NO_EXTERNAL=1 \
        DI_RUNTIME_O="$DIVA_ROOT/bootstrap/runtime-linux-amd64.o" \
        ./bootstrap/diva-linux-amd64 build "$DIVA_ROOT/compiler" "$DRIVER"
    )
fi

[[ -x "$DRIVER" ]] || fail "Diva driver not executable: $DRIVER"

mkdir -p "$WORK/build"
: > "$WORK/build/diva-native-exe"
ROOT_DIR="$WORK" DI_STDLIB_DIR="$DIVA_ROOT/stdlib" \
    "$DRIVER" build "$REPO_ROOT/dbis/programs.diva" >/dev/null
[[ -x "$WORK/build/diva-native-exe" ]] || fail "build failed for programs"

out=$("$WORK/build/diva-native-exe" "$REPO_ROOT/dbis/examples" 2>&1) || {
    printf '%s\n' "$out"
    fail "programs catalog"
}
case "$out" in
    *"DBIS PROGRAMS OK 26/26"*) printf '%s\n' "$out" ;;
    *) printf '%s\n' "$out"; fail "missing catalog marker" ;;
esac

printf 'PROGRAMS GATE OK\n'
