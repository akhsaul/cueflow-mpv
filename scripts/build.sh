#!/usr/bin/env bash
# Builds libmpv with FFmpeg inside, and small ffmpeg and ffprobe programs, for the system this runs on.
# Result: out/<platform>-x64.  JOBS sets the number of compilers at a time, WORK the folder for sources and objects.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
case $(uname -s) in
  Linux) PLATFORM=linux EXE= ;;
  MINGW* | MSYS*) PLATFORM=windows EXE=.exe ;;
  *) echo "Unsupported system: $(uname -s)" >&2; exit 1 ;;
esac
[ "$(uname -m)" = x86_64 ] || { echo "Only x86_64 is supported" >&2; exit 1; }
. "$ROOT/versions.sh"
. "$ROOT/features/ffmpeg.sh"
. "$ROOT/features/mpv.sh"

TARGET=$PLATFORM-x64
WORK=${WORK:-$ROOT/work}/$TARGET
# Paths end up in .pc files, which Windows programs read: D:/a instead of /d/a.
[ $PLATFORM = linux ] || WORK=$(cygpath -m "$WORK")
SRC=$WORK/src PREFIX=$WORK/prefix DONE=$WORK/done OUT=$ROOT/out/$TARGET
JOBS=${JOBS:-$(nproc)}
mkdir -p "$SRC" "$PREFIX/lib/pkgconfig" "$DONE"

export PKG_CONFIG_PATH=$PREFIX/lib/pkgconfig
export CFLAGS="-O2 -fPIC -ffunction-sections -fdata-sections -I$PREFIX/include"
export CXXFLAGS=$CFLAGS
export LDFLAGS="-L$PREFIX/lib -Wl,--gc-sections"
if [ $PLATFORM = windows ]; then
  # -static: only DLLs that Windows itself has are needed afterwards.
  export CFLAGS="${CFLAGS/-fPIC /}" LDFLAGS="$LDFLAGS -static"
  export CXXFLAGS=$CFLAGS
fi

say() { [ -n "${GITHUB_ACTIONS:-}" ] && echo "::endgroup::" && echo "::group::$*" || echo "=== $*"; }
source_line() { awk -v n="$1" '$1 == n' <<<"$SOURCES"; }

# Downloads the tag of a source and checks that it is the expected commit.
fetch() {
  local name tag commit url
  read -r name tag commit url <<<"$(source_line "$1")"
  if [ ! -d "$SRC/$name/.git" ] || [ "$(git -C "$SRC/$name" rev-parse HEAD 2>/dev/null)" != "$commit" ]; then
    rm -rf "${SRC:?}/$name"
    git -c init.defaultBranch=main init -q "$SRC/$name"
    git -C "$SRC/$name" fetch -q --depth 1 "$url" "refs/tags/$tag:refs/tags/$tag"
    git -C "$SRC/$name" -c advice.detachedHead=false checkout -q "$tag"
  fi
  [ "$(git -C "$SRC/$name" rev-parse HEAD)" = "$commit" ] || { echo "$name $tag is not commit $commit any more" >&2; exit 1; }
}

# What a static library needs in turn must be visible to everything that links it.
publish_private() {
  local f
  for f in "$PREFIX"/lib/pkgconfig/*.pc; do
    awk '
      /^Libs:/ { libs = libs substr($0, 6); next }            /^Libs.private:/ { libs = libs substr($0, 14); next }
      /^Requires:/ { req = req sep substr($0, 10); sep = ","; next }
      /^Requires.private:/ { req = req sep substr($0, 18); sep = ","; next }
      { print }
      END { if (req ~ /[^ ,]/) print "Requires:" req; print "Libs:" libs }' "$f" > "$f.new"
    # A C++ library from inside the package, not the one of the computer.
    [ $PLATFORM = linux ] && sed -i '/^Libs:/ s/-lstdc++/-l:libstdc++.a/g' "$f.new"
    mv "$f.new" "$f"
  done
}

# once NAME COMMAND…: skips what an earlier run finished, unless its version, its function or the lists changed.
once() {
  local name=$1 key; shift
  key=$( { source_line "$name"; declare -f "$1"; echo "$* $CFLAGS $LDFLAGS"; [ "$name" = ffmpeg ] && echo "${FFMPEG_FEATURES[@]}"; echo "${PREVIOUS:-}"; } | sha256sum | cut -c1-16)
  PREVIOUS=$key
  [ -e "$DONE/$name-$key" ] && return
  say "$name"
  "$@"
  publish_private
  rm -f "$DONE/$name-"*
  touch "$DONE/$name-$key"
}

meson_lib() {
  local name=$1; shift
  fetch "$name"
  [ "$name" = libplacebo ] && git -C "$SRC/$name" submodule update -q --init --depth 1 3rdparty/glad 3rdparty/fast_float 3rdparty/jinja 3rdparty/markupsafe
  rm -rf "$SRC/$name/_build"
  meson setup "$SRC/$name/_build" "$SRC/$name" --prefix "$PREFIX" --libdir lib --buildtype release \
    --default-library static --wrap-mode nodownload "$@"
  meson compile -C "$SRC/$name/_build" -j "$JOBS"
  meson install -C "$SRC/$name/_build" --quiet
}

build_zlib() {
  fetch zlib
  cmake -S "$SRC/zlib" -B "$SRC/zlib/_build" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$PREFIX" \
    -DCMAKE_INSTALL_LIBDIR=lib -DZLIB_BUILD_SHARED=OFF -DZLIB_BUILD_TESTING=OFF
  cmake --build "$SRC/zlib/_build" -j "$JOBS"
  cmake --install "$SRC/zlib/_build" >/dev/null
  # zlib names its static library differently on Windows.
  local f; for f in zs zlibstatic; do [ ! -e "$PREFIX/lib/lib$f.a" ] || cp "$PREFIX/lib/lib$f.a" "$PREFIX/lib/libz.a"; done
  printf 'Name: zlib\nDescription: zlib\nVersion: 1.3.2\nCflags: -I%s/include\nLibs: -L%s/lib -lz\n' "$PREFIX" "$PREFIX" > "$PREFIX/lib/pkgconfig/zlib.pc"
}

build_nvcodec() { fetch nvcodec; make -C "$SRC/nvcodec" PREFIX="$PREFIX" install >/dev/null; }

build_xorg() {
  local name sum
  while read -r name sum; do
    [ -n "$name" ] || continue
    curl -fsSL --retry 3 -o "$SRC/$name.tar.xz" "https://xorg.freedesktop.org/releases/individual/lib/$name.tar.xz"
    echo "$sum  $SRC/$name.tar.xz" | sha256sum -c --quiet
    rm -rf "${SRC:?}/$name"; tar --no-same-owner -xf "$SRC/$name.tar.xz" -C "$SRC"
    (cd "$SRC/$name" && ./configure -q --prefix="$PREFIX" --libdir="$PREFIX/lib" --disable-shared --enable-static --with-pic && make -s -j "$JOBS" install)
  done <<<"$XORG_LIBS"
}

build_openssl() {
  # The static OpenSSL of the build system. Naming the .a keeps the linker from choosing the shared one.
  local dir version
  dir=$(PKG_CONFIG_PATH= pkg-config --variable=libdir openssl)
  version=$(PKG_CONFIG_PATH= pkg-config --modversion openssl)
  printf 'Name: openssl\nDescription: static OpenSSL\nVersion: %s\nLibs: %s/libssl.a %s/libcrypto.a -ldl -lpthread\n' \
    "$version" "$dir" "$dir" > "$PREFIX/lib/pkgconfig/openssl.pc"
}

build_ffmpeg() {
  fetch ffmpeg
  rm -rf "$SRC/ffmpeg/_build"; mkdir "$SRC/ffmpeg/_build"
  local more=(); [ $PLATFORM = linux ] && more+=(--enable-pic)
  (
    cd "$SRC/ffmpeg/_build"
    ../configure --prefix="$PREFIX" --enable-static --disable-shared --fatal-warnings --pkg-config=pkg-config \
      --extra-cflags="$CFLAGS" --extra-ldflags="$LDFLAGS" "${more[@]}" "${FFMPEG_FEATURES[@]}" ||
      { tail -40 ffbuild/config.log; exit 1; }
    make -s -j "$JOBS"
    make -s install
  )
}

build_mpv() {
  fetch mpv
  # Nothing of FFmpeg and the others is visible outside, so it cannot get mixed up with a copy the process already has.
  local link=(-Wl,--exclude-libs,ALL)
  [ $PLATFORM = linux ] && link+=(-static-libgcc)
  rm -rf "$SRC/mpv/_build"
  LDFLAGS="$LDFLAGS ${link[*]}" meson setup "$SRC/mpv/_build" "$SRC/mpv" --prefix "$PREFIX" --libdir lib --buildtype release \
    --default-library shared --wrap-mode nodownload $([ $PLATFORM = windows ] && echo -Dprefer_static=true) "${MPV_FEATURES[@]}"
  meson compile -C "$SRC/mpv/_build" -j "$JOBS"
  meson install -C "$SRC/mpv/_build" --quiet
}

NO_FONTS=(-Drequire-system-font-provider=false -D{fontconfig,directwrite,libunibreak,test,compare,profile,fuzz,checkasm}=disabled)
once zlib build_zlib
once nvcodec build_nvcodec
if [ $PLATFORM = linux ]; then once xorg build_xorg; once openssl build_openssl; fi
once dav1d meson_lib dav1d -Denable_tools=false -Denable_tests=false
once freetype meson_lib freetype -D{brotli,bzip2,harfbuzz,png,tests}=disabled -Dzlib=system
once fribidi meson_lib fribidi -D{docs,bin,tests}=false
once harfbuzz meson_lib harfbuzz -Dauto_features=disabled -Dfreetype=enabled
# CueFlow draws subtitles itself; mpv cannot be built without libass, so it comes without fonts.
once libass meson_lib libass "${NO_FONTS[@]}"
once libplacebo meson_lib libplacebo -Dauto_features=disabled -Dopengl=enabled -D{demos,tests}=false
once ffmpeg build_ffmpeg
once mpv build_mpv

say "Collecting $TARGET"
rm -rf "$OUT"; mkdir -p "$OUT/licenses"
if [ $PLATFORM = linux ]; then cp -L "$PREFIX/lib/libmpv.so.2" "$OUT/"; else cp "$PREFIX/bin/libmpv-2.dll" "$OUT/"; fi
cp "$PREFIX/bin/ffmpeg$EXE" "$PREFIX/bin/ffprobe$EXE" "$OUT/"
strip --strip-unneeded "$OUT"/{libmpv*,ffmpeg$EXE,ffprobe$EXE}
"$ROOT/scripts/check-libraries.sh" "$OUT"

while read -r name _; do
  [ -n "$name" ] || continue
  for f in "$SRC/$name"/{COPYING*,LICENSE*,Copyright}; do [ -f "$f" ] && cp "$f" "$OUT/licenses/$name-${f##*/}"; done
done <<<"$SOURCES"
if [ $PLATFORM = linux ]; then
  for f in "$SRC"/libX*/COPYING; do d=${f%/*}; cp "$f" "$OUT/licenses/${d##*/}-COPYING"; done
  cp /usr/share/doc/libssl-dev/copyright "$OUT/licenses/openssl-copyright"
fi
{
  echo "libmpv, ffmpeg and ffprobe for CueFlow ($TARGET), GPL version 3 or later"
  echo; echo "Built from:"; awk 'NF { print "  " $1, $2, $3, $4 }' <<<"$SOURCES"
  if [ $PLATFORM = linux ]; then awk 'NF { print "  " $1, "https://xorg.freedesktop.org/releases/individual/lib/" $1 ".tar.xz" }' <<<"$XORG_LIBS"; echo "  openssl $(pkg-config --modversion openssl) of $(. /etc/os-release; echo "$PRETTY_NAME")"; fi
  echo; echo "Build scripts: commit $(git -C "$ROOT" rev-parse HEAD 2>/dev/null || echo unknown)"
} > "$OUT/BUILD-INFO.txt"
(cd "$OUT" && sha256sum libmpv* ffmpeg$EXE ffprobe$EXE > SHA256SUMS)
[ -z "${GITHUB_ACTIONS:-}" ] || echo "::endgroup::"
ls -l "$OUT"
