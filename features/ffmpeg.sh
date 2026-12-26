# What CueFlow needs from FFmpeg. Everything else is left out of the build.
# A name FFmpeg does not know stops the build, so a typo or a removed component is noticed.

# Whatever a file holds, it should play: a mkv, avi or mov can have any codec inside. So everything FFmpeg can read is on
# (demuxers, decoders, parsers); what writes files or changes sound and picture is chosen by name.

# Sound screen: equalizer lowshelf highshelf volume ebur128 alimiter aformat. Skipping silence: silencedetect.
# mpv itself: bwdif yadif (deinterlacing), rotate transpose hflip vflip (phone videos), aresample scale format,
# scale_vaapi (4K made smaller on the graphics card, see patches/mpv-shrink-before-copy.patch).
FILTERS="
  equalizer lowshelf highshelf volume ebur128 alimiter aformat silencedetect
  bwdif yadif rotate transpose hflip vflip crop scale scale_vaapi format null
  aresample anull atrim trim
"

# file and pipe for the programs, the rest for streams.
PROTOCOLS="file pipe fd data http https httpproxy tls tcp udp rtp crypto rtmp rtmps"

# The ffmpeg program: covers (mjpeg), sound as raw PCM, embedded subtitles as text.
ENCODERS="mjpeg pcm_s16le ass ssa srt subrip"
MUXERS="image2pipe pcm_s16le ass srt null"

FFMPEG_FEATURES=(
  --disable-everything --disable-autodetect --disable-doc --disable-debug --disable-avdevice --disable-ffplay
  --enable-gpl --enable-version3 --enable-network
  --enable-zlib --enable-libdav1d --enable-ffnvcodec --enable-nvdec
  --enable-demuxers --enable-decoders --enable-parsers --enable-bsfs
)
names() { local kind=$1 n; shift; for n in "$@"; do FFMPEG_FEATURES+=("--enable-$kind=$n"); done; }
names filter $FILTERS
names protocol $PROTOCOLS
names encoder $ENCODERS
names muxer $MUXERS

# Decoding on the graphics card.
names hwaccel {h264,hevc,vp8,vp9,av1,mpeg2,mpeg4,vc1,wmv3}_{nvdec,vaapi}
FFMPEG_FEATURES+=(--enable-vaapi)
case $PLATFORM in
  linux)
    FFMPEG_FEATURES+=(--enable-openssl) ;;
  windows)
    # Windows brings its own encryption (schannel) for https.
    FFMPEG_FEATURES+=(--enable-d3d11va --enable-dxva2 --enable-amf --enable-schannel)
    names hwaccel {h264,hevc,vp9,av1,mpeg2,vc1,wmv3}_{d3d11va,d3d11va2,dxva2} ;;
esac
