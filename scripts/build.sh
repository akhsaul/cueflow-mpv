#!/usr/bin/env bash
# Builds libmpv and small ffmpeg and ffprobe programs, which share one set of FFmpeg libraries, for the system this runs on.
# Result: out/<platform>-x64.  JOBS sets the number of compilers at a time, WORK the folder for sources and objects.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
case $(uname -s) in
  Linux) PLATFORM=linux EXE= ;;
  MINGW* | MSYS*) PLATFORM=windows EXE=.exe ;;
  *) echo "Unsupported system: $(uname -s)" >&2; exit 1 ;;
esac
[ "$(uname -m)" = x86_64 ] || { echo "Only x86_64 is supported" >&2; exit 1; }
. "$ROOT/scripts/archives.sh"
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
# libva comes from the system on Linux, and there is no PipeWire on Windows.
SOURCES=$(git -C "$ROOT" config -f .gitmodules --get-regexp '\.path$' | sed 's#.*sources/##' | grep -vx "$([ $PLATFORM = linux ] && echo libva || echo pipewire)")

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
  key=$( { commit_of "$name"; declare -f "$1"; echo "$* $CFLAGS $LDFLAGS"; [ "$name" = ffmpeg ] && echo "${FFMPEG_FEATURES[@]}"; [ "$name" = mpv ] && echo "${MPV_FEATURES[@]}"; grep -E " ${name/#xorg/libX\w+}-[0-9.]+ " <<<"$ARCHIVES" || true; cat "$ROOT/patches/$name"-*.patch "$ROOT/extra/$name"-*.c 2>/dev/null || true; echo "${PREVIOUS:-}"; } | sha256sum | cut -c1-16)
  PREVIOUS=$key
  [ -e "$DONE/$name-$key" ] && return
  say "$name"
  "$@"
  publish_private
  rm -f "$DONE/$name-"*
  touch "$DONE/$name-$key"
}

# FROM: where the source is, when it is not a submodule.
meson_lib() {
  local name=$1; shift
  rm -rf "${BUILD:?}/$name"
  meson setup "$BUILD/$name" "${FROM:-$SRC/$name}" --prefix "$PREFIX" --libdir lib --buildtype release \
    --default-library static --wrap-mode nodownload "$@"
  meson compile -C "$BUILD/$name" -j "$JOBS"
  meson install -C "$BUILD/$name" --quiet
}

# Unpacks an archive from archives.sh to $BUILD/from-NAME.
unpack() {
  local name=$1 file
  file=$(fetch_archive "$name" "$BUILD")
  rm -rf "${BUILD:?}/from-$name"; mkdir "$BUILD/from-$name"
  tar --no-same-owner --force-local --strip-components=1 -xf "$file" -C "$BUILD/from-$name"
  # Next to the libraries, because a later run may find only those.
  mkdir -p "$PREFIX/licenses"
  if [ -f "$BUILD/from-$name/COPYING" ]; then cp "$BUILD/from-$name/COPYING" "$PREFIX/licenses/$name-COPYING"; fi
}

meson_archive() { unpack "$1"; FROM=$BUILD/from-$1 meson_lib "$@"; }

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
  local name
  for name in $(archive_names linux | grep ^libX); do
    unpack "$name"
    (cd "$BUILD/from-$name" && ./configure -q --prefix="$PREFIX" --libdir="$PREFIX/lib" --disable-shared --enable-static --with-pic && make -s -j "$JOBS" install)
  done
}

# Only the header files, and our own small part that opens the PipeWire of the user's computer.
build_pipewire() {
  local from=$SRC/pipewire include=$PREFIX/include/pipewire-0.3 version major minor micro
  version=$(setting_of pipewire tag); IFS=. read -r major minor micro <<<"$version"
  rm -rf "$include" "$PREFIX/include/spa-0.2"; mkdir -p "$include/pipewire" "$PREFIX/include/spa-0.2"
  cp -r "$from"/src/pipewire/{*.h,extensions} "$include/pipewire/"; cp -r "$from/spa/include/spa" "$PREFIX/include/spa-0.2/"
  sed "s/@PIPEWIRE_VERSION_MAJOR@/$major/g; s/@PIPEWIRE_VERSION_MINOR@/$minor/g; s/@PIPEWIRE_VERSION_MICRO@/$micro/g; s/@PIPEWIRE_API_VERSION@/\"0.3\"/g" \
    "$from/src/pipewire/version.h.in" > "$include/pipewire/version.h"
  gcc $CFLAGS -Wall -Werror -c "$ROOT/extra/pipewire-on-demand.c" -o "$BUILD/pipewire-on-demand.o"
  rm -f "$PREFIX/lib/libpipewire-on-demand.a"; ar rcs "$PREFIX/lib/libpipewire-on-demand.a" "$BUILD/pipewire-on-demand.o"
  printf 'Name: libpipewire\nDescription: PipeWire, opened when it is used\nVersion: %s\nCflags: -I%s -I%s -D_REENTRANT\nLibs: -L%s -lpipewire-on-demand -ldl -lpthread\n' \
    "$version" "$include" "$PREFIX/include/spa-0.2" "$PREFIX/lib" > "$PREFIX/lib/pkgconfig/libpipewire-0.3.pc"
}

build_libva() {
  # It offers only DLLs. The folder where it looks for drivers would be one of the computer that builds it.
  rm -rf "${BUILD:?}/from-libva"; cp -r "$SRC/libva" "$BUILD/from-libva"
  sed -i 's/= shared_library(/= library(/' "$BUILD/from-libva/va/meson.build"
  FROM=$BUILD/from-libva meson_lib libva -Dwith_win32=yes -Ddriverdir=C:/Windows/System32 -Dwith_{x11,glx,wayland}=no
}

build_AMF-headers() {
  unpack AMF-headers
  rm -rf "$PREFIX/include/AMF"; cp -r "$BUILD/from-AMF-headers/AMF" "$PREFIX/include/"
  # The licence stands only at the top of each file.
  sed '/^\/\//!q' "$PREFIX/include/AMF/core/Version.h" > "$PREFIX/licenses/AMF-headers-LICENSE"
}

build_openssl() {
  # The static OpenSSL of the build system. -l:NAME.a keeps the linker from choosing the shared one, and FFmpeg's
  # configure puts only what starts with -l behind the code that needs it.
  local version
  version=$(PKG_CONFIG_PATH= pkg-config --modversion openssl)
  printf 'Name: openssl\nDescription: static OpenSSL\nVersion: %s\nLibs: -l:libssl.a -l:libcrypto.a -ldl -lpthread\n' \
    "$version" > "$PREFIX/lib/pkgconfig/openssl.pc"
}

# Turns Vulkan's shaders into what a graphics card reads.
build_glslang() {
  rm -rf "${BUILD:?}/glslang"
  cmake -S "$SRC/glslang" -B "$BUILD/glslang" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$PREFIX" -DCMAKE_INSTALL_LIBDIR=lib \
    -DBUILD_SHARED_LIBS=OFF -DBUILD_EXTERNAL=OFF -DGLSLANG_TESTS=OFF -DGLSLANG_ENABLE_INSTALL=ON -DENABLE_GLSLANG_BINARIES=OFF -DENABLE_HLSL=OFF -DENABLE_OPT=OFF
  cmake --build "$BUILD/glslang" -j "$JOBS"
  cmake --install "$BUILD/glslang" >/dev/null
}

# The header files that libplacebo brings, and our own small part that opens the Vulkan of the user's computer.
build_vulkan() {
  local headers=$SRC/libplacebo/3rdparty/Vulkan-Headers/include patch
  patch=$(awk '$2 == "VK_HEADER_VERSION" { print $3 }' "$headers/vulkan/vulkan_core.h")
  rm -rf "$PREFIX"/include/{vulkan,vk_video}; cp -r "$headers"/{vulkan,vk_video} "$PREFIX/include/"
  gcc $CFLAGS -Wall -Werror -c "$ROOT/extra/vulkan-on-demand.c" -o "$BUILD/vulkan-on-demand.o"
  rm -f "$PREFIX/lib/libvulkan-on-demand.a"; ar rcs "$PREFIX/lib/libvulkan-on-demand.a" "$BUILD/vulkan-on-demand.o"
  printf 'Name: vulkan\nDescription: Vulkan, opened when it is used\nVersion: 1.4.%s\nCflags: -I%s/include\nLibs: -L%s/lib -lvulkan-on-demand%s\n' \
    "$patch" "$PREFIX" "$PREFIX" "$([ $PLATFORM = windows ] || echo ' -ldl')" > "$PREFIX/lib/pkgconfig/vulkan.pc"
}

build_libplacebo() {
  # It looks for glslang only where the compiler does.
  LIBRARY_PATH=$PREFIX/lib meson_lib libplacebo -Dauto_features=disabled -D{opengl,vulkan,vk-proc-addr,glslang}=enabled -Dprefer_static=true -D{demos,tests}=false
  # A part of it is C++, which its .pc file does not say.
  sed -i '/^Libs:/ s/$/ -lstdc++/' "$PREFIX/lib/pkgconfig/libplacebo.pc"
}

# Libraries that libmpv, ffmpeg and ffprobe use together. They end in -cueflow, so that a program that also has the
# FFmpeg of the computer never takes one for the other.
build_ffmpeg() {
  local more=() name
  rm -rf "${BUILD:?}/ffmpeg"; mkdir "$BUILD/ffmpeg"
  for name in $FFMPEG_LIBRARIES; do rm -f "$PREFIX"/{lib,bin,lib/pkgconfig}/{lib,}"$name"{,-*}.*; done
  git -C "$SRC/ffmpeg" checkout -q -- .
  git -C "$SRC/ffmpeg" apply "$ROOT"/patches/ffmpeg-*.patch
  if [ $PLATFORM = linux ]; then
    more+=(--enable-pic)
    # On Linux functions are found by name and version, not by library: LIBAVCODEC_62_CUEFLOW instead of LIBAVCODEC_62.
    sed -i 's/_MAJOR {/_MAJOR_CUEFLOW {/' "$SRC"/ffmpeg/lib*/lib*.v
  fi
  (
    if [ $PLATFORM = windows ]; then
      # With -static the libraries would not find each other. Everything else still comes from a static library: only
      # those are in $PREFIX/lib, which is searched first.
      LDFLAGS="${LDFLAGS/ -static/} -static-libgcc"
      cp "$(gcc -print-file-name=libwinpthread.a)" "$PREFIX/lib/libwinpthread.a"; cp "$PREFIX/lib/libwinpthread.a" "$PREFIX/lib/libpthread.a"
    fi
    cd "$BUILD/ffmpeg"
    "$SRC/ffmpeg/configure" --prefix="$PREFIX" --enable-shared --disable-static --build-suffix=-cueflow --fatal-warnings --pkg-config=pkg-config \
      --extra-cflags="$CFLAGS" --extra-ldflags="$LDFLAGS" "${more[@]}" "${FFMPEG_FEATURES[@]}" ||
      { tail -40 ffbuild/config.log; exit 1; }
    make -s -j "$JOBS"
    make -s install
    # What is on and off, for the description of a release.
    mkdir -p "$PREFIX/features"; cp config.h "$PREFIX/features/ffmpeg-config.h"; cp config_components.h "$PREFIX/features/ffmpeg-components.h"
  )
  # mpv asks for libavcodec, not for libavcodec-cueflow. Linked with -static, it looks for names that end in .a.
  for name in $FFMPEG_LIBRARIES; do
    cp "$PREFIX/lib/pkgconfig/lib$name-cueflow.pc" "$PREFIX/lib/pkgconfig/lib$name.pc"
    if [ $PLATFORM = windows ]; then cp "$PREFIX/lib/lib$name-cueflow.dll.a" "$PREFIX/lib/lib$name-cueflow.a"; fi
  done
}

build_mpv() {
  # Nothing of the libraries inside it is visible outside, so it cannot get mixed up with a copy the process already has.
  local link=(-Wl,--exclude-libs,ALL)
  [ $PLATFORM = linux ] && link+=(-static-libgcc)
  rm -rf "${BUILD:?}/mpv"
  # The changes are known and listed in BUILD-INFO.txt, so mpv need not call its version dirty.
  git -C "$SRC/mpv" ls-files -v | sed -n 's/^h //p' | xargs -r git -C "$SRC/mpv" update-index --no-assume-unchanged
  git -C "$SRC/mpv" checkout -q -- .
  git -C "$SRC/mpv" apply "$ROOT"/patches/mpv-*.patch
  git -C "$SRC/mpv" diff --name-only | xargs git -C "$SRC/mpv" update-index --assume-unchanged
  # b_lundef: a missing function stops the build instead of the program that loads the library.
  LDFLAGS="$LDFLAGS ${link[*]}" meson setup "$BUILD/mpv" "$SRC/mpv" --prefix "$PREFIX" --libdir lib --buildtype release -Db_lundef=true \
    --default-library shared --wrap-mode nodownload $([ $PLATFORM = windows ] && echo -Dprefer_static=true) "${MPV_FEATURES[@]}"
  meson compile -C "$BUILD/mpv" -j "$JOBS"
  meson install -C "$BUILD/mpv" --quiet
  cp "$BUILD/mpv/config.h" "$PREFIX/features/mpv-config.h"
}

say "Downloading the sources"
"$ROOT/scripts/get-sources.sh"

FFMPEG_LIBRARIES="avutil swresample swscale avcodec avformat avfilter"
NO_FONTS=(-Drequire-system-font-provider=false -D{fontconfig,directwrite,libunibreak,test,compare,profile,fuzz,checkasm}=disabled)
# Once more for the packages an earlier run built, in case it did this differently.
publish_private
once zlib build_zlib
once nvcodec build_nvcodec
if [ $PLATFORM = linux ]; then
  once xorg build_xorg; once openssl build_openssl; once pipewire build_pipewire
else
  once libva build_libva; once AMF-headers build_AMF-headers
fi
once dav1d meson_lib dav1d -Denable_tools=false -Denable_tests=false
once freetype meson_lib freetype -D{brotli,bzip2,harfbuzz,png,tests}=disabled -Dzlib=system
once fribidi meson_lib fribidi -D{docs,bin,tests}=false
once harfbuzz meson_lib harfbuzz -Dauto_features=disabled -Dfreetype=enabled
# CueFlow draws subtitles itself; mpv cannot be built without libass, so it comes without fonts.
once libass meson_lib libass "${NO_FONTS[@]}"
once glslang build_glslang
once vulkan build_vulkan
once libplacebo build_libplacebo
# Discs. Copy protection is left to libdvdcss and libaacs, which these two look for on the user's computer.
once libudfread meson_archive libudfread
once libbluray meson_archive libbluray -Denable_tools=false -D{bdj_jar,fontconfig,freetype,libxml2}=disabled
once libdvdread meson_archive libdvdread -Dlibdvdcss=disabled
once libdvdnav meson_archive libdvdnav
once ffmpeg build_ffmpeg
once mpv build_mpv

say "Collecting $TARGET"
rm -rf "$OUT"; mkdir -p "$OUT/licenses"
if [ $PLATFORM = linux ]; then cp -L "$PREFIX/lib/libmpv.so.2" "$OUT/"; else cp "$PREFIX/bin/libmpv-2.dll" "$OUT/"; fi
cp "$PREFIX/bin/ffmpeg$EXE" "$PREFIX/bin/ffprobe$EXE" "$OUT/"
for name in $FFMPEG_LIBRARIES; do
  if [ $PLATFORM = linux ]; then
    cp "$PREFIX/lib/lib$name-cueflow.so" "$OUT/$(objdump -p "$PREFIX/lib/lib$name-cueflow.so" | awk '$1 == "SONAME" { print $2 }')"
  else
    cp "$PREFIX/bin/$name-cueflow"-*.dll "$OUT/"
  fi
done
BINARIES=$(cd "$OUT" && find . -maxdepth 1 -type f -printf '%P\n' | sort)
(cd "$OUT" && strip --strip-unneeded $BINARIES)
# Each looks for the others in its own folder. Windows does so by itself.
[ $PLATFORM = windows ] || (cd "$OUT" && for name in $BINARIES; do patchelf --set-rpath '$ORIGIN' "$name"; done)
"$ROOT/scripts/check-libraries.sh" "$OUT"

for name in $SOURCES; do
  for f in "$SRC/$name"/{COPYING*,LICENSE*,Copyright}; do [ -f "$f" ] && cp "$f" "$OUT/licenses/$name-${f##*/}"; done
done
cp "$PREFIX"/licenses/* "$OUT/licenses/"
if [ $PLATFORM = linux ]; then
  cp /usr/share/doc/libssl-dev/copyright "$OUT/licenses/openssl-copyright"
fi
{
  echo "libmpv, ffmpeg and ffprobe for CueFlow ($TARGET), GPL version 3 or later"
  echo; echo "Built from:"; for name in $SOURCES; do echo "  $name $(setting_of $name tag) $(commit_of $name) $(setting_of $name url)"; done
  awk -v s=$PLATFORM 'NF && ($1 == "all" || $1 == s) { print "  " $2, $3 }' <<<"$ARCHIVES"
  if [ $PLATFORM = linux ]; then echo "  openssl $(pkg-config --modversion openssl) of $(. /etc/os-release; echo "$PRETTY_NAME")"; fi
  echo; echo "Changed with:"; (cd "$ROOT/patches" && ls | sed 's/^/  /')
  echo; echo "Build scripts: commit $(git -C "$ROOT" rev-parse HEAD 2>/dev/null || echo unknown)"
} > "$OUT/BUILD-INFO.txt"
python3 "$ROOT/scripts/list-features.py" "$PREFIX/features" "$SRC" > "$OUT/features.json"
(cd "$OUT" && sha256sum $BINARIES > SHA256SUMS)
[ -z "${GITHUB_ACTIONS:-}" ] || echo "::endgroup::"
ls -l "$OUT"
