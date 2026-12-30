#!/usr/bin/env bash
# Bundles ui_entry.luau into a string module, as pack.sh does with the whole script. Needs darklua.
set -eu
cd "$(dirname "$0")/../.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
darklua process --config build/.darklua.json tests/harness/ui_entry.luau "$tmp/ui.luau"
[ -f "$tmp/ui.luau" ] || { echo "darklua wrote nothing" >&2; exit 1; }
if grep -q ']======\]' "$tmp/ui.luau"; then echo "the bundle contains the long-string end marker" >&2; exit 1; fi
{ printf 'return [======['; cat "$tmp/ui.luau"; printf ']======]\n'; } > tests/harness/ui_source.luau
