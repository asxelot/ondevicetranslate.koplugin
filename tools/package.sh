#!/bin/bash
# Usage: tools/package.sh <version>  -> dist/ondevicetranslate.koplugin-<version>.zip
set -euo pipefail
cd "$(dirname "$0")/.."
version=${1:?version}
for a in arm arm64 x64; do
  [ -x ondevicetranslate.koplugin/bin/$a/slimt-server ] || { echo "missing bin/$a/slimt-server (run engine/build.sh $a)"; exit 1; }
done
grep -q "VERSION = \"$version\"" ondevicetranslate.koplugin/main.lua || { echo "main.lua VERSION is not $version"; exit 1; }
mkdir -p dist
out=dist/ondevicetranslate.koplugin-$version.zip
rm -f "$out"
zip -qr -X "$out" ondevicetranslate.koplugin -x '*.DS_Store'
unzip -l "$out"
