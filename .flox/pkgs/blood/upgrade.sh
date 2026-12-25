#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HASHES_FILE="$SCRIPT_DIR/hashes.json"
REPO="https://github.com/anomalyco/blood"

auth_header=()
[ -n "${GITHUB_TOKEN:-}" ] \
  && auth_header=(-H "Authorization: Bearer $GITHUB_TOKEN")

current_version=$(jq -r '.version' "$HASHES_FILE")
latest_version=$(curl -sfL --retry 3 --retry-delay 5 \
  -H "Accept: application/vnd.github+json" \
  ${auth_header[@]+"${auth_header[@]}"} \
  "https://api.github.com/repos/anomalyco/blood/releases/latest" \
  | jq -r '.tag_name' | sed 's/^v//')

echo "Current: $current_version, Latest: $latest_version"

if [ "$current_version" = "$latest_version" ]; then
  echo "Already up to date"
  exit 0
fi

to_sri() {
  nix --extra-experimental-features nix-command \
    hash convert --hash-algo sha256 --to sri "$1"
}

# Each release publishes the digest of every archive.
sums=$(curl -sfL --retry 3 --retry-delay 5 \
  "$REPO/releases/download/v${latest_version}/SHA256SUMS.txt")

binary_hash() {
  local hex
  hex=$(awk -v f="blood-${latest_version}-$1.tar.gz" '$2 == f { print $1 }' <<< "$sums")
  if [ -z "$hex" ]; then
    echo "ERROR: v${latest_version} has no $1 archive" >&2
    return 1
  fi
  to_sri "$hex"
}

darwin_arm=$(binary_hash macos-arm64)
linux_arm=$(binary_hash linux-arm64)
linux_x86=$(binary_hash linux-x86_64)

# Source for re-sealing std-store on Linux (see default.nix).
src=$(to_sri "$(nix-prefetch-url --unpack \
  "$REPO/archive/refs/tags/v${latest_version}.tar.gz" 2>/dev/null)")

jq -n \
  --arg v "$latest_version" --arg s "$src" \
  --arg da "$darwin_arm" --arg la "$linux_arm" --arg lx "$linux_x86" \
  '{version: $v,
    binaries: {"aarch64-darwin": $da, "aarch64-linux": $la, "x86_64-linux": $lx},
    srcHash: $s}' > "$HASHES_FILE"

echo "Updated to $latest_version"
