---
id: light_mode_audit
title: Light mode audit (post-0.14.1 cost map)
---

This page maps features added after `v0.14.1` that cost CPU or RAM, where they start, and how they relate to `FRIGATE_LIGHT_MODE`. It is a working reference for the `frigate-light` profile aimed at old NVR hardware.

> **Constraint:** LIGHT_MODE optimizations must not impact the UI or configured feature behavior. The profile only applies backend-only resource tuning; it does not disable routes, hide UI, or force features off.

## Baseline: what `v0.14.1` started

`v0.14.1` (`frigate/app.py`) started only: logger, config, queues, database (`SqliteQueueDatabase`, no vector extension), go2rtc detection, recording manager, review segment manager, camera processors, camera capture processes, audio (only when a camera had `audio.enabled`), output (`output_frames`, birdseye + previews), motion detection, tracking (`TrackedObjectProcessor`), events, timeline, event/record cleanup, storage maintainer, stats emitter, watchdog, Flask API.

No `embeddings`, no `data_processing`, no `genai`, no `analytics`, no `notices`, no `profile_manager`, no `debug_replay`, no `webpush`, no `sqlite-vec`, no `service_manager`, no `jobs` runners.

## Cost map (post-0.14.1)

This table is an audit of post-0.14.1 cost centers. It does **not** mean LIGHT_MODE disables them; current LIGHT_MODE behavior is backend-only tuning and must preserve UI/feature behavior.

| Feature | Started at | Cost | LIGHT_MODE (current) |
| --- | --- | --- | --- |
| Embedding process (`EmbeddingProcess` → `EmbeddingMaintainer`) | `frigate/app.py` `init_embeddings_manager` | Extra Python process; ONNX embedding/face/LPR/bird/custom models on demand; own SQLite connection | **Skipped while unused**: not started when the config enables no enrichment; starts on demand at a config swap or at boot when configured (UI/API unchanged) |
| `EmbeddingsContext` in web process | `frigate/app.py` `init_embeddings_client` | Client + periodic request handling, sqlite-vec queries | **Unchanged** |
| sqlite-vec extension | `frigate/app.py` DB bind, `frigate/embeddings/maintainer.py` | Native `vec0` loaded in DB connections | **Unchanged** |
| Semantic search / face / LPR / bird / custom classification / audio transcription | config + data_processing/embeddings | Model memory, inference CPU, extra processes/threads depending on feature | **Unchanged** (config-driven) |
| GenAI descriptions/triggers/chat | `frigate/api/fastapi_app.py`, data_processing/jobs | LLM/VLM clients, prompt/frame work | **Unchanged** (config-driven) |
| Analytics reporter | `frigate/app.py` `start_analytics_reporter` | Daemon thread plus daily network report | **Skipped** (no UI surface) |
| Hardware stats poller | `frigate/stats/hardware.py` `HardwareStats` | `ThreadPoolExecutor(max_workers=8)` polling GPUs every tick | **Shrunk** to 1 worker in LIGHT_MODE |
| Stats history buffer | `frigate/stats/emitter.py` `MAX_STATS_POINTS` | 80 in-memory snapshots kept per tick | **Shrunk** to 20 samples in LIGHT_MODE |
| Notices/profile manager/debug replay/webpush/birdseye/previews/ONVIF autotracking | various | Extra threads/processes/encoders/routes depending on feature | **Unchanged** (UI/feature behavior preserved) |
| SQLite page cache | `frigate/app.py`, `frigate/record/record.py`, `frigate/embeddings/maintainer.py` | `cache_size` cap per connection inflates RSS under load | **Tuned in LIGHT_MODE**: main/record DB cache reduced to 8 MB; embeddings maintainer connection still upstream-sized unless separately tuned with care |

## Memory knobs that dominate RSS (independent of features)

These exist in both versions but are the biggest lever on old hardware:

1. **SQLite page cache: `cache_size = -512 * 1000` (≈512 MB per connection)** — `frigate/app.py:328`, `frigate/record/record.py:33`, `frigate/embeddings/maintainer.py:138`. The main process, the recording process and the embeddings process each open one. This is the single largest addressable chunk on a low-RAM box; it is a cache cap, not an allocation, but it inflates RSS under load. **Light mode drops it to 8 MB** (`LIGHT_MODE_DB_CACHE_SIZE_KB`) in both the main and recording connections.
2. **Shared memory frame pool** — `SHM_MAX_FRAMES` default `50` (`frigate/util/services.py:2030`) times per-camera frame size; sized in `/dev/shm`, shows in the container's memory accounting.
3. **Detect resolution/fps and number of enabled cameras** — per-camera frame buffers, ffmpeg decoders, and detection queues scale directly.
4. **Birdseye at 1280x720 and previews** — extra composed frames and encoders per camera.

## Where LIGHT_MODE hooks in

`frigate/const.py` reads `FRIGATE_LIGHT_MODE`. Current backend-only hooks:

- `frigate/app.py` `init_embeddings_manager()`: skips the embeddings process when the config enables no enrichment; `start_embeddings_if_needed()` starts it on a config swap that needs it.
- `frigate/app.py` `bind_database()`: uses `LIGHT_MODE_DB_CACHE_SIZE_KB` instead of `DB_CACHE_SIZE_KB` for SQLite `cache_size`.
- `frigate/record/record.py`: uses `LIGHT_MODE_DB_CACHE_SIZE_KB` for the recording process DB connection.
- `frigate/app.py` `start_analytics_reporter()`: skips the usage-report thread.
- `frigate/stats/hardware.py`: one polling worker instead of eight.
- `frigate/stats/emitter.py`: 20 stats samples instead of 80.

No config flags are forced off, no routes are removed/guarded, and no UI features are hidden by LIGHT_MODE.
