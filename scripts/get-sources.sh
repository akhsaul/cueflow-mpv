#!/usr/bin/env bash
# Downloads the submodules (mpv, FFmpeg and what they need), without their history, and the tags of mpv and FFmpeg.
# GitHub Actions runs this too: actions/checkout can bring submodules, but not their tags
# (https://github.com/actions/checkout/issues/435), except with their whole history.
#   To free the space again on your own computer: git submodule deinit --all --force
set -euo pipefail
cd "$(dirname "$0")/.."
git submodule update --init --recursive --depth 1 --jobs 4
# The tag gives mpv and FFmpeg their version number. It must be the commit this repository points to.
for name in mpv ffmpeg; do
  tag=$(git config -f .gitmodules "submodule.sources/$name.tag")
  git -C "sources/$name" fetch -q --depth 1 origin "refs/tags/$tag:refs/tags/$tag"
  [ "$(git -C "sources/$name" rev-parse "$tag^{commit}")" = "$(git -C "sources/$name" rev-parse HEAD)" ] ||
    { echo "$name: $tag is not the commit this repository points to" >&2; exit 1; }
done
