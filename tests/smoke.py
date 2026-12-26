"""Plays every sample with the built libmpv the way CueFlow does, and runs the programs with CueFlow's commands.

    python tests/smoke.py out/linux-x64 samples [part]
"""
import ctypes, ctypes.util, functools, http.server, json, locale, pathlib, subprocess, sys, threading, time

out, samples = (pathlib.Path(a).resolve() for a in sys.argv[1:3])
WINDOWS = sys.platform == "win32"
EXE = ".exe" if WINDOWS else ""
NOT_MEDIA = {".srt", ".png", ".m3u8", ".iso", ""}
failures = []


def check(name, ok, detail=""):
    print(("ok    " if ok else "FAIL  ") + name + (f"  ({detail})" if detail else ""), flush=True)
    if not ok:
        failures.append(name)


def signature(lib, name, result, *args):
    f = getattr(lib, name)
    f.restype, f.argtypes = result, args


class Event(ctypes.Structure):
    _fields_ = [("id", ctypes.c_int), ("error", ctypes.c_int), ("userdata", ctypes.c_uint64), ("data", ctypes.c_void_p)]


class EndFile(ctypes.Structure):
    _fields_ = [("reason", ctypes.c_int), ("error", ctypes.c_int)]


class LogMessage(ctypes.Structure):
    _fields_ = [("prefix", ctypes.c_char_p), ("level", ctypes.c_char_p), ("text", ctypes.c_char_p)]


class RenderParam(ctypes.Structure):
    _fields_ = [("type", ctypes.c_int), ("data", ctypes.c_void_p)]


P, S, I = ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int
# The FFmpeg of the computer, already in the process as it may be in CueFlow: PipeWire's plugins use it, for example.
neighbours = {}
if sys.argv[3:4] == ["neighbours"]:
    neighbours = {n: ctypes.CDLL(ctypes.util.find_library(n), ctypes.RTLD_GLOBAL) for n in ("avutil", "avcodec", "avformat")}
# Opened the way JNA does it: on Windows with LOAD_WITH_ALTERED_SEARCH_PATH, elsewhere visible to everything.
mpv = ctypes.CDLL(str(out / "libmpv-2.dll"), winmode=8) if WINDOWS else ctypes.CDLL(str(out / "libmpv.so.2"), ctypes.RTLD_GLOBAL)
locale.setlocale(locale.LC_NUMERIC, "C")
signature(mpv, "mpv_create", P)
signature(mpv, "mpv_set_option_string", I, P, S, S)
signature(mpv, "mpv_set_property_string", I, P, S, S)
signature(mpv, "mpv_get_property_string", P, P, S)
signature(mpv, "mpv_free", None, P)
signature(mpv, "mpv_initialize", I, P)
signature(mpv, "mpv_command", I, P, ctypes.POINTER(S))
signature(mpv, "mpv_wait_event", ctypes.POINTER(Event), P, ctypes.c_double)
signature(mpv, "mpv_request_log_messages", I, P, S)
signature(mpv, "mpv_terminate_destroy", None, P)
signature(mpv, "mpv_render_context_create", I, ctypes.POINTER(P), P, ctypes.POINTER(RenderParam))
signature(mpv, "mpv_render_context_update", ctypes.c_uint64, P)
signature(mpv, "mpv_render_context_render", I, P, ctypes.POINTER(RenderParam))
signature(mpv, "mpv_render_context_free", None, P)
END_FILE, FILE_LOADED, LOG_MESSAGE = 7, 8, 2
EOF, UPDATE_FRAME = 0, 1
API_TYPE, SW_SIZE, SW_FORMAT, SW_STRIDE, SW_POINTER = 1, 17, 18, 19, 20
W, H = 320, 180


def params(*pairs):
    return (RenderParam * (len(pairs) + 1))(*[RenderParam(t, ctypes.cast(d, P)) for t, d in pairs], RenderParam(0, None))


class Player:
    def __init__(self, **options):
        self.h = mpv.mpv_create()
        self.errors = []
        # The options CueFlow sets, see MpvPlayerEngine. Without "osc": this mpv has no on-screen controls to turn off.
        base = {
            "vo": "libmpv", "hwdec": "auto-copy", "ao": "null", "keep-open-pause": "no", "audio-display": "no", "sws-fast": "yes",
            "sws-scaler": "fast-bilinear", "vd-lavc-fast": "yes", "input-vo-keyboard": "no", "idle": "yes",
            "input-default-bindings": "no", "sub-visibility": "no", "terminal": "no", "audio-pitch-correction": "yes",
            "audio-stream-silence": "yes", "audio-wait-open": "0.5", "network-timeout": "5", "replaygain": "no", "demuxer-readahead-secs": "10",
        }
        for k, v in {**base, **options}.items():
            rc = mpv.mpv_set_option_string(self.h, k.encode(), v.encode())
            if rc < 0:
                check(f"option {k}={v}", False, str(rc))
        mpv.mpv_request_log_messages(self.h, b"error")
        assert mpv.mpv_initialize(self.h) == 0
        self.render = P()
        assert mpv.mpv_render_context_create(ctypes.byref(self.render), self.h, params((API_TYPE, ctypes.create_string_buffer(b"sw")))) == 0
        self.pixels = ctypes.create_string_buffer(W * H * 4)

    def get(self, name):
        p = mpv.mpv_get_property_string(self.h, name.encode())
        if not p:
            return None
        text = ctypes.string_at(p).decode()
        mpv.mpv_free(p)
        return text

    def set(self, name, value):
        return mpv.mpv_set_property_string(self.h, name.encode(), value.encode())

    def command(self, *args):
        return mpv.mpv_command(self.h, (S * (len(args) + 1))(*[a.encode() for a in args], None))

    def draw(self):
        """Renders a new frame if there is one, like MpvRenderSurface. True when a picture came out."""
        if not mpv.mpv_render_context_update(self.render) & UPDATE_FRAME:
            return False
        rc = mpv.mpv_render_context_render(self.render, params(
            (SW_SIZE, (I * 2)(W, H)), (SW_FORMAT, ctypes.create_string_buffer(b"bgra")),
            (SW_STRIDE, ctypes.pointer(ctypes.c_size_t(W * 4))), (SW_POINTER, self.pixels)))
        return rc >= 0 and len(set(self.pixels.raw[: W * H * 4 : 4])) > 8

    def play(self, target, while_playing=lambda: None, timeout=30):
        """(reached the end, codecs, frames seen, errors)"""
        self.errors, codecs, frames, ended = [], "", 0, None
        self.command("loadfile", str(target), "replace")
        deadline = time.time() + timeout
        while ended is None and time.time() < deadline:
            event = mpv.mpv_wait_event(self.h, 0.01).contents
            if event.id == LOG_MESSAGE:
                m = ctypes.cast(event.data, ctypes.POINTER(LogMessage)).contents
                self.errors.append(f"{m.prefix.decode()}: {m.text.decode(errors='replace').strip()}")
            elif event.id == END_FILE:
                e = ctypes.cast(event.data, ctypes.POINTER(EndFile)).contents
                ended = e.reason == EOF
            frames += self.draw()
            codecs = " ".join(filter(None, (self.get("video-format"), self.get("audio-codec-name")))) or codecs
            while_playing()
        return bool(ended), codecs, frames, self.errors

    def close(self):
        mpv.mpv_render_context_free(self.render)
        mpv.mpv_terminate_destroy(self.h)


def playback():
    # Without the graphics card, so that every message is about this build and not about the computer.
    player = Player(hwdec="no")
    print(player.get("mpv-version"), "/ FFmpeg", player.get("ffmpeg-version"))
    for f in sorted(samples.iterdir()):
        if f.suffix in NOT_MEDIA or f.name.startswith("stream"):
            continue
        ended, codecs, frames, errors = player.play(f)
        is_video = f.name[0].isalpha() and not f.name.startswith(("song", "alac"))
        check(f"play {f.name}", ended and not errors and bool(codecs) and (frames > 5 or not is_video), f"{codecs}, {frames} frames {errors or ''}")
    player.close()


def hardware():
    """Where the graphics card cannot decode a file, mpv must go on without it. Its messages about that are fine."""
    player = Player()
    for name in ("h264-aac.mp4", "hevc10-ac3-ass.mkv", "vp9-opus.webm", "av1.mp4"):
        used = set()
        ended, _, frames, _ = player.play(samples / name, lambda: used.add(player.get("hwdec-current")))
        check(f"decode {name} as this computer can", ended and frames > 5, " ".join(sorted(used - {None})))
    player.close()
    player = Player(**{"hwdec-copy-max-width": "160", "hwdec-copy-max-height": "160"})
    for name in ("h264-aac.mp4", "hevc10-ac3-ass.mkv"):
        seen = set()
        ended, _, frames, _ = player.play(samples / name, lambda: seen.add((player.get("hwdec-current"), player.get("video-params/w"))))
        shrunk = {width for decoder, width in seen if decoder == "vaapi-copy" and width}
        check(f"shrink {name} before it is copied", ended and frames > 5 and shrunk <= {"160"}, "done" if shrunk else "not on this computer")
    player.close()


def discs():
    """A DVD as an image and a Blu-ray as a folder, both without copy protection."""
    player = Player(hwdec="no")
    known = (player.get("protocol-list") or "").split(",")
    check("DVD and Blu-ray are there", {"dvd", "dvda", "bd"} <= set(known), " ".join(p for p in known if p[:2] in ("dv", "bd")))
    for address, option, name in (("dvd://", "dvd-device", "dvd.iso"), ("bd://", "bluray-device", "bluray")):
        if not (samples / name).exists():
            print(f"skip  {name}: the tools that make it are missing")
            continue
        player.set(option, str(samples / name))
        ended, codecs, frames, errors = player.play(address)
        check(f"play {name}", ended and frames > 5, f"{codecs}, {frames} frames {errors or ''}")
        ended, codecs, frames, errors = player.play(samples / name)
        print(f"note  {name} opened as a file: {codecs or 'nothing'}, {frames} frames {errors or ''}")
    player.close()


def sound_drivers():
    """A driver this computer cannot use must not keep the sound from playing."""
    player = Player(ao="wasapi,null" if WINDOWS else "pipewire,null")
    seen = set()
    ended, _, _, errors = player.play(samples / "song.flac", lambda: seen.add(player.get("current-ao")))
    check("sound finds a driver", ended and bool(seen - {None}), " ".join(seen - {None}))
    player.close()


def pipewire():
    player = Player(ao="pipewire")
    seen = set()
    ended, _, _, errors = player.play(samples / "song.flac", lambda: seen.add(player.get("current-ao")))
    check("play through PipeWire", ended and "pipewire" in seen and not errors, f"{seen - {None}} {errors or ''}")
    check("PipeWire lists its outputs", "pipewire/" in (player.get("audio-device-list") or ""))
    player.close()


def yellow(player):
    """The yellow bar of hdr10.mkv as the last picture shows it: (red, green, blue), 191 191 0 in the original."""
    at = (H // 6 * W + W * 190 // 640) * 4
    blue, green, red = player.pixels.raw[at : at + 3]
    return red, green, blue


def hdr():
    """The colours of HDR on an ordinary screen, through each way this computer has. Without any, it must still play."""
    for api in (() if WINDOWS else ("egl",)) + ("vulkan",):
        player = Player(hwdec="no", **{"gpu-sw": "yes"})
        result = []

        def add():  # like CueFlow, once mpv has told that this is HDR
            if not result and player.get("video-params/gamma") == "pq":
                result.append(player.command("vf", "add", f"@cueflow-hdr:gpu=api={api}:w=640:h=360"))

        ended, _, frames, errors = player.play(samples / "hdr10.mkv", add)
        added = result == [0]
        r, g, b = yellow(player)
        right = r > 150 and g > 160 and b < 60
        needed = api in sys.argv[4:]
        if added or needed:
            check(f"HDR colours through {api}", added and ended and frames > 5 and right, f"{r} {g} {b} {errors or ''}")
        else:
            check(f"HDR plays without {api}", bool(result) and ended and frames > 5, f"{r} {g} {b}")
        player.close()


def sound_filters():
    """SoundChain and SilenceFilter."""
    player = Player()
    bands = "".join(f",equalizer@b{i}=f={f}:t=q:w=1.41:g=3.000" for i, f in enumerate((31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000)))
    chain = ("@cueflow-sound:lavfi=[ebur128=metadata=1,volume@pre=volume=-3.000dB:precision=double,aformat=sample_fmts=dblp" + bands +
             ",lowshelf@bass=f=100:t=q:w=0.707:g=2.000,highshelf@treble=f=10000:t=q:w=0.707:g=2.000,alimiter=limit=0.98:level=0]")
    rate = "@cueflow-rate:lavfi=[aformat=sample_rates=44100|48000|88200|96000]"
    check("add equalizer", player.command("af", "add", f"{rate},{chain}") == 0)
    check("add silence detection", player.command("af", "add", "@cueflow-quiet:lavfi=[silencedetect=n=-50dB:d=3]") == 0)
    seen = {}

    def look():
        seen["loudness"] = seen.get("loudness") or "lavfi.r128.M" in (player.get("af-metadata/cueflow-sound") or "")
        if player.get("audio-params/samplerate") and "gain" not in seen and seen["loudness"]:
            seen["gain"] = player.command("af-command", "cueflow-sound", "gain", "-6.000", "equalizer@b3")

    ended, _, _, errors = player.play(samples / "song.flac", look)
    check("play through the equalizer", ended and not errors, str(errors or ""))
    check("loudness is measured", bool(seen["loudness"]))
    check("change a band while playing", seen.get("gain") == 0, str(seen.get("gain")))
    player.close()


def picture_filters():
    player = Player(deinterlace="yes", hwdec="no")
    ended, _, frames, errors = player.play(samples / "mpeg2-mp2.ts")
    check("deinterlace", ended and frames > 5 and not errors, str(errors or ""))
    player.set("deinterlace", "no")
    player.set("video-rotate", "90")
    ended, _, frames, errors = player.play(samples / "h264-aac.mp4")
    check("turn an upright video", ended and frames > 5 and not errors, str(errors or ""))
    player.set("speed", "1.5")
    ended, _, _, errors = player.play(samples / "song.flac")
    check("faster without a higher pitch", ended and not errors, str(errors or ""))
    player.close()


def streams():
    class Quiet(http.server.SimpleHTTPRequestHandler):
        def log_message(self, *_):
            pass

    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(Quiet, directory=str(samples)))
    threading.Thread(target=server.serve_forever, daemon=True).start()
    player = Player(hwdec="no")
    known = player.get("protocol-list") or ""
    check("https is there", "https" in known)
    for name in ("h264-aac.mp4", "stream.m3u8"):
        ended, codecs, frames, errors = player.play(f"http://127.0.0.1:{server.server_port}/{name}")
        check(f"stream {name}", ended and frames > 5 and not errors, f"{codecs} {errors or ''}")
    player.close()
    server.shutdown()


def run(program, *args):
    return subprocess.run([str(out / (program + EXE)), *map(str, args)], capture_output=True, timeout=60, stdin=subprocess.DEVNULL)


def programs():
    """The commands of FfprobeMediaProbe, FfmpegSubtitleExtractor and FfmpegAudioDecoder."""
    for f in sorted(samples.iterdir()):
        if f.suffix in NOT_MEDIA or f.name.startswith("stream"):
            continue
        r = run("ffprobe", "-v", "error", "-print_format", "json", "-show_format", "-show_streams", "-show_chapters", f)
        found = [s.get("codec_name", "?") for s in json.loads(r.stdout or b"{}").get("streams", [])]
        check(f"ffprobe {f.name}", r.returncode == 0 and bool(found) and "?" not in found and not r.stderr, " ".join(found) + r.stderr.decode()[:200])
    scale = ("-frames:v", "1", "-vf", "scale='min(160,iw)':-2", "-f", "image2pipe", "-c:v", "mjpeg", "-")
    r = run("ffmpeg", "-v", "error", "-i", samples / "song-cover.mp3", "-map", "0:v:0", "-map", "-0:V", *scale)
    check("cover of a song", r.stdout[:2] == b"\xff\xd8", r.stderr.decode()[:200])
    for name in ("h264-aac.mp4", "hevc10-ac3-ass.mkv", "av1.mp4", "vp9-opus.webm"):
        r = run("ffmpeg", "-v", "error", "-ss", "00:00:00.5", "-i", samples / name, *scale)
        check(f"cover of {name}", r.stdout[:2] == b"\xff\xd8", r.stderr.decode()[:200])
    for name, stream, muxer in (("h264-aac-srt.mkv", 2, "srt"), ("hevc10-ac3-ass.mkv", 2, "ass")):
        target = samples / f"extracted.{muxer}.srt"
        r = run("ffmpeg", "-nostdin", "-v", "error", "-y", "-i", samples / name, "-map", f"0:{stream}", "-f", muxer, target)
        check(f"subtitles as {muxer}", r.returncode == 0 and "Halo CueFlow" in target.read_text(encoding="utf-8"), r.stderr.decode()[:200])
        target.unlink(missing_ok=True)
    for name in ("song.opus", "h264-aac.mp4", "song.wma"):
        target = samples / "sound.srt"
        r = run("ffmpeg", "-nostdin", "-v", "error", "-y", "-i", samples / name, "-map", "0:a:0", "-vn", "-sn", "-dn",
                "-af", "aresample=async=1:first_pts=0", "-ac", "1", "-ar", "16000", "-f", "s16le", target)
        size = target.stat().st_size if target.exists() else 0
        check(f"sound of {name} as PCM", r.returncode == 0 and 60_000 < size < 70_000, f"{size} bytes {r.stderr.decode()[:200]}")
        target.unlink(missing_ok=True)


def together():
    """Every library that is in use comes from the package, and FFmpeg is there once."""
    names = sorted(f.name for f in out.iterdir() if "-cueflow" in f.name)
    check("FFmpeg libraries are there", len(names) == 6, " ".join(names))
    if not WINDOWS:
        used = {line.split()[-1] for line in open("/proc/self/maps") if "/libav" in line or "/libsw" in line}
        check("they come from the package", {pathlib.Path(u).name for u in used} == set(names) and all(pathlib.Path(u).parent == out for u in used))


def neighbours_apart():
    """Two FFmpegs in one process, each with its own functions. The one of the computer opens a file, then mpv plays."""
    avformat = neighbours["avformat"]
    signature(avformat, "avformat_open_input", I, ctypes.POINTER(P), S, P, P)
    signature(avformat, "avformat_find_stream_info", I, P, P)
    signature(avformat, "avformat_close_input", None, ctypes.POINTER(P))
    used = {line.split()[-1] for line in open("/proc/self/maps") if "/libavformat" in line}
    check("two FFmpegs are loaded", len(used) == 2, " ".join(sorted(used)))
    file = P()
    opened = avformat.avformat_open_input(ctypes.byref(file), str(samples / "h264-aac.mp4").encode(), None, None)
    check("the computer's FFmpeg reads a file", opened == 0 and avformat.avformat_find_stream_info(file, None) >= 0)
    playback()
    sound_filters()
    avformat.avformat_close_input(ctypes.byref(file))


parts = [together, playback, hardware, hdr, discs, sound_drivers, sound_filters, picture_filters, streams, programs]
for part in [neighbours_apart if name == "neighbours" else globals()[name] for name in sys.argv[3:4]] or parts:
    part()
print(f"\n{len(failures)} failed" + "".join(f"\n  {f}" for f in failures))
sys.exit(1 if failures else 0)
