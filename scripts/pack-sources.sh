#!/usr/bin/env bash
# Packs the source code everything is built from into one archive.   scripts/pack-sources.sh sources.tar.xz
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd) ARCHIVE=$(realpath -m "$1")
. "$ROOT/versions.sh"
DIR=$(mktemp -d); trap 'rm -rf "$DIR"' EXIT
mkdir "$DIR/sources"; cd "$DIR/sources"
while read -r name tag commit url; do
  [ -n "$name" ] || continue
  git -c advice.detachedHead=false clone -q --depth 1 --branch "$tag" "$url" "$name"
  [ "$(git -C "$name" rev-parse HEAD)" = "$commit" ] || { echo "$name $tag is not commit $commit any more" >&2; exit 1; }
  [ "$name" != libplacebo ] || git -C "$name" submodule update -q --init --depth 1 3rdparty/glad 3rdparty/fast_float 3rdparty/jinja 3rdparty/markupsafe
done <<<"$SOURCES"
while read -r name sum; do
  [ -n "$name" ] || continue
  curl -fsSLO --retry 3 "https://xorg.freedesktop.org/releases/individual/lib/$name.tar.xz"
  echo "$sum  $name.tar.xz" | sha256sum -c --quiet
done <<<"$XORG_LIBS"
git -C "$ROOT" archive --prefix=cueflow-mpv/ HEAD | tar -x
find . -name .git -prune -exec rm -rf {} +
tar -C "$DIR" -cJf "$ARCHIVE" sources
