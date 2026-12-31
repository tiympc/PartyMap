#!/bin/sh
# Builds dist/PartyMap-<version>.zip with everything a player needs, but only if every test passes.
set -eu
cd "$(dirname "$0")/.."
version=$(sed -n 's/^## Version: //p' PartyMap/PartyMap.toc)
grep -q "ns.version = \"$version\"" PartyMap/Core.lua || { echo "Core.lua and PartyMap.toc disagree on the version" >&2; exit 1; }
lua=$(command -v texlua || command -v lua) || { echo "The tests need texlua or lua" >&2; exit 1; }
"$lua" tests/run.lua || { echo "Not packaged: a test failed" >&2; exit 1; }
rm -rf dist && mkdir -p dist/PartyMap
cp PartyMap/PartyMap.toc PartyMap/*.lua PartyMap/*.tga README.md LICENSE dist/PartyMap/
(cd dist && zip -qrX "PartyMap-$version.zip" PartyMap)
rm -r dist/PartyMap
echo "dist/PartyMap-$version.zip"
