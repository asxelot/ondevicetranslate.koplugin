#!/bin/bash
# Usage: engine/build.sh <arm|arm64|x64>   -> ondevicetranslate.koplugin/bin/<arch>/slimt-server
set -eu
cd "$(dirname "$0")/.."
arch=$1
case $arch in arm|arm64) plat=linux/arm64 tag=arm64;; x64) plat=linux/amd64 tag=amd64;; *) echo "bad arch"; exit 2;; esac
docker build -q --platform $plat -t ondevicetranslate-dev:$tag engine >/dev/null
docker run --rm --platform $plat -v "$PWD":/w ondevicetranslate-dev:$tag bash /w/engine/scripts/build-inner.sh "$arch"
