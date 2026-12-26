#!/usr/bin/env bash
# Makes short files in the formats CueFlow opens. Needs a complete ffmpeg, not the small one from this repository.
#   tests/make-samples.sh [folder] [ffmpeg]
set -euo pipefail
DIR=${1:-samples} FFMPEG=${2:-ffmpeg}
mkdir -p "$DIR"; cd "$DIR"
printf '1\n00:00:00,200 --> 00:00:01,500\nHalo CueFlow\n' > sub.srt
video=(-f lavfi -i testsrc2=size=320x180:rate=24:duration=2) sound=(-f lavfi -i "sine=440:duration=2:sample_rate=44100")
f() { "$FFMPEG" -nostdin -v error -y "$@"; }
f "${video[@]}" "${sound[@]}" -i sub.srt -c:v libx264 -pix_fmt yuv420p -c:a aac -c:s srt h264-aac-srt.mkv
f "${video[@]}" "${sound[@]}" -c:v libx264 -pix_fmt yuv420p -c:a aac h264-aac.mp4
f "${video[@]}" "${sound[@]}" -i sub.srt -c:v libx265 -x265-params log-level=error -pix_fmt yuv420p10le -c:a ac3 -c:s ass hevc10-ac3-ass.mkv
f "${video[@]}" "${sound[@]}" -c:v libvpx-vp9 -deadline realtime -cpu-used 8 -c:a libopus vp9-opus.webm
f "${video[@]}" "${sound[@]}" -c:v libvpx -deadline realtime -cpu-used 8 -c:a libvorbis vp8-vorbis.webm
f "${video[@]}" -c:v libaom-av1 -cpu-used 8 -row-mt 1 -t 1 av1.mp4
f "${video[@]}" "${sound[@]}" -c:v mpeg4 -c:a libmp3lame mpeg4-mp3.avi
f "${video[@]}" "${sound[@]}" -c:v wmv2 -c:a wmav2 wmv2-wma2.wmv
f "${video[@]}" "${sound[@]}" -c:v flv -c:a libmp3lame flv-mp3.flv
f "${video[@]}" "${sound[@]}" -c:v mpeg2video -flags +ilme+ildct -c:a mp2 mpeg2-mp2.ts
# Older and less common codecs, which turn up inside the same kinds of files.
f "${video[@]}" "${sound[@]}" -c:v ffv1 -c:a wavpack ffv1-wavpack.mkv
f "${video[@]}" "${sound[@]}" -c:v huffyuv -c:a adpcm_ima_wav huffyuv-adpcm.avi
f "${video[@]}" "${sound[@]}" -c:v svq1 -c:a pcm_s16be svq1-pcm.mov
f "${video[@]}" "${sound[@]}" -c:v cinepak -t 1 -c:a tta cinepak-tta.mkv
f "${video[@]}" "${sound[@]}" -s 1280x720 -r 25 -c:v dnxhd -profile:v dnxhr_lb -pix_fmt yuv422p -t 1 -c:a pcm_s24le dnxhr-pcm.mov
f "${video[@]}" "${sound[@]}" -s 720x576 -r 25 -pix_fmt yuv420p -c:v dvvideo -t 1 -ar 48000 -ac 2 -c:a pcm_s16le dv-pcm.avi
# Colour bars as HDR10, white at 203 nits.
f -f lavfi -i smptehdbars=size=640x360:rate=24:duration=2 -vf "scale=out_color_matrix=bt709:out_range=tv,format=yuv420p,setparams=color_primaries=bt709:color_trc=bt709:colorspace=bt709,zscale=t=linear:npl=203,format=gbrpf32le,zscale=p=bt2020:t=smpte2084:m=bt2020nc:r=tv:npl=203,format=yuv420p10le" \
  -c:v libx265 -x265-params "log-level=error:hdr10=1:colorprim=bt2020:transfer=smpte2084:colormatrix=bt2020nc:master-display=G(13250,34500)B(7500,3000)R(34000,16000)WP(15635,16450)L(10000000,1):max-cll=1000,400" \
  -color_primaries bt2020 -color_trc smpte2084 -colorspace bt2020nc hdr10.mkv
f "${video[@]}" "${sound[@]}" -c:v libx264 -pix_fmt yuv420p -c:a aac -hls_time 1 -hls_playlist_type vod stream.m3u8
f "${video[@]}" -frames:v 1 cover.png
f "${sound[@]}" -i cover.png -map 0:a -map 1:v -c:a libmp3lame -c:v copy -id3v2_version 3 -disposition:v attached_pic song-cover.mp3
for x in flac:flac wav:pcm_s24le ogg:libvorbis opus:libopus m4a:aac aac:aac wma:wmav2; do f "${sound[@]}" -c:a "${x#*:}" "song.${x%%:*}"; done
f "${sound[@]}" -c:a alac alac.m4a
# Repeats every 192 bytes, which FFmpeg 9.0 took for MPEG-TS.
f -f lavfi -i "sine=1000:duration=2:sample_rate=48000" -af volume=5.66 -c:a pcm_s16le song-tone.wav

# Discs, where the tools for them are installed.
if command -v dvdauthor >/dev/null && command -v genisoimage >/dev/null; then
  export VIDEO_FORMAT=PAL
  f "${video[@]}" "${sound[@]}" -target pal-dvd dvd.mpg
  dvdauthor -o dvd-folder -t dvd.mpg 2>/dev/null; dvdauthor -o dvd-folder -T 2>/dev/null
  genisoimage -quiet -dvd-video -o dvd.iso dvd-folder
  rm -r dvd.mpg dvd-folder
fi
if command -v "${TSMUXER:-tsMuxeR}" >/dev/null; then
  f "${video[@]}" -s 1280x720 -r 24 -c:v libx264 -pix_fmt yuv420p -g 24 -bsf:v h264_mp4toannexb bd.264
  f "${sound[@]}" -ar 48000 -ac 2 -c:a ac3 bd.ac3
  printf 'MUXOPT --no-pcr-on-video-pid --new-audio-pes --blu-ray --vbr\nV_MPEG4/ISO/AVC, "bd.264", fps=24, insertSEI, contSPS\nA_AC3, "bd.ac3"\n' > bd.meta
  "${TSMUXER:-tsMuxeR}" bd.meta bluray >/dev/null
  rm bd.264 bd.ac3 bd.meta
fi
ls
