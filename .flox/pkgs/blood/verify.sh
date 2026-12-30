#!/usr/bin/env bash
#
# Check a built Blood package on this machine. Run it on macOS and on Linux
# before approving an upgrade:
#
#   flox build blood
#   bash .flox/pkgs/blood/verify.sh result-blood [VERSION]
#
# The install check in default.nix runs in the Nix sandbox, which has no system
# loader, so it never starts a portable program. This does, with /nix hidden
# (Linux, needs passwordless sudo). It writes only to a temporary directory,
# and exits 1 if any check fails.

set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd -P)
SP=$(cd "${1:?usage: verify.sh RESULT_LINK [VERSION]}" && pwd -P) || exit 1
want=${2:-}
GLIBC_MAX=2.34 # Ubuntu 22.04, Debian 12, RHEL 9
B=$SP/bin/blood
[ -x "$B" ] || { echo "no $B" >&2; exit 1; }

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export HOME=$T/home
mkdir -p "$HOME"
unset BLOOD_CC BLOOD_DB BLOOD_CACHE_DIR BLOOD_STD_STORE SDKROOT DEVELOPER_DIR XDG_CACHE_HOME

bad=0
ok() { echo "PASS  $1"; }
# shellcheck disable=SC2001 # indents every line
fail() { echo "FAIL  $1"; [ -z "${2:-}" ] || sed 's/^/        /' <<<"$2" | tail -15; bad=1; }
skip() { echo "SKIP  $1"; }
# check NAME CMD...: passes when CMD succeeds, shows its output when not.
check() { local n=$1 o; shift; if o=$("$@" 2>&1); then ok "$n"; else fail "$n" "$o"; fi; }
# has TEXT CMD...: CMD's output contains TEXT. Captured first, because
# `CMD | grep -q` can fail under pipefail when grep closes the pipe early.
has() {
  local text=$1 o
  shift
  o=$("$@" 2>&1)
  printf '%s\n' "$o"
  [[ $o == *"$text"* ]]
}
clean() { ! grep -qa /nix/store "$1"; }

echo "package $SP on $(uname -sm)"
[ -z "$want" ] || check "version is $want" has "blood $want " "$B" --version

cd "$T" && "$B" new hello >/dev/null && cd hello || exit 1
check "check, lint" sh -c "'$B' check && '$B' lint"
check "test" "$B" test
check "run" has "hello from hello" "$B" run
check "build" "$B" build hello.main -o app
check "build --dev" "$B" build --dev hello.main -o appdev

mkdir "$T/addlib" && cd "$T/addlib" || exit 1
cat >package.blood <<'X'
Package {
    name: "addlib"
    ffi: Ffi { symbols: ["add_two"] }
}
X
cat >lib.blood <<'X'
namespace addlib;

@export("add_two") pub fn add_two(a: i32, b: i32) -> i32 { a + b }
X
cat >use.c <<'X'
#include <stdio.h>
int add_two(int, int);
int main(void) { printf("sum=%d\n", add_two(2, 3)); }
X
check "build shared library" "$B" build addlib --emit cdylib -o libadd.so
check "build static library" "$B" build addlib --emit staticlib -o libadd.a
cd "$T/hello" || exit 1

if [ "$(uname)" = Darwin ]; then
  CC=$SP/libexec/cc/bin/clang
  sdk=$(grep -oE 'apple-sdk-[0-9.]+' "$B" | head -1)
  for p in app appdev; do
    check "$p starts" has "hello from hello" "./$p"
    check "$p has no /nix/store paths" clean "$p"
    got=$(otool -l "$p" | awk '/LC_BUILD_VERSION/ {f=1} f && $1 == "sdk" {print $2; exit}')
    if [ "apple-sdk-$got" = "$sdk" ]; then ok "$p uses the package's SDK ($got)"; else fail "$p uses SDK $got, package has $sdk"; fi
  done
  if [ -x /usr/bin/clang ] && /usr/bin/xcrun --show-sdk-path >/dev/null 2>&1; then
    check "own BLOOD_CC works" env BLOOD_CC=/usr/bin/clang "$B" build hello.main -o own
  else
    skip "own BLOOD_CC (no Xcode tools)"
  fi
else
  S=$SP/libexec/cc/bin/blood-cc
  CC=$S
  re=$(grep -oE '/nix/store/[^ ]*/bin/readelf' "$S" | head -1)
  # Run a command with an empty /nix, as on a machine without Nix.
  hidden() {
    # shellcheck disable=SC2016
    sudo -n unshare -m sh -c 'mount -t tmpfs none /nix && cd "$1" && shift && exec "$@"' sh "$PWD" "$@"
  }
  glibc() {
    local v
    v=$("$re" -V "$1" | grep -oE 'GLIBC_2\.[0-9.]+' | sed 's/GLIBC_//' | sort -Vu | tail -1)
    echo "needs glibc $v, limit $GLIBC_MAX"
    "$re" -W --dyn-syms "$1" | grep -oE '[a-z_0-9]+@GLIBC_2\.(3[5-9]|[4-9][0-9])[0-9.]*' | sort -u
    [ -n "$v" ] && [ "$(printf '%s\n' "$v" "$GLIBC_MAX" | sort -V | tail -1)" = "$GLIBC_MAX" ]
  }
  for p in app appdev ../addlib/libadd.so; do
    n=${p##*/}
    check "$n has no /nix/store paths" clean "$p"
    check "$n needs glibc $GLIBC_MAX at most" glibc "$p"
  done
  if sudo -n true 2>/dev/null; then
    for p in app appdev; do check "$p starts without /nix" has "hello from hello" hidden "./$p"; done
  else
    skip "start without /nix (needs passwordless sudo)"
  fi

  # blood-cc.sh recognises run and test links by Blood's temporary file
  # names. With no system loader, only a real build may warn.
  sed 's|^loader=.*|loader=/none/ld|' "$S" >"$T/noloader" && chmod +x "$T/noloader"
  "$B" new quiet >/dev/null 2>&1; cd quiet || exit 1
  msg='warning: this program will only run'
  for c in run test; do
    o=$(BLOOD_CC=$T/noloader "$B" $c 2>&1); r=$?
    if [ $r != 0 ]; then fail "$c without a system loader" "$o"
    elif grep -qF "$msg" <<<"$o"; then fail "$c must not print the portability warning" "$o"
    else ok "$c does not print the portability warning"; fi
  done
  check "build warns when it cannot be portable" has "$msg" env BLOOD_CC="$T/noloader" "$B" build quiet.main -o app
  cd ..
  plain=$(sed -n 's/^cc=//p' "$S")
  check "own BLOOD_CC wins" env BLOOD_CC="$plain" "$B" build hello.main -o own
  check "own BLOOD_CC skips the script" has "interpreter: /nix/store" "$re" -l own
fi

cd "$T/addlib" || exit 1
check "shared library works from C" sh -c "'$CC' use.c ./libadd.so -Wl,-rpath,. -o u1 && [ \"\$(./u1)\" = sum=5 ]"
check "static library works from C" sh -c "'$CC' use.c libadd.a -lm -lpthread -o u2 && [ \"\$(./u2)\" = sum=5 ]"

# macOS has a /usr/bin/git that only asks to install Xcode's tools.
if git --version >/dev/null 2>&1; then
  check "fetched package with C code" bash "$here/check-c-package.sh" "$B"
else
  skip "fetched package with C code (needs git)"
fi

[ $bad = 0 ] && echo "RESULT: pass" || echo "RESULT: FAILED"
exit $bad
