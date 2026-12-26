"""Writes the description of a release from the two packages.

    python3 scripts/release-notes.py TAG linux-x64 windows-x64 SHA256SUMS > notes.md
"""
import json, pathlib, re, sys

tag, linux, windows, sums = sys.argv[1], *map(pathlib.Path, sys.argv[2:5])
builds = {"Linux": json.loads((linux / "features.json").read_text()), "Windows": json.loads((windows / "features.json").read_text())}
KINDS = {
    "library": "Pustaka dan API", "decoder": "Decoder", "hwaccel": "Decoder di kartu grafis", "demuxer": "Format yang dibaca",
    "protocol": "Protokol", "filter": "Filter", "encoder": "Encoder", "muxer": "Format yang ditulis",
    "parser": "Parser", "bsf": "Filter bitstream", "indev": "Perangkat masukan", "outdev": "Perangkat keluaran",
}


def merged(pick):
    """(what is on, with the system when only one has it; what is off everywhere)"""
    parts = {system: pick(b) for system, b in builds.items()}
    on = {n: [s for s, p in parts.items() if n in p["on"]] for p in parts.values() for n in p["on"]}
    off = {n for p in parts.values() for n in p["off"]} - on.keys()
    return [n if len(s) == len(builds) else f"{n} ({s[0]})" for n, s in sorted(on.items())], sorted(off)


def folded(title, names):
    return f"<details><summary>{title} ({len(names)})</summary>\n\n{', '.join(names)}\n\n</details>\n" if names else ""


info = (linux / "BUILD-INFO.txt").read_text()
versions = re.findall(r"^  (\S+) (\S+) [0-9a-f]{40} (https\S+)$", info, re.M)
versions.sort(key=lambda v: {"mpv": 0, "ffmpeg": 1}.get(v[0], 2))
others = re.findall(r"^  (libX\w+)-(\S+) https", info, re.M) + re.findall(r"^  (openssl) (\S+)", info, re.M)
patches = re.findall(r"^  (\S+\.patch)$", info, re.M)

print(f"libmpv, ffmpeg, dan ffprobe yang dibangun khusus untuk CueFlow. FFmpeg sudah ada di dalam libmpv.\n\n## Versi\n\n| Komponen | Versi |\n|---|---|")
for name, version, url in versions:
    bold = "**" if name in ("mpv", "ffmpeg") else ""
    print(f"| {bold}[{name}]({url}){bold} | {bold}{version}{bold} |")
for name, version in others:
    print(f"| {name} (Linux) | {version} |")
if patches:
    print("\nTambalan pada kode sumber: " + ", ".join(f"`{p}`" for p in patches) + ".")

on, off = merged(lambda b: b["mpv"])
print(f"\n## Fitur mpv\n\n**Aktif ({len(on)}):** {', '.join(on)}\n")
print(folded("Nonaktif", off))

print("## Fitur FFmpeg\n\n| Bagian | Aktif | Nonaktif |\n|---|---|---|")
parts = {title: merged(lambda b: b["ffmpeg"][kind]) for kind, title in KINDS.items()}
for title, (on, off) in parts.items():
    print(f"| {title} | {len(on)} | {len(off)} |")
print("\n### Aktif\n")
for title, (on, _) in parts.items():
    print(folded(title, on), end="")
print("\n### Nonaktif\n")
for title, (_, off) in parts.items():
    print(folded(title, off), end="")

print(f"""
## Unduh

```sh
gh release download {tag} -R akhsaul/cueflow-mpv -p '*-linux-x64.tar.zst' -p SHA256SUMS
sha256sum -c --ignore-missing SHA256SUMS
tar -xf cueflow-mpv-linux-x64.tar.zst
```

```
{sums.read_text().strip()}
```

Lisensi GPL versi 3 atau lebih baru. Kode sumber lengkapnya ada di `cueflow-mpv-sources.tar.xz`.""")
