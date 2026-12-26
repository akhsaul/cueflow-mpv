"""Writes what is on and what is off in this build as JSON, read from what the builds of FFmpeg and mpv recorded.

    python3 scripts/list-features.py work/linux-x64/prefix/features sources > features.json
"""
import json, pathlib, re, sys

recorded, sources = map(pathlib.Path, sys.argv[1:3])
KINDS = ("decoder", "encoder", "demuxer", "muxer", "filter", "protocol", "hwaccel", "parser", "bsf", "indev", "outdev")


def defines(file, prefix):
    return {name.lower(): value == "1" for name, value in
            re.findall(rf"^#define {prefix}(\w+) ([01])$", (recorded / file).read_text(), re.M)}


def split(states):
    return {"on": sorted(n for n, on in states.items() if on), "off": sorted(n for n, on in states.items() if not on)}


components = defines("ffmpeg-components.h", "CONFIG_")
ffmpeg = {kind: split({n[: -len(kind) - 1]: on for n, on in components.items() if n.endswith("_" + kind)}) for kind in KINDS}

# The libraries configure offers in its help.
help_text = (sources / "ffmpeg/configure").read_text().split("External library support:")[1].split("Toolchain options:")[0]
offered = set(re.findall(r"^  --(?:enable|disable)-([a-z0-9_-]+)", help_text, re.M))
config = defines("ffmpeg-config.h", "CONFIG_")
ffmpeg["library"] = split({n: config[n.replace("-", "_")] for n in offered if n.replace("-", "_") in config})

options = re.findall(r"^option\('([^']+)', type: 'feature'", (sources / "mpv/meson.options").read_text(), re.M)
have = defines("mpv-config.h", "HAVE_")
mpv = split({n: have[n.replace("-", "_")] for n in options if n.replace("-", "_") in have})

for name, part in {"mpv": mpv, **ffmpeg}.items():
    # Parsers and bitstream filters are all on, devices are all off.
    if not (part["on"] or part["off"]) or (name in ("mpv", "library", "decoder", "demuxer", "filter") and not (part["on"] and part["off"])):
        sys.exit(f"The list of {name} is incomplete: FFmpeg or mpv records its features differently now")
json.dump({"mpv": mpv, "ffmpeg": ffmpeg}, sys.stdout, indent=1)
