---
id: light_mode
title: Light mode
---

Light mode is a build/runtime profile for **frigate-light**, aimed at old NVR hardware: small mini-PCs, thin clients and NAS boxes with 2-8 GB of RAM and a weak CPU. It keeps the core NVR and the UI/API surface intact, while applying backend-only memory and process-tuning choices that reduce idle overhead on those machines.

## Enabling it

Light mode is a single flag, read once at startup from the container environment:

```yaml
services:
  frigate:
    image: ghcr.io/vinicioslc/frigate-light:latest
    environment:
      FRIGATE_LIGHT_MODE: "1"
```

`1`, `true` and `yes` (case-insensitive) enable it. Any other value, or no value, leaves Frigate on the standard profile.

The published `frigate-light` image is built with `LIGHT_MODE=1` already baked in as the default `FRIGATE_LIGHT_MODE`, so pulling it is enough. Setting the variable to `0` in the container environment turns the profile back off for that one container.

To build it locally:

```bash
make local-light
```

## What it changes

Light mode is intentionally **backend-only**: it does not hide pages, disable API routes, or turn configured features off. The goal is to reduce baseline CPU/RAM use without changing behavior.

Current backend-only tunings:

- **Idle embeddings process skipped**: when the config enables no enrichment (semantic search, face recognition, LPR, bird/custom classification, audio transcription, GenAI descriptions/triggers), the extra embeddings process is not started. Upstream always starts it, so an unconfigured box pays for a whole Python process and its model runners. If a live config later enables one of those features, the process starts on demand at the config swap; boot-time configuration starts it exactly as upstream does.
- **Analytics reporter not started**: the daily usage-report thread has no UI surface and stays off in LIGHT_MODE.
- **Smaller stats buffers**: hardware polling uses one worker thread instead of eight, and the in-memory stats history keeps 20 samples instead of 80.
- **SQLite page cache** is reduced in LIGHT_MODE (`8 MB` vs `512 MB` per connection) for the main and recording DB connections. Every process that opens the database pays this cap, so this is a large fixed-RSS lever on small boxes.
- **Light-mode build flag** is baked into the `frigate-light` image (`FRIGATE_LIGHT_MODE=1`) so the same runtime profile can be selected consistently in local builds and CI.

Because this profile must not impact the UI, feature availability remains config-driven. If a feature is enabled in config, it should behave the same as upstream; LIGHT_MODE only changes backend resource sizing/policy where safe.

## What is unchanged

Detection, motion, tracking, recording, review, clips, exports, snapshots, go2rtc restreaming, live view, the web UI, the API, MQTT, authentication and multi-camera configuration all behave as they do in the standard profile. Light mode is about reducing backend resource usage, not limiting NVR/UI features.

## Sizing expectations

Light mode removes fixed overhead — processes, models and caches — so the saving is largest on a box with few cameras. The per-camera cost (decoders, frame buffers, detection) still applies, and detection resolution and `detect.fps` remain the dominant CPU levers. For a mechanical comparison against `0.14.1` and the current standard build, see [Light mode measurements](./light_mode_measurements.md). The per-feature cost map is in the [light mode audit](./light_mode_audit.md).
