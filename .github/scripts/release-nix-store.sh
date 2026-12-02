#!/usr/bin/env bash
# ============================================================================ #
#
# Free the /nix sticky disk so its post step can unmount it and save the
# snapshot. Runs as a post step, after every other step has finished.
#
#   release-nix-store.sh [trim]
#
# With `trim` (main only, the one branch that saves snapshots), first collect
# garbage once /nix is more than 75% full, down to about half. Build outputs
# are not GC roots, so a full collection would empty the cache.
#
# Then stop nix-daemon and kill anything still holding /nix: services or test
# processes left running keep the mount busy, and the unmount fails.
#
# ---------------------------------------------------------------------------- #

set -uo pipefail

if ! mountpoint -q /nix; then
  echo "/nix is not a mount point, nothing to release."
  exit 0
fi

if [ "${1:-}" = "trim" ]; then
  nix_store=/nix/var/nix/profiles/default/bin/nix-store
  [ -x "$nix_store" ] || nix_store="$(command -v nix-store || true)"
  read -r size used < <(df -B1 --output=size,used /nix | tail -1)
  if [ -n "$nix_store" ] && [ "$used" -gt $((size * 75 / 100)) ]; then
    echo "/nix is $((used * 100 / size))% full, collecting garbage."
    sudo "$nix_store" --gc --max-freed $((used - size / 2)) || true
  fi
fi

sudo systemctl stop nix-daemon.socket nix-daemon.service 2>/dev/null || true
sudo pkill -9 nix-daemon 2>/dev/null || true

if ! command -v fuser >/dev/null; then
  echo "::warning::fuser not found (psmisc); can't release processes holding /nix"
  exit 0
fi

if sudo fuser -m /nix >/dev/null 2>&1; then
  echo "Processes still using /nix:"
  sudo fuser -vm /nix || true
  sudo fuser -km /nix || true
  sleep 1
fi

if sudo fuser -m /nix >/dev/null 2>&1; then
  echo "::warning::/nix is still busy; the sticky disk snapshot may not be saved"
  sudo fuser -vm /nix || true
fi
