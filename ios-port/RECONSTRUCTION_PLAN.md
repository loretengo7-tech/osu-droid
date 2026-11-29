# osu!droid iOS reconstruction

This branch is a native iOS reconstruction effort, not an Android-to-IPA conversion.

## Scope

Rebuild the playable osu!droid experience for iPhone/iPad while preserving the original game's rules and beatmap compatibility where licensing and technical constraints permit.

## Platform decision

- Native app: Swift + SwiftUI for app/navigation/settings UI.
- Gameplay renderer: Metal (SpriteKit can be used for early prototypes, but timing and rendering must be profiled).
- Audio: AVAudioEngine with a dedicated audio clock and latency calibration.
- Beatmap parser: a platform-neutral parser for osu! beatmap format, implemented independently from Android APIs.
- Input: touch events with precise timestamps; support multitouch and configurable hit areas.
- Build: Xcode project and macOS GitHub Actions runner. An IPA requires signing/provisioning to install on a device.

## Reconstruction milestones

1. **Project foundation** — iOS app target, bundle/configuration, CI compile check, app lifecycle.
2. **Beatmap core** — parse .osu metadata, timing points, hit objects, slider/spinner data; validate against sample maps.
3. **Audio clock** — load audio, seek, playback scheduling, calibration and offset handling.
4. **Gameplay renderer** — circles, approach circles, hit feedback, combo/score/HP, pause/retry.
5. **Rules and scoring** — hit windows, accuracy, combo, misses, sliders/spinners, health drain.
6. **Library and settings** — import beatmaps, song selection, skins, audio/input settings.
7. **Compatibility and QA** — compare behavior against osu!droid, test frame pacing and touch/audio latency, fix regressions.
8. **Packaging** — archive on macOS CI, export unsigned/ad-hoc IPA as appropriate, then configure signing.

## Important constraints

- Android Java/Kotlin code, Android activities, AndEngine/OpenGL ES integrations, and LibBASS bindings cannot be compiled directly into an iOS app. They must be replaced or ported.
- Preserve original assets and game logic only where their licenses allow redistribution; retain required notices.
- Do not claim feature parity until the corresponding gameplay systems are implemented and tested.
- A GitHub Actions macOS runner can compile the app without a local Mac, but installing an IPA on an iPhone still requires a valid signing method.

## Definition of a playable first milestone

A user can import a beatmap folder, select a song, hear audio synchronized to a countdown, tap circles with timing feedback, and finish a chart with score/accuracy/combo displayed. This milestone comes before skins, online features, rankings, multiplayer, or full feature parity.
