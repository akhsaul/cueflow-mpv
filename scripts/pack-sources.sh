#!/usr/bin/env bash
# Packs the source code everything is built from into one archive.   scripts/pack-sources.sh sources.tar.xz
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd) ARCHIVE=$(realpath -m "$1")
. "$ROOT/scripts/xorg-libs.sh"
"$ROOT/scripts/get-sources.sh"
DIR=$(mktemp -d); trap 'rm -rf "$DIR"' EXIT
while read -r name sum; do
  [ -n "$name" ] || continue
  curl -fsSL --retry 3 -o "$DIR/$name.tar.xz" "https://xorg.freedesktop.org/releases/individual/lib/$name.tar.xz"
  echo "$sum  $DIR/$name.tar.xz" | sha256sum -c --quiet
done <<<"$XORG_LIBS"
cd "$ROOT"
git ls-files --recurse-submodules -z | tar --null --no-recursion -T - --transform 's#^#cueflow-mpv/#' -cf "$DIR/all.tar"
git -C sources/libplacebo ls-files --recurse-submodules -z 3rdparty |
  tar -C sources/libplacebo --null --no-recursion -T - --ignore-failed-read --transform 's#^#cueflow-mpv/sources/libplacebo/#' -rf "$DIR/all.tar"
tar -C "$DIR" --transform 's#^#cueflow-mpv/#' -rf "$DIR/all.tar" $(cd "$DIR" && ls ./*.tar.xz | sed 's#^\./##')
xz -T0 -c "$DIR/all.tar" > "$ARCHIVE"
