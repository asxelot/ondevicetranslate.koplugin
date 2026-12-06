#!/bin/sh
# Static checks with luacheck, using KOReader's rules (.luacheckrc), in the dev image.
set -eu
cd "$(dirname "$0")/.."
docker build -q --platform linux/arm64 -t ondevicetranslate-dev:arm64 engine >/dev/null
docker run --rm --platform linux/arm64 -v "$PWD":/w -w /w ondevicetranslate-dev:arm64 \
    luacheck --no-color ondevicetranslate.koplugin spec
