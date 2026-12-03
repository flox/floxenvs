#!/usr/bin/env bash

set -eo pipefail

command_exists() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "Error: '$1' command not found."
    return 1
  fi
  echo ">>> '$1' command exists"
}

command_exists claude
command_exists flox-agent

# `claude` must be the activation's wrapper, not claude-code
# itself, or sessions start without the environment's plugins.
wrapper="$FLOX_ENV_CACHE/claude/bin/claude"
if [ "$(command -v claude)" != "$wrapper" ]; then
  echo "Error: 'claude' resolves to $(command -v claude), not $wrapper"
  exit 1
fi
echo ">>> claude resolves to the flox-agent wrapper"

# --version goes through `flox-agent launch claude`, so a
# wrapper that finds itself instead of claude-code loops here
# rather than printing a version.
echo ">>> claude version: $(claude --version)"
echo ">>> flox-agent version: $(flox-agent version)"

# The first activation in a terminal prints a two-line hint, once
# per environment. Check it on a fresh copy of this environment,
# whose cache starts empty, with `script` as the terminal.
hint="This environment starts Claude Code"
src="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/.flox"
scratch="$(mktemp -d)"
trap 'rm -rf -- "${scratch:?}"' EXIT
mkdir -p "$scratch/.flox/env"
cp "$src/env.json" "$scratch/.flox/"
cp "$src/env/manifest.toml" "$src/env/manifest.lock" "$scratch/.flox/env/"
marker="$scratch/.flox/cache/claude/hint-shown"
wrapper="$scratch/.flox/cache/claude/bin/claude"

# Runs "$@" on a pseudo-terminal. util-linux `script` takes a
# command string for $SHELL; the BSD one on macOS takes argv.
on_tty() {
  if script --version 2>/dev/null | grep -q util-linux; then
    SHELL="$BASH" script -q -e -c "$(printf '%q ' "$@")" /dev/null
  else
    script -q /dev/null "$@"
  fi </dev/null
}

# Sets $out to the output of "$@", which must succeed.
capture() {
  if ! out="$("$@" 2>&1)"; then
    echo "Error: '$*' failed:"
    echo "$out"
    exit 1
  fi
}

# No terminal, as in CI, scripts and agents' shells: no hint, and
# no marker, so the person still gets the hint later.
capture flox activate -d "$scratch" -- true </dev/null
if grep -q "$hint" <<<"$out" || [ -e "$marker" ]; then
  echo "Error: hint shown or marker written without a terminal:"
  echo "$out"
  exit 1
fi
echo ">>> no hint without a terminal"

# First activation in a terminal: the hint goes to stderr, so the
# command's stdout is untouched, and the marker is written.
# shellcheck disable=SC2016  # $1 is for the inner bash
capture on_tty bash -c 'flox activate -d "$1" -- echo ok >"$1/stdout"' _ "$scratch"
if ! grep -q "$hint" <<<"$out" || [ ! -e "$marker" ] \
    || [ "$(cat "$scratch/stdout")" != "ok" ]; then
  echo "Error: no hint on stderr, or no marker, on the first activation in a terminal:"
  echo "$out"
  exit 1
fi
echo ">>> hint on the first activation in a terminal:"
grep -oE "($hint|Run 'flox-agent list').*" <<<"$out" | tr -d '\r' | sed 's/^/      /'

# Later activations in a terminal stay quiet. The hook rewrites the
# wrapper whenever it runs, so a new inode shows that it ran, rather
# than this activation attaching to the previous one while flox
# still tears that down.
before="$(ls -i "$wrapper")"
for _ in 1 2 3 4 5; do
  capture on_tty flox activate -d "$scratch" -- true
  if grep -q "$hint" <<<"$out"; then
    echo "Error: hint shown again:"
    echo "$out"
    exit 1
  fi
  [ "$(ls -i "$wrapper")" = "$before" ] || break
  sleep 1
done
if [ "$(ls -i "$wrapper")" = "$before" ]; then
  echo "Error: hook.on-activate did not run on the later activations"
  exit 1
fi
echo ">>> no hint on a later activation"

echo ">>> claude environment is working"
