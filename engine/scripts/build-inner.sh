#!/bin/bash
# Runs inside the dev image. Usage: build-inner.sh <arch>
set -euo pipefail
arch=$1
SLIMT_REPO=https://github.com/DavidVentura/slimt.git
SLIMT_REV=fdc0f98706b193bf17cb419f2fe08bf1d9913607
src=/w/engine/.src/slimt
if [ ! -d "$src/.git" ]; then
  git clone -q --recursive "$SLIMT_REPO" "$src"
fi
git -C "$src" checkout -q -f "$SLIMT_REV"
git -C "$src" submodule update -q --init --recursive
git -C "$src" clean -q -fd -e '/build-*'
for p in /w/engine/patches/*.patch; do git -C "$src" apply "$p"; done
neon=OFF; [ "$arch" != x64 ] && neon=ON
build=$src/build-$arch
cmake -S "$src" -B "$build" -DCMAKE_TOOLCHAIN_FILE=/w/engine/toolchains/$arch.cmake \
  -DCMAKE_BUILD_TYPE=Release -DUSE_NEON=$neon -DBUILD_SHARED=OFF -DCMAKE_POLICY_VERSION_MINIMUM=3.5 >"$build.cmake.log" 2>&1 \
  || { tail -30 "$build.cmake.log"; exit 1; }
cmake --build "$build" --target slimt_cli -j"$(nproc)" >"$build.build.log" 2>&1 \
  || { grep -E "error|undefined" "$build.build.log" | head -30; exit 1; }
out=/w/ondevicetranslate.koplugin/bin/$arch
mkdir -p "$out"
llvm-strip -o "$out/slimt-server" "$build/app/slimt-cli"
chmod +x "$out/slimt-server"
file "$out/slimt-server"
ls -la "$out/slimt-server"
