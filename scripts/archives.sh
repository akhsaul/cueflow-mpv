# Source code that comes as an archive of a release instead of a submodule.  system  name-version  address  sha256
# The X11 ones are small libraries that many computers lack, so they go into libmpv. AMF is header files only.
ARCHIVES="
linux  libXScrnSaver-1.2.5  https://xorg.freedesktop.org/releases/individual/lib/libXScrnSaver-1.2.5.tar.xz  5057365f847253e0e275871441e10ff7846c8322a5d88e1e187d326de1cd8d00
linux  libXpresent-1.0.2  https://xorg.freedesktop.org/releases/individual/lib/libXpresent-1.0.2.tar.xz  4e5b21b4812206a4b223013606ae31170502c1043038777a1ef8f70c09d37602
all  libudfread-1.2.0  https://download.videolan.org/pub/videolan/libudfread/libudfread-1.2.0.tar.xz  bb477cbd4cfbfc7787d9d05b71ee5e70430f5cfebf1297497f7e83547958050f
all  libbluray-1.5.0  https://download.videolan.org/pub/videolan/libbluray/1.5.0/libbluray-1.5.0.tar.xz  f676408e91a5d321abf8b8d4dfdae36205c297dab5c54c3ec519639025f474a2
all  libdvdread-7.1.1  https://download.videolan.org/pub/videolan/libdvdread/7.1.1/libdvdread-7.1.1.tar.xz  a0d47876548bec806774bbf8dbf20bb19ba139464383156b32eb8e59915b90a9
all  libdvdnav-7.0.0  https://download.videolan.org/pub/videolan/libdvdnav/7.0.0/libdvdnav-7.0.0.tar.xz  a2a18f5ad36d133c74bf9106b6445806fa253b09141a46392550394b647b221e
windows  AMF-headers-1.5.3  https://github.com/GPUOpen-LibrariesAndSDKs/AMF/releases/download/v1.5.3/AMF-headers-v1.5.3.tar.gz  0f521ad98041f8001147cded4a660127f18b1c27a801a5cd691bda1fa48381be
"
# Downloads one of them (name without version) to a file and checks it. Prints the file name.
fetch_archive() {
  local system name address sum
  read -r system name address sum < <(grep -E " $1-[0-9.]+ " <<<"$ARCHIVES")
  curl -fsSL --retry 3 -o "$2/${address##*/}" "$address"
  echo "$sum  $2/${address##*/}" | sha256sum -c --quiet >&2
  echo "$2/${address##*/}"
}
archive_names() { awk -v s="$1" 'NF && ($1 == "all" || $1 == s || s == "any") { sub(/-[0-9.]+$/, "", $2); print $2 }' <<<"$ARCHIVES"; }
