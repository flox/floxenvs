#!/usr/bin/env bash
# ============================================================================ #
#
# Let the flox package install over the Nix store on the /nix sticky disk.
#
# The disk brings back /nix, but the VM starts without the files the flox
# package put outside it. The package's preinstall treats a Nix database
# without those files as a foreign Nix install: it refuses, then deletes
# /nix, so every run would start with an empty store. Put back the two
# markers it checks for an earlier flox install, `/usr/bin/nix` and
# `/etc/flox-version.update` (the breadcrumb flox's uninstall leaves), so it
# reinstalls over the store and keeps it.
#
# ---------------------------------------------------------------------------- #

set -euo pipefail

if [ ! -e /nix/var/nix/db/db.sqlite ]; then
  echo "No Nix store on the sticky disk, nothing to restore."
  exit 0
fi
if [ -e /usr/bin/nix ]; then
  echo "/usr/bin/nix already present."
  exit 0
fi

# The earlier flox install registered its Nix as a GC root under
# gcroots/flox. Fall back to the newest Nix in the store.
nix=""
for root in /nix/var/nix/gcroots/flox/*; do
  candidate="/nix/store/${root##*/}/bin/nix"
  if [ -x "$candidate" ]; then
    nix="$candidate"
  fi
done
if [ -z "$nix" ]; then
  nix="$(find /nix/store -maxdepth 3 -path '/nix/store/*-nix-[0-9]*/bin/nix' 2>/dev/null | sort -V | tail -n 1 || true)"
fi
if [ -z "$nix" ]; then
  echo "::warning::No Nix binary on the sticky disk, starting cold"
  sudo find /nix -mindepth 1 -maxdepth 1 -exec rm -rf {} +
  exit 0
fi

echo "Restoring the earlier flox install with $nix"
sudo ln -s "$nix" /usr/bin/nix
sudo mkdir -p /usr/share/nix
echo "sticky-disk" | sudo tee /etc/flox-version.update >/dev/null
