#!/usr/bin/env bash
#
# check-c-package.sh BLOOD: build and run a program that uses a fetched Blood
# package with C code. default.nix and verify.sh both run this.
#
# Blood lets a fetched package's C code read only headers in standard system
# folders or in the compiler's own install folder. Nix keeps headers elsewhere,
# so default.nix lays out a folder that Blood accepts. Needs git, not network:
# a package from a local Git repository counts as fetched.

set -euo pipefail

B=${1:?usage: check-c-package.sh BLOOD}
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export HOME=$T/home GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME" "$T/cdep" "$T/app/src"

cd "$T/cdep"
cat >package.blood <<'EOF'
Package {
    name: "cdep"
    src: "."
    ffi: Ffi {
        symbols: ["cdep_add"]
        macos: Link { c_sources: ["cdep.c"] }
        linux: Link { c_sources: ["cdep.c"] }
    }
}
EOF
cat >cdep.blood <<'EOF'
namespace cdep;

pub extern service C {
    fn cdep_add(a: i32, b: i32) -> i32 = "cdep_add";
}
EOF
# One header from each place: Clang, libc and, on Linux, the kernel.
cat >cdep.c <<'EOF'
#include <errno.h>
#include <stdarg.h>
#include <stdio.h>
#ifdef __linux__
#include <linux/types.h>
#endif
int cdep_add(int a, int b) { return a < 0 ? -EINVAL : a + b; }
EOF
git init -q .
git add .
git -c user.name=check -c user.email=check@localhost commit -q -m init
rev=$(git rev-parse HEAD)

cd "$T/app"
cat >package.blood <<EOF
Package {
    name: "app"
    entry: "app.main"
    caps: [.Stdio]
    deps: [Dep { name: "cdep", source: .Git { url: "file://$T/cdep", rev: "$rev" }, allow_ffi: true }]
}
EOF
cat >src/main.blood <<'EOF'
namespace app;

pub fn main() needs { std.sys.Stdio } fails { std.sys.IoError } {
    let sum = provide { cdep.C } { cdep.C.cdep_add(2, 3) }
    std.sys.Stdio.write_out("sum=${sum}\n")?
}
EOF
"$B" pkg lock
"$B" build app.main -o app
out=$(./app)
echo "$out"
[ "$out" = sum=5 ]
