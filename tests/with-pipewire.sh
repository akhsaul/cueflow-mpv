#!/usr/bin/env bash
# Runs a command with a PipeWire of its own, which has one output that nobody hears.   tests/with-pipewire.sh COMMAND…
set -euo pipefail
# On a desktop it would compete with the user's own PipeWire for the sound card.
[ -n "${CI:-}" ] || { echo "with-pipewire.sh is only for GitHub Actions" >&2; exit 1; }
XDG_RUNTIME_DIR=$(mktemp -d); export XDG_RUNTIME_DIR
pipewire & wireplumber &
trap 'kill $(jobs -p)' EXIT
for _ in $(seq 50); do pw-cli info 0 >/dev/null 2>&1 && break; sleep 0.1; done
pw-cli create-node adapter '{ factory.name=support.null-audio-sink node.name=silent media.class=Audio/Sink object.linger=true audio.position=[FL FR] }' >/dev/null
sleep 2
"$@"
