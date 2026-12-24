# Pacer

**Your run has a rhythm.** Pacer is a personal running DJ for iPhone: it measures your
running cadence (steps per minute) and matches the music experience to it.

- **Follow Me** — run naturally; Pacer detects sustained cadence changes and moves the
  musical target with you, while ignoring noise and brief spikes. The goal is 10–15
  seconds; the Simulator reaches about 12, an iPhone has not been measured.
- **Pace Me** — pick the cadence you *want* (e.g. 170 SPM); the music centers on that
  tempo and pulls you toward it, while the UI shows your live gap to target.

**Status:** see [docs/PRODUCT_STATUS.md](docs/PRODUCT_STATUS.md), the source of truth.
In short: the loop works in automated tests and on the Simulator; it has not yet been
run on an iPhone.

## Music

| Source | What Pacer does |
| --- | --- |
| **Pacer Beats** (built in) | Changes the tempo to match your steps, pitch preserved |
| **My Music** (your DRM-free songs) | The same; BPM is measured on the phone |
| **Apple Music** | Picks songs near your cadence. Changes their speed only if a check on your iPhone proves that works |
| Spotify | Not supported; its policy rules out the core idea ([why](docs/INTEGRATIONS.md)) |

## Repository layout

```
/ios
  project.yml          XcodeGen spec (the .xcodeproj is generated, not committed)
  Pacer/               SwiftUI app and platform adapters
  PacerKit/            SwiftPM package: all decision logic, tests on any platform
  PacerTests/          Audio rendering, interruptions, end-to-end loop (Simulator)
  PacerUITests/        Runner's journey with screenshots
/docs                  PRODUCT_STATUS, INSTALL, DEVICE_TEST_PROTOCOL, ARCHITECTURE, INTEGRATIONS
/supabase/migrations   Postgres schema (optional cloud history)
/scripts               Generator for the built-in beats
/web                   Historical TypeScript prototype
```

## Building the iOS app

Requirements: macOS with Xcode 16+.

```bash
./ios/setup.sh             # fetches XcodeGen if needed, generates and opens the project
```

CI (GitHub Actions) runs on every push: PacerKit tests on Linux and macOS, an unsigned
Simulator and iPhone builds, app unit and UI tests on a Simulator, and the web prototype's tests.

Run the engine tests directly:

```bash
swift test --package-path ios/PacerKit    # any platform with a Swift 6 toolchain
cd web && npm ci && npx vitest run        # historical prototype
```

**On your iPhone:** [docs/INSTALL.md](docs/INSTALL.md), then
[the 20-minute run](docs/DEVICE_TEST_PROTOCOL.md).
Without a device, the Simulator uses a simulated runner you can steer from the
diagnostics panel (Settings → Show live panel).

## Supabase backend

Project: `Pacer` (ref `hpxrgcvvvovofpbgjbie`, us-west-1). Schema lives in
`supabase/migrations/` and is applied to the hosted project. Highlights:

- `profiles`, `music_connections` (+ token vault table with **no** RLS policies —
  server-only), `playlists`, `tracks`, `playlist_tracks`, `user_track_overrides`,
  `run_sessions`, `cadence_samples`, `playback_decisions`.
- **RLS on every table**; users can only touch their own rows.
- The iOS app embeds only the **publishable** key (`sb_publishable_…`), which is
  designed to be public and is constrained entirely by RLS. No service-role key exists
  in the app or repo.
- Email/password auth via the Supabase Swift SDK. Runs sync to the cloud when signed
  in; an account is never required.

## Secrets

The app needs none. Apple Music uses MusicKit's automatic tokens but requires the
MusicKit app service on the App ID. Never commit `.env`, tokens or signing assets.
