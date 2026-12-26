#!/usr/bin/env bash
# Downloads the submodules (mpv, FFmpeg and what they need), without their history. GitHub Actions does this;
# on your own computer it is only needed for building there.
#   To free the space again: git submodule deinit --all --force
set -euo pipefail
cd "$(dirname "$0")/.."
git submodule update --init --depth 1 --jobs 4
# libplacebo reads the Vulkan headers even when it is built without Vulkan.
git -C sources/libplacebo submodule update --init --depth 1 3rdparty/{glad,fast_float,jinja,markupsafe,Vulkan-Headers}
# The tag gives mpv and FFmpeg their version number. It must be the commit this repository points to.
for name in mpv ffmpeg; do
  tag=$(git config -f .gitmodules "submodule.sources/$name.tag")
  git -C "sources/$name" fetch -q --depth 1 origin "refs/tags/$tag:refs/tags/$tag"
  [ "$(git -C "sources/$name" rev-parse "$tag^{commit}")" = "$(git -C "sources/$name" rev-parse HEAD)" ] ||
    { echo "$name: $tag is not the commit this repository points to" >&2; exit 1; }
done
