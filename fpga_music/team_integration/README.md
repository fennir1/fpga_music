# Team integration snapshot (2026-11-04)

Source: teammate's `fpga_project_1` snapshot received over WeChat.
This directory keeps the source and Gowin project file only; `impl/` build
artifacts are intentionally not committed.

## Fixes applied to `src/top.v`

1. `bt_app_link` now instantiates with `REMOTE_DRUM_ENABLE(1)`.
   Previously the synthesized netlist contained
   `feature_hub(REMOTE_DRUM_ENABLE=0)`, so `XM,1` / `XM,2` were rejected and
   the remote-note bank and drum engine were not generated at all.
2. `music_voice_allocator` now consumes the merged `bt_app_link` outputs
   (`event_valid`, `key_gate`, `key_on`, `key_notes`, `key_velocities`)
   instead of `autoplay_mix_*` directly. Without this, remote notes could
   never reach the synth even after enabling the feature.
3. `bt_app_link` now receives the synth output on `music_sample/music_valid`
   and its `audio_sample/audio_valid` output feeds `audio_vibrato`.
   This restores the drum audio path in performance mode.

## Build

Open `fpga_project_1.gprj` in Gowin EDA and run synthesis / place-and-route.
The project references `src/...` relative to this directory.

## Acceptance test (must be audible, not just `XOK`)

```text
M,0            # clear a possibly latched test mode
XM,1           # remote keyboard mode
XN,0,60,96     # press remote slot 0, C4
XN,0,60,0      # release
XP             # heartbeat every 250 ms while keys are held
XM,2           # drum mode
XD,0,100       # drum pad 0
XA             # panic / back to normal
S,0            # play built-in song 0 (autoplay must be stopped first)
KEY,0,62       # remap key 0 to D; press key 0 to verify
KEY?           # read back the 12-key table
```

Expected: `XM/XN/XP/XD/XA/KEY` reply `XOK` or `OK`; remote notes and drums are
audible; `S,0` replies `OK` and starts playback.

## Known limits of this snapshot

- Built-in songs are 0-4 only (`LAST_BUILTIN_SONG=4'd4`); the Turkish march
  (song 5 in the main repo) is not present in this snapshot.
- `XM,1` / `XM,2` are rejected while autoplay is running; stop playback first.
- `S,0` is rejected with `ERR,3` if `test_mode` is latched or `audio_rst_n` is
  low (sensor not ready / sensor error). Send `M,0` or power-cycle first.
