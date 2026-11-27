#!/usr/bin/env bash
# One RSS/CPU sample of an image with an empty config, printed as one line.
# Usage: measure_once.sh <image> <label> [window_seconds]
set -euo pipefail

image="${1:?image}"; label="${2:?label}"; window="${3:-45}"
workdir="$(mktemp -d)"; name="m-${label}-$$"
trap 'docker rm -f "$name" >/dev/null 2>&1 || true; rm -rf "$workdir"' EXIT

mkdir -p "$workdir/config" "$workdir/media"
printf 'mqtt:\n  enabled: false\ncameras: {}\n' > "$workdir/config/config.yml"

MSYS_NO_PATHCONV=1 docker run -d --name "$name" --shm-size 512m \
  -v "$workdir/config:/config" -v "$workdir/media:/media/frigate" \
  --mount type=tmpfs,target=/tmp/cache,tmpfs-size=200000000 "$image" > /dev/null

for _ in $(seq 1 120); do
  docker exec "$name" curl -fs http://127.0.0.1:5000/api/version > /dev/null 2>&1 && break
  sleep 5
done
sleep 20

samples="$workdir/s.csv"; echo "t,pid,comm,rss_kb" > "$samples"
start=$(date +%s)
while [ $(( $(date +%s) - start )) -lt "$window" ]; do
  docker exec "$name" sh -c "ps -eo pid=,comm=,rss=" 2>/dev/null \
    | awk -v t="$(( $(date +%s) - start ))" 'NF>=3 {print t","$1","$2","$3}' >> "$samples" || true
  sleep 2
done

if MSYS_NO_PATHCONV=1 docker exec "$name" test -f /sys/fs/cgroup/cpu.stat 2>/dev/null; then
  u1=$(MSYS_NO_PATHCONV=1 docker exec "$name" awk '/^usage_usec/ {print $2}' /sys/fs/cgroup/cpu.stat | tr -d '\r')
  sleep "$window"
  u2=$(MSYS_NO_PATHCONV=1 docker exec "$name" awk '/^usage_usec/ {print $2}' /sys/fs/cgroup/cpu.stat | tr -d '\r')
  cpu=$(awk -v a="$u1" -v b="$u2" -v w="$window" 'BEGIN {printf "%.2f", ((b-a)/(w*1000000))*100}')
else
  cpu="na"
fi

last=$(tail -1 "$samples" | cut -d, -f1)
total=$(awk -F, -v t="$last" 'NR>1 && $1==t {s+=$4} END {printf "%.1f", s/1024}' "$samples")
procs=$(awk -F, -v t="$last" 'NR>1 && $1==t {n++} END {print n}' "$samples")
emb=$(awk -F, -v t="$last" 'NR>1 && $1==t && $3 ~ /frigate.embeddi/ {n++} END {print n+0}' "$samples")
echo "label=$label image=$image procs=$procs rss_mib=$total cpu_avg=$cpu embeddings_proc=$emb"
