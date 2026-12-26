#!/usr/bin/env bash
# The Linux build of GitHub Actions on this computer, gently: 2 processors, 4 GB and the lowest priority.
#   CPUS=4 MEMORY=8g scripts/build-in-podman.sh
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd) CPUS=${CPUS:-2}
podman build -q --cpu-quota $((CPUS * 100000)) -t cueflow-mpv-build -f - "$ROOT/scripts" <<'EOF'
FROM docker.io/library/ubuntu:22.04
COPY setup-ubuntu.sh /
RUN bash /setup-ubuntu.sh
EOF
exec podman run --rm --cpus "$CPUS" --memory "${MEMORY:-4g}" --cpu-shares 100 --security-opt label=disable \
  -v "$ROOT:/repo" -w /repo -e JOBS="$CPUS" cueflow-mpv-build nice -n 19 scripts/build.sh
