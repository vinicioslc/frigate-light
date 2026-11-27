---
id: light_mode_measurements
title: Light mode measurements
---

Measured footprint of the `frigate-light` profile against the upstream images it replaces. Numbers come from the scripts in `testing-scripts/` and are reproducible on any Docker host.

## Method

- Image started with an **empty config**: `mqtt.enabled: false` and no cameras. This isolates fixed overhead (processes, models, caches) from per-camera cost.
- `--shm-size 512m`, tmpfs `/tmp/cache` of 200 MB, no hardware acceleration.
- Startup waited for `/api/version`, then 20-45 s of settling before sampling.
- Memory is the container working set from `docker stats` (cgroup accounting, shared pages counted once), which is more stable than summing per-process RSS.
- CPU is the cgroup `usage_usec` delta over a 45-60 s window after settling, so it is steady-state idle CPU, not startup cost.
- Per-process RSS is the peak RSS reported by `ps` inside the container; it double-counts shared libraries, so use it for shape, not totals.

Scripts:

```bash
testing-scripts/measure_once.sh <image> <label>   # one RSS/CPU sample
testing-scripts/measure_cpu.sh <image> [settle] [window]
testing-scripts/measure_footprint.sh <image> [window] [label]
```

## Results

Host: Docker Desktop, Linux amd64, 11.7 GiB allocated.

| Image | Version | Working set | Idle CPU | Processes | Embeddings proc |
| --- | --- | --- | --- | --- | --- |
| `frigate-light` (LIGHT_MODE=1) | 0.19.0 | **545.6-545.9 MiB** (3/3 runs) | 1.18-2.11% | 42 | no |
| `frigate-dev` (current tree, LIGHT_MODE=0) | 0.19.0-8eaae4b51 | 652.6-702.8 MiB | ~4.2% | 44 | yes |
| `ghcr.io/blakeblackshear/frigate:stable` | 0.18.3-a19e23a | 724.6 MiB | 1.97% | 44 | yes |
| `ghcr.io/blakeblackshear/frigate:0.14.1` | 0.14.1-f4f3cfa | 306.5 MiB | 1.39% | 45 | no |

Peak per-process RSS, empty config (light vs current dev):

| Process | light | dev |
| --- | --- | --- |
| `python3` (main web process) | 271.5 MiB | 295.0-321.2 MiB |
| `frigate.detector` | 218.8 MiB | 231.3-267.5 MiB |
| `frigate.output` | 146.5 MiB | 148.5-141.9 MiB |
| `frigate.recording` | 138.3 MiB | 139.4-133.4 MiB |
| `frigate.review_segment` | 136.4 MiB | 138.0-131.6 MiB |
| `frigate.audio_manager` | not started | 138.0-131.5 MiB |
| `frigate.embeddings` | not started | 181.2-184.6 MiB |
| `go2rtc` | 20.4 MiB | 20.5 MiB |
| `ffmpeg` | 41.0 MiB | 42.8 MiB |

## Reading the numbers

- **Against the current build**: light uses ~17-22% less memory (545.6 vs 652.6-702.8 MiB) and roughly a third of the idle CPU, by not starting the embeddings process and the audio manager process when no feature needs them, plus the smaller SQLite page cache. Both processes start on demand if a config enables their features.
- **Against upstream stable (0.18.3)**: light uses ~25% less memory.
- **Against 0.14.1**: light is still ~1.8x heavier. The gap is not the enrichment stack anymore; it is the set of processes upstream added to the core between 0.14.1 and 0.19 (separate output, review, recording, audio manager and detector processes, each with its own Python runtime and model imports). Reaching 0.14.1's footprint would require removing those core processes, which changes recording/review/output behavior and is outside a backend-only profile.

Additional backend-only cuts in light mode (analytics reporter thread off, one hardware polling worker instead of eight, 20 stats samples instead of 80) keep the same working set; their effect is thread count and short-lived allocations, not resident memory.

Idle CPU is noisy at this scale: repeated runs of the same image differ by a few tenths of a percent, so treat CPU as "light is at or below 0.14.1 and well below the current build", not as a precise ratio.
