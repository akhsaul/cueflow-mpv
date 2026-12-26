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
. "$ROOT/scripts/xorg-libs.sh"
. "$ROOT/features/ffmpeg.sh"
. "$ROOT/features/mpv.sh"

TARGET=$PLATFORM-x64
WORK=${WORK:-$ROOT/work}/$TARGET
# Paths end up in .pc files, which Windows programs read: D:/a instead of /d/a.
[ $PLATFORM = linux ] || WORK=$(cygpath -m "$WORK")
SRC=$ROOT/sources BUILD=$WORK/build PREFIX=$WORK/prefix DONE=$WORK/done OUT=$ROOT/out/$TARGET
JOBS=${JOBS:-$(nproc)}
mkdir -p "$BUILD" "$PREFIX/lib/pkgconfig" "$DONE"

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
# The commit of a submodule, and the tag it was taken from.
commit_of() { git -C "$ROOT" ls-files -s "sources/$1" | awk '{ print $2 }'; }
setting_of() { git -C "$ROOT" config -f .gitmodules "submodule.sources/$1.$2"; }
SOURCES=$(git -C "$ROOT" config -f .gitmodules --get-regexp '\.path$' | sed 's#.*sources/##')

# What a static library needs in turn must be visible to everything that links it.
publish_private() {
  local f
  for f in "$PREFIX"/lib/pkgconfig/*.pc; do
    [ -e "$f" ] || continue
    awk '
      # Adds a list of packages without the commas around it: an empty name between commas is an error.
      function need(list) { gsub(/^[ ,]+|[ ,]+$/, "", list); if (list != "") { req = req sep list; sep = ", " } }
      /^Libs:/ { libs = libs substr($0, 6); next }            /^Libs.private:/ { libs = libs substr($0, 14); next }
      /^Requires:/ { need(substr($0, 10)); next }            /^Requires.private:/ { need(substr($0, 18)); next }
      { print }
      END { if (req != "") print "Requires: " req; print "Libs:" libs }' "$f" > "$f.new"
    # A C++ library from inside the package, not the one of the computer.
    [ $PLATFORM = linux ] && sed -i '/^Libs:/ s/-lstdc++/-l:libstdc++.a/g' "$f.new"
    mv "$f.new" "$f"
  done
}

# once NAME COMMAND…: skips what an earlier run finished, unless its version, its function or the lists changed.
once() {
  local name=$1 key; shift
  key=$( { commit_of "$name"; declare -f "$1"; echo "$* $CFLAGS $LDFLAGS"; [ "$name" = ffmpeg ] && echo "${FFMPEG_FEATURES[@]}"; [ "$name" = xorg ] && echo "$XORG_LIBS"; [ "$name" = mpv ] && echo "${MPV_FEATURES[@]}" && cat "$ROOT"/patches/mpv-*.patch; echo "${PREVIOUS:-}"; } | sha256sum | cut -c1-16)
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
  rm -rf "${BUILD:?}/$name"
  meson setup "$BUILD/$name" "$SRC/$name" --prefix "$PREFIX" --libdir lib --buildtype release \
    --default-library static --wrap-mode nodownload "$@"
  meson compile -C "$BUILD/$name" -j "$JOBS"
  meson install -C "$BUILD/$name" --quiet
}

build_zlib() {
  rm -rf "${BUILD:?}/zlib"
  cmake -S "$SRC/zlib" -B "$BUILD/zlib" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$PREFIX" \
    -DCMAKE_INSTALL_LIBDIR=lib -DZLIB_BUILD_SHARED=OFF -DZLIB_BUILD_TESTING=OFF
  cmake --build "$BUILD/zlib" -j "$JOBS"
  cmake --install "$BUILD/zlib" >/dev/null
  # zlib names its static library differently on Windows.
  local f; for f in zs zlibstatic; do [ ! -e "$PREFIX/lib/lib$f.a" ] || cp "$PREFIX/lib/lib$f.a" "$PREFIX/lib/libz.a"; done
  printf 'Name: zlib\nDescription: zlib\nVersion: 1.3.2\nCflags: -I%s/include\nLibs: -L%s/lib -lz\n' "$PREFIX" "$PREFIX" > "$PREFIX/lib/pkgconfig/zlib.pc"
}

build_nvcodec() { make -C "$SRC/nvcodec" PREFIX="$PREFIX" install >/dev/null; }

build_xorg() {
  local name sum
  while read -r name sum; do
    [ -n "$name" ] || continue
    curl -fsSL --retry 3 -o "$BUILD/$name.tar.xz" "https://xorg.freedesktop.org/releases/individual/lib/$name.tar.xz"
    echo "$sum  $BUILD/$name.tar.xz" | sha256sum -c --quiet
    rm -rf "${BUILD:?}/$name"; tar --no-same-owner -xf "$BUILD/$name.tar.xz" -C "$BUILD"
    (cd "$BUILD/$name" && ./configure -q --prefix="$PREFIX" --libdir="$PREFIX/lib" --disable-shared --enable-static --with-pic && make -s -j "$JOBS" install)
    # Next to the libraries, because a later run may find only those.
    mkdir -p "$PREFIX/licenses"; cp "$BUILD/$name/COPYING" "$PREFIX/licenses/$name-COPYING"
  done <<<"$XORG_LIBS"
}

build_openssl() {
  # The static OpenSSL of the build system. -l:NAME.a keeps the linker from choosing the shared one, and FFmpeg's
  # configure puts only what starts with -l behind the code that needs it.
  local version
  version=$(PKG_CONFIG_PATH= pkg-config --modversion openssl)
  printf 'Name: openssl\nDescription: static OpenSSL\nVersion: %s\nLibs: -l:libssl.a -l:libcrypto.a -ldl -lpthread\n' \
    "$version" > "$PREFIX/lib/pkgconfig/openssl.pc"
}

build_libplacebo() {
  meson_lib libplacebo -Dauto_features=disabled -Dopengl=enabled -D{demos,tests}=false
  # A part of it is C++, which its .pc file does not say.
  sed -i '/^Libs:/ s/$/ -lstdc++/' "$PREFIX/lib/pkgconfig/libplacebo.pc"
}

build_ffmpeg() {
  rm -rf "${BUILD:?}/ffmpeg"; mkdir "$BUILD/ffmpeg"
  local more=(); [ $PLATFORM = linux ] && more+=(--enable-pic)
  (
    cd "$BUILD/ffmpeg"
    "$SRC/ffmpeg/configure" --prefix="$PREFIX" --enable-static --disable-shared --fatal-warnings --pkg-config=pkg-config \
      --extra-cflags="$CFLAGS" --extra-ldflags="$LDFLAGS" "${more[@]}" "${FFMPEG_FEATURES[@]}" ||
      { tail -40 ffbuild/config.log; exit 1; }
    make -s -j "$JOBS"
    make -s install
    # What is on and off, for the description of a release.
    mkdir -p "$PREFIX/features"; cp config.h "$PREFIX/features/ffmpeg-config.h"; cp config_components.h "$PREFIX/features/ffmpeg-components.h"
  )
}

build_mpv() {
  # Nothing of FFmpeg and the others is visible outside, so it cannot get mixed up with a copy the process already has.
  local link=(-Wl,--exclude-libs,ALL)
  [ $PLATFORM = linux ] && link+=(-static-libgcc)
  rm -rf "${BUILD:?}/mpv"
  # The change is known and listed in BUILD-INFO.txt, so mpv need not call its version dirty.
  git -C "$SRC/mpv" update-index --no-assume-unchanged meson.build
  git -C "$SRC/mpv" checkout -q -- .
  git -C "$SRC/mpv" apply "$ROOT"/patches/mpv-*.patch
  git -C "$SRC/mpv" update-index --assume-unchanged meson.build
  # b_lundef: a missing function stops the build instead of the program that loads the library.
  LDFLAGS="$LDFLAGS ${link[*]}" meson setup "$BUILD/mpv" "$SRC/mpv" --prefix "$PREFIX" --libdir lib --buildtype release -Db_lundef=true \
    --default-library shared --wrap-mode nodownload $([ $PLATFORM = windows ] && echo -Dprefer_static=true) "${MPV_FEATURES[@]}"
  meson compile -C "$BUILD/mpv" -j "$JOBS"
  meson install -C "$BUILD/mpv" --quiet
  cp "$BUILD/mpv/config.h" "$PREFIX/features/mpv-config.h"
}

say "Downloading the sources"
"$ROOT/scripts/get-sources.sh"

NO_FONTS=(-Drequire-system-font-provider=false -D{fontconfig,directwrite,libunibreak,test,compare,profile,fuzz,checkasm}=disabled)
# Once more for the packages an earlier run built, in case it did this differently.
publish_private
once zlib build_zlib
once nvcodec build_nvcodec
if [ $PLATFORM = linux ]; then once xorg build_xorg; once openssl build_openssl; fi
once dav1d meson_lib dav1d -Denable_tools=false -Denable_tests=false
once freetype meson_lib freetype -D{brotli,bzip2,harfbuzz,png,tests}=disabled -Dzlib=system
once fribidi meson_lib fribidi -D{docs,bin,tests}=false
once harfbuzz meson_lib harfbuzz -Dauto_features=disabled -Dfreetype=enabled
# CueFlow draws subtitles itself; mpv cannot be built without libass, so it comes without fonts.
once libass meson_lib libass "${NO_FONTS[@]}"
once libplacebo build_libplacebo
once ffmpeg build_ffmpeg
once mpv build_mpv

say "Collecting $TARGET"
rm -rf "$OUT"; mkdir -p "$OUT/licenses"
if [ $PLATFORM = linux ]; then cp -L "$PREFIX/lib/libmpv.so.2" "$OUT/"; else cp "$PREFIX/bin/libmpv-2.dll" "$OUT/"; fi
cp "$PREFIX/bin/ffmpeg$EXE" "$PREFIX/bin/ffprobe$EXE" "$OUT/"
strip --strip-unneeded "$OUT"/{libmpv*,ffmpeg$EXE,ffprobe$EXE}
"$ROOT/scripts/check-libraries.sh" "$OUT"

for name in $SOURCES; do
  for f in "$SRC/$name"/{COPYING*,LICENSE*,Copyright}; do [ -f "$f" ] && cp "$f" "$OUT/licenses/$name-${f##*/}"; done
done
if [ $PLATFORM = linux ]; then
  cp "$PREFIX"/licenses/* "$OUT/licenses/"
  cp /usr/share/doc/libssl-dev/copyright "$OUT/licenses/openssl-copyright"
fi
{
  echo "libmpv, ffmpeg and ffprobe for CueFlow ($TARGET), GPL version 3 or later"
  echo; echo "Built from:"; for name in $SOURCES; do echo "  $name $(setting_of $name tag) $(commit_of $name) $(setting_of $name url)"; done
  if [ $PLATFORM = linux ]; then awk 'NF { print "  " $1, "https://xorg.freedesktop.org/releases/individual/lib/" $1 ".tar.xz" }' <<<"$XORG_LIBS"; echo "  openssl $(pkg-config --modversion openssl) of $(. /etc/os-release; echo "$PRETTY_NAME")"; fi
  echo; echo "Changed with:"; (cd "$ROOT/patches" && ls | sed 's/^/  /')
  echo; echo "Build scripts: commit $(git -C "$ROOT" rev-parse HEAD 2>/dev/null || echo unknown)"
} > "$OUT/BUILD-INFO.txt"
python3 "$ROOT/scripts/list-features.py" "$PREFIX/features" "$SRC" > "$OUT/features.json"
(cd "$OUT" && sha256sum libmpv* ffmpeg$EXE ffprobe$EXE > SHA256SUMS)
[ -z "${GITHUB_ACTIONS:-}" ] || echo "::endgroup::"
ls -l "$OUT"
