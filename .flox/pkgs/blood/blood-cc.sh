#!@bash@
# Default BLOOD_CC on Linux: Nix's Clang, but programs that need only glibc
# are linked for the system's loader, so they also run without Nix.
#
# Nix's Clang points every program at a loader in /nix/store. That is right
# for a program that uses Nix libraries, but one that needs only glibc then
# fails elsewhere with a misleading "No such file or directory".
#
# Compile steps go straight to Clang. After a link, look at the libraries
# the result needs: relink it if that is only glibc, else keep it and warn.
set -u

cc=@cc@
loader=@loader@

out=a.out
prev=
kind=program
for arg in "$@"; do
  case $prev in
    -o) out=$arg ;;
    -target | --target) arg=--target=$arg ;;
  esac
  case $arg in
    # Not a dynamic link, or not for this machine: nothing to do.
    -c | -S | -E | -r | -M | -MM | -static | -static-pie | -fsyntax-only | -v | --version | -dump* | -print-* | --print-* | '-###')
      exec "$cc" "$@"
      ;;
    --target=@arch@-*linux-gnu*) ;;
    --target=*) exec "$cc" "$@" ;;
    -shared) kind=library ;;
  esac
  prev=$arg
done

# Hold back linker messages: a relink prints them again.
messages=$("$cc" "$@" 2>&1)
status=$?
keep() {
  [ -z "$messages" ] || printf '%s\n' "$messages" >&2
  exit "$status"
}
[ "$status" = 0 ] && [ -f "$out" ] || keep

warn() {
  # `blood run` and `blood test` link here; nobody ships those.
  case $out in
    */run/.b2-link-* | */.k2-test.*) ;;
    *) printf 'warning: this %s will only run on machines with the same /nix/store files: %s\n' "$kind" "$1" >&2 ;;
  esac
}

others=
while read -r line; do
  [[ $line == *"(NEEDED)"*"["*"]" ]] || continue
  name=${line##*[}
  name=${name%]}
  case $name in
    libc.so.* | libm.so.* | libdl.so.* | libpthread.so.* | librt.so.* | libresolv.so.* | libutil.so.* | ld-linux*) ;;
    *) others+="${others:+, }$name" ;;
  esac
done < <(@readelf@ -d "$out" 2>/dev/null)

if [ -n "$others" ]; then
  warn "it needs $others"
  keep
fi

# Relative relocations would raise the oldest usable glibc to 2.36.
flags=("-Wl,-z,nopack-relative-relocs")
# So would two calls in Blood's runtime, to 2.42 (see glibc-compat.c).
flags+=("@compat@")
if [ "$kind" = program ]; then
  # The Nix sandbox has no system loader, and NixOS has only a stub that
  # links into the store. A relinked program could not start there.
  real=$(@readlink@ -f "$loader")
  if [ ! -e "$loader" ] || [[ $real == /nix/store/* ]]; then
    warn "there is no usable system loader at $loader here"
    keep
  fi
  flags+=("-Wl,--dynamic-linker=$loader")
fi

export NIX_DONT_SET_RPATH=1 NIX_DONT_SET_RPATH_@suffixSalt@=1
exec "$cc" "$@" "${flags[@]}"
