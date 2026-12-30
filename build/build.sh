#!/usr/bin/env bash
# Bundles src/main.luau into dist/calamity.luau with darklua, copies it to the
# root file `calamity` (the URL players load), then checks that it compiles.
# Run on a machine with nix: tools come from nixpkgs, nothing is installed.
set -euo pipefail

if [[ -z "${KYUBI_IN_NIX_SHELL:-}" ]]; then
  KYUBI_IN_NIX_SHELL=1 exec nix shell nixpkgs#darklua nixpkgs#luau -c bash "$0" "$@"
fi

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

mkdir -p dist
darklua process --config build/.darklua.json src/main.luau dist/calamity.luau
# The bundle starts with the modules, so repeat main.luau's header on top: the
# hub's reload code recognises a saved copy by it (src/core/reload.luau).
{ head -n 4 src/main.luau; cat dist/calamity.luau; } > dist/calamity.tmp
mv dist/calamity.tmp dist/calamity.luau
cp dist/calamity.luau calamity

for out in dist/calamity.luau calamity; do
  luau-compile --null "$out"
done
echo "build ok: $(wc -l < calamity) lines, $(wc -c < calamity) bytes"
