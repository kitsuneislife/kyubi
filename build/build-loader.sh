#!/usr/bin/env bash
# Builds the loader: darklua to dist/loader.luau, then a compile check.
# Tools come from nixpkgs (the script enters a nix shell itself), as in build.sh.
set -euo pipefail
if [[ -z "${KYUBI_IN_NIX_SHELL:-}" ]]; then
  KYUBI_IN_NIX_SHELL=1 exec nix shell nixpkgs#darklua nixpkgs#luau -c bash "$0" "$@"
fi
cd "$(dirname "$0")/.."
mkdir -p dist
darklua process src/loader.luau dist/loader.luau
luau-compile --null dist/loader.luau
luau tests/loader_spec.luau
echo "dist/loader.luau: $(wc -l < dist/loader.luau) lines"
