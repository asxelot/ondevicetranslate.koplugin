#!/bin/bash
# Usage: tools/test.sh [busted args / spec files]   (runs in the linux/arm64 dev image)
set -eu
cd "$(dirname "$0")/.."
KO=${KOREADER_DIR:-$HOME/work/sandbox/koreader}
docker build -q --platform linux/arm64 -t ondevicetranslate-dev:arm64 engine >/dev/null
docker run --rm --platform linux/arm64 -v "$PWD":/w -v "$KO/base/ffi":/koreader/base/ffi:ro -w /w \
  ondevicetranslate-dev:arm64 busted "$@"
