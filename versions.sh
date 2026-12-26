# name  tag  commit  address
# The tag is what is downloaded; the build stops when it no longer points to this commit.
SOURCES="
zlib       v1.3.2          da607da739fa6047df13e66a2af6b8bec7c2a498 https://github.com/madler/zlib
nvcodec    n13.0.19.1      88fee5c37318c991a8762d423530f91681e32e3a https://github.com/FFmpeg/nv-codec-headers
dav1d      1.6.0           fea5342874fecce9020b0580073962b1e4999b15 https://code.videolan.org/videolan/dav1d.git
freetype   VER-2-15-0      37515cf56ba3349656049edbed89ffc6f6466f2d https://github.com/freetype/freetype
fribidi    v1.0.18         15393e4937aa95bcf865d92143735746aeb654fa https://github.com/fribidi/fribidi
harfbuzz   15.2.0          ed51d202cfd0c29372d3ee056eb0dc715688a410 https://github.com/harfbuzz/harfbuzz
libass     0.17.5          4a05d8127f525943ebf45fdc6497c9e665947f0d https://github.com/libass/libass
libplacebo v7.387.0        275f7dea27924cdd34ab2e6c20e448b6bc4fab65 https://github.com/haasn/libplacebo
ffmpeg     n9.0.3          76c070aa057b590b75343e848f8b98b03c496572 https://github.com/FFmpeg/FFmpeg
mpv        v0.42.0         b0841e8c4d156b8403dc1876c4cbd9011eb583f3 https://github.com/mpv-player/mpv
"

# Linux only: small X11 libraries that many computers lack, so they go into libmpv.  name-version  sha256
XORG_LIBS="
libXScrnSaver-1.2.5 5057365f847253e0e275871441e10ff7846c8322a5d88e1e187d326de1cd8d00
libXpresent-1.0.2   4e5b21b4812206a4b223013606ae31170502c1043038777a1ef8f70c09d37602
"
