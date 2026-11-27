#!/usr/bin/env bash
# Measure steady-state container CPU for one image.
#
# Usage: measure_cpu.sh <image> [settle_seconds] [window_seconds]
#
# Starts the image with an empty config, waits for the API, lets it settle,
# then reads the container cgroup CPU counter twice and reports average CPU%
# over the window. Empty config measures fixed overhead only.
set -euo pipefail

image="${1:?usage: measure_cpu.sh <image> [settle] [window]}"
settle="${2:-30}"
window="${3:-60}"

workdir="$(mktemp -d)"
name="cpu-$$"
cleanup() {
  docker rm -f "$name" >/dev/null 2>&1 || true
  rm -rf "$workdir"
}
trap cleanup EXIT

mkdir -p "$workdir/config" "$workdir/media"
printf 'mqtt:\n  enabled: false\ncameras: {}\n' > "$workdir/config/config.yml"

MSYS_NO_PATHCONV=1 docker run -d --name "$name" --shm-size 512m \
  -v "$workdir/config:/config" \
  -v "$workdir/media:/media/frigate" \
  --mount type=tmpfs,target=/tmp/cache,tmpfs-size=200000000 \
  "$image" > /dev/null

for _ in $(seq 1 120); do
  if docker exec "$name" curl -fs http://127.0.0.1:5000/api/version > /dev/null 2>&1; then
    break
  fi
  sleep 5
done

version=$(docker exec "$name" curl -fs http://127.0.0.1:5000/api/version 2>/dev/null || echo unknown)
echo "image=$image version=$version"
echo "settling ${settle}s"
sleep "$settle"

read_usage() {
  # cgroup v2
  if MSYS_NO_PATHCONV=1 docker exec "$name" test -f /sys/fs/cgroup/cpu.stat 2>/dev/null; then
    MSYS_NO_PATHCONV=1 docker exec "$name" awk '/^usage_usec/ {print $2}' /sys/fs/cgroup/cpu.stat
  else
    MSYS_NO_PATHCONV=1 docker exec "$name" cat /sys/fs/cgroup/cpu/cpuacct.usage
  fi
}

u1=$(read_usage | tr -d '\r')
sleep "$window"
u2=$(read_usage | tr -d '\r')

awk -v a="$u1" -v b="$u2" -v w="$window" 'BEGIN {
  # cgroup v2 is usec, v1 is nsec; detect by magnitude
  delta = b - a
  if (delta > 1000000000) delta = delta / 1000000  # nsec -> usec
  printf "cpu_avg_percent=%.2f\n", (delta / (w * 1000000)) * 100
}'
