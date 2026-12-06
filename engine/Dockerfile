# Build + test image for the ondevicetranslate engine and Lua specs.
# Built per host platform: linux/arm64 (arm + arm64 builds, specs) and linux/amd64 (x64 build).
FROM debian:trixie
RUN dpkg --add-architecture armhf && apt-get update -qq && apt-get install -y -qq --no-install-recommends \
      clang lld llvm cmake make git ca-certificates python3 file \
      gcc-arm-linux-gnueabihf g++-arm-linux-gnueabihf libc6-dev-armhf-cross libstdc++-14-dev-armhf-cross \
      qemu-user luajit lua-busted lua-filesystem lua-dkjson lua-check zlib1g \
 && rm -rf /var/lib/apt/lists/*
