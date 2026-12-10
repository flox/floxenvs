# Floxenvs local development recipes.
# Requires: just (installed via .flox/env/manifest.toml)
#
# Run `just` with no arguments to see this listing.

# Show available recipes with their descriptions and arguments
_default:
    @just --list --unsorted --list-heading $'Available recipes:\n  Run with: just <recipe> [args...]\n\n'

# Discover environments and output CI matrix JSON
discover-envs:
    bash scripts/discover-envs.sh

# Table of all environments with metadata
list-envs:
    bash scripts/discover-envs.sh --list

# Validate all manifests parse correctly
validate:
    bash scripts/discover-envs.sh --validate

# Generate per-env devcontainer configs into .devcontainer/
generate-devcontainers:
    nix run .#generate-devcontainers

# Verify every env has a devcontainer.json or explicit skip
check-devcontainers-coverage:
    nix run .#check-devcontainers-coverage

# ── Audit pipeline (Plan B) ─────────────────────────────

# List every <kind>:<name>.
audit-list:
    bash scripts/list-items.sh

# Lint meta.yaml for a single item.
audit-meta-lint kind name:
    REPO_ROOT="$(pwd)" bash scripts/lint-meta.sh {{ kind }} {{ name }}

# Run the full audit pipeline for a single item.
audit-item kind name:
    REPO_ROOT="$(pwd)" bash scripts/run-audit.sh {{ kind }} {{ name }}

# Run all unit tests for the audit shell scripts.
audit-test:
    @set -e; \
    for t in scripts/test/*.test.sh; do \
      echo "── $$t"; bash "$$t"; \
    done
