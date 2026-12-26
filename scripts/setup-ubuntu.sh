#!/usr/bin/env bash
# Build tools for scripts/build.sh on Ubuntu 22.04. An old system on purpose: the result runs on it and on anything newer.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -qy --no-install-recommends \
  ca-certificates curl git xz-utils zstd patchelf gcc g++ make cmake ninja-build nasm pkg-config python3 python3-pip \
  libssl-dev libasound2-dev libpulse-dev libva-dev libdrm-dev libegl-dev libgl-dev \
  libx11-dev libxext-dev libxfixes-dev libxrandr-dev x11proto-dev
pip3 install -q 'meson==1.9.1'
