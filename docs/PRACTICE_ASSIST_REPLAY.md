# Practice Assist + Replay timing

This branch is for a local/offline practice build. It must not change online submission or attempt to bypass account restrictions.

## Click Assist (touch-triggered only)

- A physical touch-down is always required; no autonomous tapping or hit-object targeting.
- Expose an enable toggle and a small configurable timing window.
- Keep the raw touch timestamp and the effective judgement timestamp separately for diagnostics.
- Apply assistance only to local practice play. Mark assisted runs as unranked/local.
- Preserve normal release/touch-up behavior for sliders and holds; never leave a key/button logically pressed.

## Timewarp

- Provide a local practice playback rate control (initial target: 0.50x–2.00x).
- Use one gameplay clock/rate source for hitobject updates, input judgement, animation and audio.
- Avoid applying the rate twice to hit windows or replay timestamps.

## Replay invariant

Replay frame timestamps must be stored in canonical beatmap/gameplay time, not wall-clock time.

For a constant practice rate r:
- wall elapsed time = beatmap elapsed time / r
- recorded replay time = beatmap elapsed time

The replay viewer then uses its own playback rate (default 1.00x), so a run played at 0.75x can be watched at normal map speed. Store the practice rate and assist settings as local metadata for transparency, but do not bake them into frame timestamps.

For variable rate, convert each elapsed wall-clock segment using the rate active during that segment and accumulate canonical beatmap time. Pause, resume, retry and seek must reset/re-anchor the conversion safely.

## Acceptance checks

1. Assist off matches current touch judgement and replay behavior.
2. Assist on never generates an input without a real touch.
3. 0.75x and 1.50x runs replay at 1.00x with cursor and hit events aligned to the beatmap.
4. Pause/resume/retry do not create timestamp jumps or stuck inputs.
5. Assisted/timewarped scores remain local/unranked and are not submitted online.
