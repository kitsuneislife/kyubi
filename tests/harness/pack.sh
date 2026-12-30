#!/usr/bin/env bash
# Turns the built bundle into a string module, because the plain luau CLI cannot read files.
# The source starts on line 1, so the line numbers in errors are those of dist/calamity.luau.
set -eu
cd "$(dirname "$0")/../.."
[ -f dist/calamity.luau ] || { echo "dist/calamity.luau is missing: run build/build.sh first" >&2; exit 1; }
if grep -q ']======\]' dist/calamity.luau; then echo "the bundle contains the long-string end marker" >&2; exit 1; fi
{ printf 'return [======['; cat dist/calamity.luau; printf ']======]\n'; } > tests/harness/bundle_source.luau
