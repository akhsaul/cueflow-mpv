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
# Everything in this folder except what git or a build put there. S: leave the targets of links alone.
tar -C "$ROOT" --exclude=.git --exclude=./work --exclude=./out --exclude=./samples --exclude='./cueflow-mpv-*' \
  --transform 's#^\.#cueflow-mpv#S' -cf "$DIR/all.tar" .
tar -C "$DIR" --transform 's#^#cueflow-mpv/#' -rf "$DIR/all.tar" $(cd "$DIR" && ls lib*.tar.xz)
xz -T0 -c "$DIR/all.tar" > "$ARCHIVE"
