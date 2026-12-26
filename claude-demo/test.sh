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
command_exists gum

echo ">>> claude version: $(claude --version)"
echo ">>> gum version: $(gum --version)"

# The demo installs one agent plugin; `claude` must hand it to
# Claude Code through flox-agent.
plugins="$(claude plugin list)"
echo "$plugins"
if ! grep -q "flox@" <<<"$plugins"; then
  echo "Error: flox plugin not loaded."
  exit 1
fi
echo ">>> flox plugin loaded"

# flox/claude's first-activation hint counts the demo's plugin.
# A fresh copy of this environment starts with an empty cache,
# and `script` gives the hook the terminal it prints to.
expected="This environment starts Claude Code with 1 agent plugin: type 'claude'."
src="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/.flox"
scratch="$(mktemp -d)"
trap 'rm -rf -- "${scratch:?}"' EXIT
mkdir -p "$scratch/.flox/env"
cp "$src/env.json" "$scratch/.flox/"
cp "$src/env/manifest.toml" "$src/env/manifest.lock" "$scratch/.flox/env/"
if script --version 2>/dev/null | grep -q util-linux; then
  out="$(SHELL="$BASH" script -q -e -c "flox activate -d '$scratch' -- true" /dev/null </dev/null 2>&1)" || true
else
  out="$(script -q /dev/null flox activate -d "$scratch" -- true </dev/null 2>&1)" || true
fi
if ! grep -qF "$expected" <<<"$out"; then
  echo "Error: expected the hint '$expected' on the first activation:"
  echo "$out"
  exit 1
fi
echo ">>> first activation in a terminal: $expected"

echo ">>> claude-demo environment is working"
