# What CueFlow needs from FFmpeg. Everything else is left out of the build.
# A name FFmpeg does not know stops the build, so a typo or a removed component is noticed.

# Files CueFlow opens: mp3 flac aac ogg opus wav m4a alac wma / mp4 mkv webm avi mov flv ts m4v wmv 3gp / srt vtt ass ssa,
# plus internet streams.
DEMUXERS="
  mp3 flac aac ogg wav w64 asf mov matroska avi flv live_flv mpegts mpegps hls concat
  ac3 eac3 dts dtshd truehd srt ass webvtt
  rtsp sdp rtp
"

# Video codecs found in those files. av1 is the hardware decoder, libdav1d the software one.
VIDEO_DECODERS="
  h264 hevc vp8 vp9 av1 libdav1d
  mpeg4 msmpeg4v1 msmpeg4v2 msmpeg4v3 mpeg1video mpeg2video h263 h263i h263p flv
  vc1 wmv1 wmv2 wmv3 vp6 vp6a vp6f theora mjpeg prores rawvideo
"
AUDIO_DECODERS="
  mp3float mp3 mp2float mp2 mp1float aac aac_latm flac alac vorbis opus
  wmav1 wmav2 wmapro wmalossless wmavoice
  ac3 eac3 dca truehd mlp amrnb amrwb
  pcm_s16le pcm_s16be pcm_s24le pcm_s24be pcm_s32le pcm_s32be pcm_u8 pcm_s8 pcm_f32le pcm_f32be pcm_f64le pcm_f64be
  pcm_alaw pcm_mulaw pcm_bluray pcm_dvd adpcm_ms adpcm_ima_wav adpcm_ima_qt adpcm_swf
"
# Covers inside songs.
IMAGE_DECODERS="png webp bmp gif"
SUBTITLE_DECODERS="ass ssa srt subrip webvtt movtext text ccaption pgssub dvbsub dvdsub"

# Sound screen: equalizer lowshelf highshelf volume ebur128 alimiter aformat. Skipping silence: silencedetect.
# mpv itself: bwdif yadif (deinterlacing), rotate transpose hflip vflip (phone videos), aresample scale format.
FILTERS="
  equalizer lowshelf highshelf volume ebur128 alimiter aformat silencedetect
  bwdif yadif rotate transpose hflip vflip crop scale format null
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
  --enable-parsers --enable-bsfs
)
names() { local kind=$1 n; shift; for n in "$@"; do FFMPEG_FEATURES+=("--enable-$kind=$n"); done; }
names demuxer $DEMUXERS
names decoder $VIDEO_DECODERS $AUDIO_DECODERS $IMAGE_DECODERS $SUBTITLE_DECODERS
names filter $FILTERS
names protocol $PROTOCOLS
names encoder $ENCODERS
names muxer $MUXERS

# Decoding on the graphics card.
names hwaccel {h264,hevc,vp8,vp9,av1,mpeg2,mpeg4,vc1,wmv3}_nvdec
case $PLATFORM in
  linux)
    FFMPEG_FEATURES+=(--enable-vaapi --enable-openssl)
    names hwaccel {h264,hevc,vp8,vp9,av1,mpeg2,mpeg4,vc1,wmv3}_vaapi ;;
  windows)
    # Windows brings its own encryption (schannel) for https.
    FFMPEG_FEATURES+=(--enable-d3d11va --enable-dxva2 --enable-schannel)
    names hwaccel {h264,hevc,vp9,av1,mpeg2,vc1,wmv3}_{d3d11va,d3d11va2,dxva2} ;;
esac
