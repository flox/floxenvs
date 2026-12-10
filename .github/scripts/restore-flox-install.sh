#!/usr/bin/env bash
# ============================================================================ #
#
# Let the flox package install over the Nix store on the /nix sticky disk.
#
# The disk brings back /nix, but the VM starts without the files the flox
# package put outside it. The package's preinstall treats a Nix database
# with no Nix it can find as a foreign install: it refuses, then deletes
# /nix, so every run would start with an empty store.
#
# Point the default profile at a Nix package from the store. The preinstall
# accepts a Nix there, keeps it to import the new closure with, and installs
# over the store. Nothing goes on PATH, so install-flox-action still installs
# the package instead of taking its "Nix already installed" path.
#
# ---------------------------------------------------------------------------- #

set -euo pipefail

if [ ! -e /nix/var/nix/db/db.sqlite ]; then
  echo "No Nix store on the sticky disk, nothing to restore."
  exit 0
fi
profile=/nix/var/nix/profiles/default
if [ -e "$profile/bin/nix" ]; then
  echo "$profile already has a Nix."
  exit 0
fi

# The newest Nix package in the store, ordered by version, not by hash.
nix_pkg="$(
  for dir in /nix/store/*-nix-[0-9]*; do
    if [ -x "$dir/bin/nix" ]; then
      printf '%s\t%s\n' "${dir#/nix/store/*-}" "$dir"
    fi
  done | sort -V | tail -n 1 | cut -f 2
)"

if [ -z "$nix_pkg" ]; then
  echo "::warning::No Nix package on the sticky disk, starting cold"
  sudo find /nix -mindepth 1 -maxdepth 1 -exec rm -rf {} +
  exit 0
fi

echo "Restoring the earlier flox install with $nix_pkg"
sudo rm -f "$profile"
sudo ln -s "$nix_pkg" "$profile"
# The preinstall stashes this Nix under /usr/share/nix.
sudo mkdir -p /usr/share/nix
# Move the earlier install's GC roots aside, as the preinstall does on an
# upgrade, so the postinstall drops them once the new ones are in place.
if [ -d /nix/var/nix/gcroots/flox ]; then
  sudo mv /nix/var/nix/gcroots/flox "/nix/var/nix/gcroots/flox-$(date +%s)"
fi
