# Pacer Architecture

## Guiding rules

1. **All business logic lives in PacerKit** (`ios/PacerKit`), a SwiftPM package that
   imports nothing but Foundation. It compiles and tests on Linux, macOS, and iOS.
   SwiftUI, CoreMotion, MusicKit, AVFoundation, and Supabase never appear inside it.
2. **Platform services are adapters.** The app layer (`ios/Pacer`) adapts
   CMPedometer → `CadenceProviding`, MusicKit → `MusicProviding`,
   AVAudioEngine → `AdaptiveAudioEngine`, and hands plain values to PacerKit.
3. **Determinism.** The cadence engine takes time from sample timestamps and explicit
   `tick(now:)` calls — never the wall clock — so every scenario is unit-testable.
4. **Honest capabilities.** Every music provider declares
   `MusicProviderCapabilities` (tempo limits + limitations). UI and docs derive from that; nothing pretends a provider can do
   something it can't.

## Data flow

```
CMPedometer (~2.5-3 s) / Simulated runner / Tap
        │  PedometerCadence: steps since last report, never the run average
        ▼
CadenceEngine            smoothing, hysteresis, stop detection — all in seconds
        │  CadenceDecision: initial_lock / retarget / stop / resume
        ▼
MusicDirector            what plays, how fast, when to switch (pure state machine)
        │  MusicCommand: play / setTempo / duck / unduck / pause / resume
        ▼
RunCoordinator           runs commands strictly in order, publishes UI state
        │
        ├─▶ AdaptiveAudioEngine   Pacer Beats, My Music
        ├─▶ AppleMusicProvider    ApplicationMusicPlayer
        └─▶ SessionRecorder + RunLog → JSON / CSV / Supabase
```

## Cadence engine

| Constant | Default | Meaning |
| --- | --- | --- |
| `medianSpan` / min / max | 3 s / 3 / 7 samples | median pre-filter |
| `emaTau` | 1.7 s | smoothing time constant |
| `minSamplesForLock`, `minLockDuration` | 3, 2.4 s | first lock |
| `changeThresholdSpm`, `sustain` | 4 SPM, 5 s | real pace change |
| `trimThresholdSpm`, `trimSustain` | 2.5 SPM, 12 s | slow correction of a small persistent offset |
| `stopConfirm` | 2 s | zeros must persist this long |
| `min/maxStopTimeout` | 6–12 s | silence ⇒ stopped; 3× the sensor's own interval |

**Always test at several sample rates.** The first version counted samples instead of
seconds. At 0.6 s (the simulator) it passed every test; at the pedometer's > 2.5 s it
could never collect enough samples in its window and never locked. Step response from a
pace change to retarget is now 7.8 s at 0.6 s sampling, 10.2 s at 2.56 s and 12 s at 3 s,
plus a glide of 1.5–5 s. The pedometer's own lag comes on top and is unmeasured.

## Music decisions

- Music starts with the run at a warm-up tempo (last run's average, else 160 SPM), not
  after the first lock. A phone locked right after Start must already have audio
  running, or iOS suspends the app before it sees a step.
- Tempo changes stay within `TempoLimits`; ½×/1×/2× is chosen by smallest stretch.
- If the current song cannot reach the target it is stretched to the limit, and replaced
  only if another song can reach it and this one has played 25 s.
- When the runner stops, music is lowered to 25%, not paused, for the same
  suspension reason. After 3 minutes it pauses, and may then need a press of play.
- A pause by the runner beats every automatic resume.

## Streaming player

`StreamingPlayerMonitor` turns once-a-second observations of Apple's player into events.
It ignores everything while a song loads and needs two agreeing polls, because the player
shows "paused" and "stopped" while loading and at the end of its queue. `RateMeter`
derives the true rate from song position against the clock. Never verify a rate by reading
back the property that was just set.

## Audio engine

Two decks (player → `AVAudioUnitTimePitch` → mixer) feed the main mixer. Each deck is
connected with its file's own format. Files stream from disk. Track changes crossfade
over 3 s at equal power. Calls, Siri, headphone loss and output changes are handled by
rescheduling from the last rendered position.

## The TypeScript twin

`/web` is the historical prototype. PacerKit has moved past it (time-based engine,
director, BPM estimation) and is now the only source of truth. CI still runs its
tests, but the two are no longer expected to agree.

## Concurrency and background

- `RunCoordinator`, providers and the audio engine are `@MainActor`. Samples arrive
  through an `AsyncStream`; rates are ~1 Hz.
- The `audio` background mode keeps the app running while its own audio plays, and the
  pedometer keeps reporting. Unverified on a device. For Apple Music the audio belongs
  to Apple's player, so this may not hold. A late one-second tick reveals suspension; it
  is logged and not mistaken for a stop. `BackgroundKeeper` (off by default) keeps the
  app awake with background location. It is a field-test aid: before an App Store
  release, replace it with `HKWorkoutSession`.

## Persistence

- Signed in → `run_sessions` + downsampled `cadence_samples` (≤600 points) +
  `playback_decisions` in Supabase, all RLS-scoped to the user.
- Signed out → the same summary as JSON in the app's Documents directory.
- History merges both. During a run a copy is written every 30 s, so a crash or empty
  battery loses at most that much.
- `Documents/run-logs/`: one CSV per run (`RunLog`) and tempo-check reports. Shareable
  from the summary, Settings → Saved logs and the Files app.
