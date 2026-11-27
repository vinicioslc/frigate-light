#!/usr/bin/env bash
# Measure CPU and RAM of a Frigate image over a fixed window.
#
# Usage:
#   ./measure_footprint.sh <image> [window_seconds] [label]
#
# Starts the image with an empty config (no cameras), waits for the API, then
# samples per-process RSS and container CPU for the window and prints a summary.
#
# An empty config measures fixed overhead only: processes, threads, models and
# caches that exist before any camera is added. That is the delta frigate-light
# targets. Add cameras to the config to measure per-camera cost instead.
set -euo pipefail

image="${1:?usage: measure_footprint.sh <image> [window_seconds] [label]}"
window="${2:-120}"
label="${3:-${image}}"

workdir="$(mktemp -d)"
trap 'docker rm -f "fp-$$" >/dev/null 2>&1 || true; rm -rf "$workdir"' EXIT

name="fp-$$"
cfg="$workdir/config"
media="$workdir/media"
mkdir -p "$cfg" "$media"
printf 'mqtt:\n  enabled: false\ncameras: {}\n' > "$cfg/config.yml"

if [ -f "$cfg/frigate.db" ]; then
  rm -f "$cfg/frigate.db"
fi

echo "== starting $label ($image) =="
MSYS_NO_PATHCONV=1 docker run -d --name "$name" --shm-size 512m \
  -v "$cfg:/config" \
  -v "$media:/media/frigate" \
  --mount type=tmpfs,target=/tmp/cache,tmpfs-size=200000000 \
  "$image" > /dev/null

echo "== waiting for API =="
for _ in $(seq 1 90); do
  if docker exec "$name" curl -fs http://127.0.0.1:5000/api/version > /dev/null 2>&1; then
    break
  fi
  sleep 5
done

# let startup settle so models and caches are loaded before sampling
sleep 20

echo "== sampling for ${window}s =="
samples="$workdir/samples.csv"
echo "t,pid,comm,rss_kb" > "$samples"

start=$(date +%s)
while [ $(( $(date +%s) - start )) -lt "$window" ]; do
  docker exec "$name" sh -c "ps -eo pid=,comm=,rss=" 2>/dev/null \
    | awk -v t="$(( $(date +%s) - start ))" 'NF>=3 {print t","$1","$2","$3}' >> "$samples" || true
  sleep 2
done

# container CPU: cumulative seconds over the whole run
cpu_line=$(docker stats --no-stream --format '{{.CPUPerc}}' "$name")
echo "container_cpu_percent_now=$cpu_line" | tee "$workdir/summary.txt"

echo "== processes and RSS (last sample) =="
last_t=$(tail -1 "$samples" | cut -d, -f1)
awk -F, -v t="$last_t" 'NR>1 && $1==t {printf "%-28s pid=%-7s rss=%8.1f MiB\n", $3, $2, $4/1024; total+=$4} END {printf "%-28s %-7s rss=%8.1f MiB\n", "TOTAL", "", total/1024}' "$samples" | tee -a "$workdir/summary.txt"

echo "== per-process peak RSS =="
awk -F, 'NR>1 {key=$3" "$2; if ($4>peak[key]) peak[key]=$4} END {for (k in peak) printf "%-28s rss_peak=%8.1f MiB\n", k, peak[k]/1024}' "$samples" \
  | sort -k2 -t= -n | tee -a "$workdir/summary.txt"

echo
echo "== summary for $label =="
cat "$workdir/summary.txt"
echo
echo "report: $workdir/summary.txt and $workdir/samples.csv"
