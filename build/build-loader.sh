#!/usr/bin/env bash
# Builds the loader: darklua to dist/loader.luau, then a compile check.
# Run from anywhere inside nix: nix shell nixpkgs#darklua nixpkgs#luau -c build/build-loader.sh
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p dist
darklua process src/loader.luau dist/loader.luau
luau-compile --null dist/loader.luau
luau tests/loader_spec.luau
echo "dist/loader.luau: $(wc -l < dist/loader.luau) lines"
